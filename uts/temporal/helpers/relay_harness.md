# Relay Harness

Shared infrastructure for the relay tests (TMPR, TMPRW, TMPRA, TMPRD).

## Fake channel and pool (relay activity and adapter tests)

```pseudo
interface FakeChannel:
  name: String
  published: List<{ name: String, data: Any }>   # each publish, in the order it was called
  released: Int                                    # how many times release() was called
  publish(name, data): Future<Void>   # by default resolves at once
  release()
  hold_publishes()                    # later publishes stay pending until release_publishes()
  release_publishes()                 # resolves the held publishes
  fail_publishes_with(error)          # later publishes reject with `error`

interface FakePool:
  channels: Map<String, FakeChannel>
  get(name): FakeChannel              # returns the channel with that name, creating it if needed
```

## Fake source (relay activity tests)

The relay activity reads the source workflow through a **source**, which the tests replace. How the activity is given a fake source is implementation-specific: for example an internal parameter of the function that creates the relay activities. The fake source is scripted with the runs of the source workflow and their events.

```pseudo
interface FakeSourceRun:
  runId: String
  events: List<{ topic: String, offset: Int, data: Any }>
  next: { runId: String, freshStream: Boolean } | null   # the run this run led to when it closed
  open: Boolean        # true: once the events are read, the next read waits until the test
                       # appends an event, or the activity ends. false: the events then end.

interface FakeSource:
  runs: Map<String, FakeSourceRun>
  subscriptions: List<{ runId, topics, fromOffset }>    # each subscribe call
  wakes: List<String>                                    # the runId of each wake (TMPRA9)
  append(runId, event)                                   # adds an event to an open run
```

A subscription returns the run's events whose topic is one of `topics` and whose offset is at least `fromOffset`, in order.

## Recording adapter

```pseudo
# An adapter factory whose adapters record every call in `log`. Each adapter's write() records the
# event, and then calls `on_write(event)` if given, whose exception write() then throws. The adapters
# have an abort() only if `with_abort` is true.
recording_adapter(log: RecordingAdapterLog, on_write?: (event) => Void, handoff?: Any,
                  with_abort = false) => RelayAdapterFactory

interface RecordingAdapterLog:
  created: List<{ channel: String, handoff: Any }>   # channel is the channel's name
  calls: List<String>      # "write:<offset>", "flush", "close", "abort", in order
  written: List<RelayEvent>   # the event of each write() call
```

`flush()` and `close()` resolve with `{ handoff: <handoff> }`, `"h1"` by default.

## Relay workflow tests

The Temporal server caps an activity's timeouts at its workflow's execution timeout, so a test that starts the relay workflow must give it an execution timeout longer than an hour, or none, for TMPRW2 to see the relay's defaults.

The relay workflow and `startAblyRelay` tests run in the workflow harness (`helpers/workflow_harness.md`), with:

- a stub `ably.relay.route` activity, scripted per test with a list of results or failures to return in turn for each route index, which records each input it receives;
- for `ablyRelayWorkflow` tests, a **signal recorder** workflow that stands in for the source: it records each `ably.relay.completed` signal it receives, and closes when the test asks it to;
- for `startAblyRelay` tests, a **fake stream** passed in place of a Workflow Stream (TMPR10), which records each `topic(name).publish(data)` call, and the real `ablyRelayWorkflow`.

```pseudo
route_result(status, offset, runId, completedRunId?, skipped = 0) =>
  { status, offset, handoff: null, runId, skipped, completedRunId }
```

The routes of a relay run concurrently, so the order in which their activities return is not fixed. Where a test depends on it, a scripted result can be gated:

```pseudo
# The stub activity waits until `condition` holds before it returns `result`. Conditions:
#   signalled          the source has received at least one ably.relay.completed signal
#   route_done(i)      route i's activity has returned all its scripted results, or failed
gated(condition, result)
```
