# Workflow Harness

Shared infrastructure for the workflow-side unit tests of the Temporal integration (`temporal-features.md`): a Temporal test environment in which workflow code calls `TemporalAblyHttpClient`, and **stub Ably activities**, registered under the Ably activity names (TMPA2), record each input they receive and return a canned result. No Ably request is made.

These tests are unit tests in the sense of the UTS: the Ably side is mocked, at the activity contract (TMPA1). They need a Temporal runtime, because the workflow side's behaviour (scheduling activities, deterministic randomness, replay) only exists inside one.

## Environment

Use the language SDK's Temporal test environment. Any of these works, as long as the test can see the history of the workflows it runs:

| Temporal SDK | Environment |
|--------------|-------------|
| TypeScript | `TestWorkflowEnvironment.createLocal()` (a local dev server) |
| Python | `WorkflowEnvironment.start_local()` |
| Go | `testsuite.WorkflowTestSuite`, or a local dev server |
| Java | `TestWorkflowEnvironment` |

One environment and one worker may be shared by every test in a file. Each test uses its own workflow ID, and reads the calls and history of that workflow only.

## Interface

```pseudo
interface WorkflowTestEnv:
  # Runs `body` as the body of a workflow on a worker that has the stub Ably activities and no other
  # Ably activities, and waits for the workflow to close. `body` runs inside the workflow, so it can
  # construct a TemporalAblyHttpClient and call it. Values that `body` returns are compared inside the
  # workflow's language, so that types such as Bytes can be asserted.
  run_workflow(body: () => Any, responders?: Map<ActivityName, (input) => Any>): Future<WorkflowRun>

interface WorkflowRun:
  workflowId: String
  result: Any                    # what `body` returned, if the workflow completed
  failure: Error | null          # the failure the workflow failed with, as a Temporal client reports it
  task_failure: Error | null     # the error of a failed workflow task, if the workflow's first task failed
  calls: List<ActivityCall>      # every stub activity call, in the order they started
  scheduled: List<ScheduledActivity>   # every activity the workflow scheduled, from its history
  replay_inputs(): List<Any>     # replays the workflow's history on fresh workflow code, and returns the
                                 # input of each activity it schedules, in order

interface ActivityCall:
  name: String                   # the activity name
  input: Any                     # the input, as the activity received it (after the JSON round trip)
  isLocal: Boolean               # whether it ran as a local activity
  startToCloseTimeoutMs: Int

interface ScheduledActivity:      # regular (not local) activities only
  name: String
  input: Any                     # the activity's input, from the history
  attempts: Int                  # how many attempts of the activity started
  summary: String                # the activity's user metadata summary
  startToCloseTimeoutMs: Int
  heartbeatTimeoutMs: Int | null
  retry: RetryPolicy | null
```

`body` is pseudocode for workflow code. An implementation may translate each test's body into a workflow function of its own, or into steps that one generic workflow interprets, as long as the calls are made from inside a workflow in the order written.

A workflow whose first workflow task fails does not close: Temporal retries the task. `run_workflow` must detect this (for example from a `WorkflowTaskFailed` event in the history), set `task_failure`, and terminate the workflow.

## Errors caught in the workflow

```pseudo
# Inside `body`: runs `call`, and returns a description of the error it raises, or null.
capture_error(call: () => Future<Any>): CapturedError | null

interface CapturedError:
  is_application_failure: Boolean      # the error itself is an application failure
  is_activity_failure: Boolean         # the error is an activity failure
  type: String | null                  # the application failure's type, if it is one
  nonRetryable: Boolean | null
  details: AblyErrorDetails | null     # getAblyErrorDetails(error) (TMPF4)
  activity_type: String | null         # for an activity failure, the activity name
```

## Default stub results

Unless a test passes a responder for an activity, the stub returns:

| Activity | Result |
|----------|--------|
| `ably.channel.publish` | `{ "serials": [<each message's id, or null>] }` |
| `ably.channel.history`, `ably.channel.getMessageVersions`, `ably.channel.presence.get`, `ably.channel.presence.history`, `ably.channel.annotations.get`, and the push admin `list` and `listChannels` activities | `{ "items": [], "links": {} }` |
| `ably.channel.status` | `{ "channelId": <input.channel> }` |
| `ably.channel.getMessage` | `{ "serial": <input.serialOrMessage>, "name": "got" }` |
| `ably.channel.updateMessage`, `deleteMessage`, `appendMessage`, `patchMessage` | `{ "versionSerial": "v1" }` |
| `ably.channel.object.get` | `{}` |
| `ably.channel.object.publish` | `{ "messageId": "m1", "channel": <input.channel>, "objectIds": [] }` |
| `ably.time` | `1700000000000` |
| `ably.request` | `{ "items": [], "links": {}, "statusCode": 200, "success": true, "headers": {} }` |
| `ably.batchPublish` | for each spec, `{ "successCount": 0, "failureCount": 0, "results": [] }`, as an array if `input.specs` is an array |
| `ably.batchPresence` | `[]` |
| `ably.push.admin.deviceRegistrations.save`, `channelSubscriptions.save`, `createApnsBroadcast` | `input.argument` |
| `ably.push.admin.deviceRegistrations.get` | `{ "id": <input.argument> }` |
| Every other activity | no result |

A responder that raises `ably_failure(details, nonRetryable)` makes the activity fail with an application failure of type `AblyError` with those details (TMPF1).

## Shared constants

```pseudo
UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

# Splits a generated ID "<base>:<index>" at its last colon.
split_id(id) => { base: id.before_last(":"), index: Int(id.after_last(":")) }
```
