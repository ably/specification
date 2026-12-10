# Activity Harness

Shared infrastructure for the worker-side unit tests of the Temporal integration: the Ably activities (TMPW2) run with a REST client whose HTTP is mocked, inside an activity context whose info the test controls.

## Mock HTTP

See `rest/unit/helpers/mock_http.md`. Every client in these tests is created with `useBinaryProtocol: false`, unless a test says otherwise, so that request and response bodies are JSON.

```pseudo
# Installs a MockHttpClient that records each request and passes it to `handler`, and returns a
# REST client that uses it.
mock_ably(handler: (req) => Void, options?: ClientOptions): { client: Rest, requests: List<PendingRequest> }
```

## Activity context

```pseudo
interface ActivityInfo:
  attempt: Int                       # default 1
  isLocal: Boolean                   # default false
  heartbeatTimeoutMs: Int | null     # default null (no heartbeat timeout)
  startToCloseTimeoutMs: Int         # default 30000
  scheduleToCloseTimeoutMs: Int | null
  scheduledTimestampMs: Int          # default: now

# Runs `activity` with `input` in an activity context with `info`, as a worker would, and resolves
# with its result after the JSON round trip of the default payload converter, or fails with its error.
run_activity(activity, input, info?: ActivityInfo): Future<Any>

interface ActivityContextObservations:
  heartbeats: List<Time>             # each heartbeat the activity sent
  log: List<LogLine>                 # each line logged through the activity context's logger
  cancel(reason)                     # cancels the activity, as Temporal does

interface LogLine:
  level: "TRACE" | "DEBUG" | "INFO" | "WARN" | "ERROR"
  message: String
  attributes: Map<String, Any>
```

Inputs are passed through a JSON round trip before the activity receives them, as the payload converter does.

## Activities

```pseudo
activities = createActivities(client)          # TMPW2
activity = activities["ably.channel.publish"]
```

## Asserting a failure

```pseudo
AWAIT run_activity(...) FAILS WITH failure
ASSERT failure IS ApplicationFailure
ASSERT failure.type == "AblyError"
ASSERT failure.nonRetryable == true
ASSERT failure.details[0] == { "code": 40160, "statusCode": 401, "message": "..." }
```
