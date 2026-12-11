# Relay Activity Tests

Spec points: `TMPRA1c`, `TMPRA3a`, `TMPRA3b`, `TMPRA3c`, `TMPRA3d`, `TMPRA4`, `TMPRA4a`, `TMPRA4b`, `TMPRA4c`, `TMPRA5a`, `TMPRA5b`, `TMPRA5c`, `TMPRA6a`, `TMPRA6b`, `TMPRA6c`, `TMPRA7a`, `TMPRA7b`, `TMPRA7c`, `TMPRA8a`, `TMPRA8b`, `TMPRA8c`, `TMPRA9`, `TMPRA11`

## Test Type

Unit test. The relay activity runs in an activity context (`helpers/activity_harness.md`), with a fake pool, a fake source and recording adapters (`helpers/relay_harness.md`). No Temporal server or Ably connection is used.

## Setup

```pseudo
pool = FakePool()
log = RecordingAdapterLog()
adapters = { "events": recording_adapter(log) }
source = FakeSource()
activity = relay_activity(pool, adapters, source)     # implementation-specific seam for the fake source

route = { topics: ["agent"], adapter: "events", channel: "chat" }
input(checkpoint = { offset: 0, handoff: null, runId: "run-1" }, options = {}) =>
  { sourceWorkflowId: "wf", route, routeIndex: 0, checkpoint, options }

# A source run with route events at the given offsets, and data "e<offset>".
run_with(runId, offsets, open = false, next = null) =>
  FakeSourceRun(runId, events: offsets.map(o => { topic: "agent", offset: o, data: "e" + o }), open, next)
```

Unless stated, the activity runs with `ActivityInfo(startToCloseTimeoutMs: 3600000)`.

---

## TMPRA3a - Unknown adapter

**Test ID**: `temporal/unit/TMPRA3a/unknown-adapter-0`

**Spec requirement:** A route whose adapter is not registered fails the activity with a non-retryable application failure of type `AblyRelayUnknownAdapter`, whose message names the adapter and the registered adapters, before anything is read.

### Test Steps
```pseudo
source.runs["run-1"] = run_with("run-1", [0])
AWAIT run_activity(activity, input() WITH route.adapter = "missing") FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.type == "AblyRelayUnknownAdapter"
ASSERT failure.nonRetryable == true
ASSERT failure.message CONTAINS "missing"
ASSERT failure.message CONTAINS "events"
ASSERT source.subscriptions == []
```

---

## TMPRA3c - Invalid adapter

**Test ID**: `temporal/unit/TMPRA3c/invalid-adapter-0`

**Spec requirement:** A factory that returns something without `write`, `flush` and `close`, or with an `abort` that is not a method, fails the activity with a non-retryable application failure of type `AblyRelayInvalidAdapter`. The channel is still released (TMPRA3d).

### Test Steps
```pseudo
FOR returned IN [null, { write: fn, flush: fn }, { write: fn, flush: fn, close: fn, abort: "no" }]:
  adapters["bad"] = (channel, handoff) => returned
  source.runs["run-1"] = run_with("run-1", [0])
  AWAIT run_activity(activity, input() WITH route.adapter = "bad") FAILS WITH failure
  ASSERT failure.type == "AblyRelayInvalidAdapter"
  ASSERT failure.nonRetryable == true
ASSERT pool.channels["chat"].released == 3
```

---

## TMPRA4 - Relays route events and returns at a completion event

**Test ID**: `temporal/unit/TMPRA4/relay-to-completion-0`

| Spec | Requirement |
|------|-------------|
| TMPRA3b | The adapter is created with the route's channel from the pool and `checkpoint.handoff` |
| TMPRA4 | The activity subscribes to `checkpoint.runId`, to the route's topics and `__ably`, from `checkpoint.offset` |
| TMPRA4a | A completion event closes the adapter, and returns `completed` with `completedRunId` and the close handoff |
| TMPRA4b | Other `__ably` events are ignored |
| TMPRA4c | Route events are written as `{ topic, offset, data }` |
| TMPRA3d | The channel is released |

### Setup
```pseudo
source.runs["run-2"] = FakeSourceRun("run-2", events: [
  { topic: "agent", offset: 5, data: { "text": "a" } },
  { topic: "__ably", offset: 6, data: { "type": "__ably_wake" } },
  { topic: "agent", offset: 7, data: "b" },
  { topic: "__ably", offset: 8, data: { "type": "__ably_completion", "runId": "run-2" } },
  { topic: "agent", offset: 9, data: "after" }
])
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input({ offset: 5, handoff: "h0", runId: "run-2" }))
```

### Assertions
```pseudo
ASSERT source.subscriptions == [{ runId: "run-2", topics: ["agent", "__ably"], fromOffset: 5 }]
ASSERT log.created == [{ channel: "chat", handoff: "h0" }]
ASSERT log.calls == ["write:5", "write:7", "close"]
ASSERT log.written[0] == { topic: "agent", offset: 5, data: { "text": "a" } }
ASSERT result == { status: "completed", offset: 9, handoff: "h1", runId: "run-2", skipped: 0, completedRunId: "run-2" }
ASSERT pool.channels["chat"].released == 1
```

---

## TMPRA5a - Unsupported events are skipped

**Test ID**: `temporal/unit/TMPRA5a/skip-unsupported-0`

**Spec requirement:** An event whose `write()` throws an object of type `AblyRelayUnsupportedEvent` is skipped, counted in `skipped`, and logged with `route`, `adapter`, `topic` and `offset`. It does not count towards the budget.

### Setup
```pseudo
adapters["events"] = recording_adapter(log, on_write: e => IF e.offset == 1: THROW unsupportedRelayEvent("secret reason"))
source.runs["run-1"] = run_with("run-1", [0, 1, 2], open: true)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input(options: { checkpointBudget: 2 }))
```

### Assertions
```pseudo
ASSERT result.status == "checkpoint"
ASSERT result.offset == 3
ASSERT result.skipped == 1
ASSERT log.calls == ["write:0", "write:1", "write:2", "flush"]
warning = observations.log.find(l => l.level == "WARN")
ASSERT warning.attributes == { route: 0, adapter: "events", topic: "agent", offset: 1 }
ASSERT toJson(warning) DOES NOT CONTAIN "secret reason"
```

---

## TMPRA5b - write must not return a future

**Test ID**: `temporal/unit/TMPRA5b/async-write-0`

**Spec requirement:** A `write()` that returns a promise or other thenable fails the activity with a non-retryable application failure of type `AblyRelayInvalidAdapter`.

### Test Steps
```pseudo
adapters["events"] = (channel, handoff) => { write: e => resolved_future(), flush: ..., close: ... }
source.runs["run-1"] = run_with("run-1", [0])
AWAIT run_activity(activity, input()) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.type == "AblyRelayInvalidAdapter"
ASSERT failure.nonRetryable == true
```

---

## TMPRA5c - A write error fails the attempt and aborts the adapter

**Test ID**: `temporal/unit/TMPRA5c/write-error-0`

| Spec | Requirement |
|------|-------------|
| TMPRA5c | Any other error from `write()` fails the activity per TMPRA8 |
| TMPRA8a | The adapter is aborted, not flushed or closed |
| TMPRA8c | The error is converted per TMPW4 |
| TMPRA11 | The log lines do not carry the channel name or the error's message |

### Setup
```pseudo
adapters["events"] = recording_adapter(log, with_abort: true,
  on_write: e => THROW ErrorInfo(message: "chat is rejected", code: 40160, statusCode: 401))
source.runs["run-1"] = run_with("run-1", [0])
```

### Test Steps
```pseudo
AWAIT run_activity(activity, input()) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.type == "AblyError"
ASSERT failure.nonRetryable == true          # 401, per TMPW4b
ASSERT log.calls == ["write:0", "abort"]
ASSERT pool.channels["chat"].released == 1
FOR line IN observations.log WHERE line.message STARTS WITH "Ably: ":    # the integration's own lines
  ASSERT toJson(line) DOES NOT CONTAIN "chat"
```

---

## TMPRA8a - An abort that throws is logged

**Test ID**: `temporal/unit/TMPRA8a/abort-throws-0`

**Spec requirement:** If `abort()` throws, the activity logs a warning with `errorType`, and fails with the attempt's own error.

### Setup
```pseudo
adapters["events"] = (channel, handoff) => {
  write: e => THROW Error("write failed"),
  flush: ..., close: ...,
  abort: () => THROW TypeError("abort failed")
}
source.runs["run-1"] = run_with("run-1", [0])
```

### Test Steps
```pseudo
AWAIT run_activity(activity, input()) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.message CONTAINS "write failed"
warning = observations.log.find(l => l.level == "WARN")
ASSERT warning.attributes.errorType == "TypeError"
```

---

## TMPRA6a - Checkpoint at the budget

**Test ID**: `temporal/unit/TMPRA6a/budget-checkpoint-0`

**Spec requirement:** After `checkpointBudget` written events, the activity flushes and returns `checkpoint` with the flush's handoff.

### Setup
```pseudo
source.runs["run-1"] = run_with("run-1", [0, 1, 2, 3], open: true)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input(options: { checkpointBudget: 3 }))
```

### Assertions
```pseudo
ASSERT log.calls == ["write:0", "write:1", "write:2", "flush"]
ASSERT result == { status: "checkpoint", offset: 3, handoff: "h1", runId: "run-1", skipped: 0 }
```

---

## TMPRA6b - Checkpoint when the route goes idle

**Test ID**: `temporal/unit/TMPRA6b/idle-checkpoint-0`

**Spec requirement:** After at least one written event, the activity checkpoints once no further event has arrived for `idleCheckpointMs`. Before the first event, it waits without an idle limit. When it ends with a read in progress, it wakes the source (TMPRA9).

### Setup
```pseudo
enable_fake_timers()
source.runs["run-1"] = run_with("run-1", [], open: true)
```

### Test Steps
```pseudo
pending = run_activity(activity, input(options: { idleCheckpointMs: 1000 }))
ADVANCE_TIME(5000)
ASSERT pending IS pending                     # nothing written yet, so no idle checkpoint
source.append("run-1", { topic: "agent", offset: 0, data: "e0" })
ADVANCE_TIME(999)
ASSERT pending IS pending
ADVANCE_TIME(1)
result = AWAIT pending
```

### Assertions
```pseudo
ASSERT result == { status: "checkpoint", offset: 1, handoff: "h1", runId: "run-1", skipped: 0 }
ASSERT source.wakes == ["run-1"]
```

---

## TMPRA6c - Checkpoint before the attempt's deadline

**Test ID**: `temporal/unit/TMPRA6c/deadline-checkpoint-0`

**Spec requirement:** The activity checkpoints at its deadline: the end of the `startToCloseTimeout` less the smaller of 10 seconds and a fifth of the timeout.

### Setup
```pseudo
enable_fake_timers()
source.runs["run-1"] = run_with("run-1", [0], open: true)
```

### Test Steps
```pseudo
# Timeout 20 s: the margin is min(10 s, 4 s) = 4 s, so the deadline is 16 s after the start.
pending = run_activity(activity, input(options: { idleCheckpointMs: 3600000 }),
                       ActivityInfo(startToCloseTimeoutMs: 20000))
ADVANCE_TIME(15999)
ASSERT pending IS pending
ADVANCE_TIME(1)
result = AWAIT pending
```

### Assertions
```pseudo
ASSERT result.status == "checkpoint"
ASSERT result.offset == 1
ASSERT log.calls == ["write:0", "flush"]
```

---

## TMPRA7a - Follows Continue-As-New

**Test ID**: `temporal/unit/TMPRA7a/continue-as-new-0`

**Spec requirement:** When a run that continued as new ends, the activity subscribes to the new run from the same offset, with the same adapter.

### Setup
```pseudo
source.runs["run-1"] = run_with("run-1", [0, 1], next: { runId: "run-2", freshStream: false })
source.runs["run-2"] = FakeSourceRun("run-2", events: [
  { topic: "agent", offset: 2, data: "e2" },
  { topic: "__ably", offset: 3, data: { "type": "__ably_completion", "runId": "run-2" } }
])
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input())
```

### Assertions
```pseudo
ASSERT source.subscriptions == [
  { runId: "run-1", topics: ["agent", "__ably"], fromOffset: 0 },
  { runId: "run-2", topics: ["agent", "__ably"], fromOffset: 2 }
]
ASSERT log.created.length == 1
ASSERT log.calls == ["write:0", "write:1", "write:2", "close"]
ASSERT result.status == "completed"
ASSERT result.runId == "run-2"
ASSERT result.completedRunId == "run-2"
```

---

## TMPRA7b - A retried run starts a fresh stream

**Test ID**: `temporal/unit/TMPRA7b/retried-run-0`

**Spec requirement:** When a run that is retried ends, the activity closes the adapter and returns `checkpoint` with offset 0, handoff `null` and the retry's run ID.

### Setup
```pseudo
source.runs["run-1"] = run_with("run-1", [0, 1], next: { runId: "run-2", freshStream: true })
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input())
```

### Assertions
```pseudo
ASSERT log.calls == ["write:0", "write:1", "close"]
ASSERT result == { status: "checkpoint", offset: 0, handoff: null, runId: "run-2", skipped: 0 }
```

---

## TMPRA7c - The source closes

**Test ID**: `temporal/unit/TMPRA7c/source-closed-0`

**Spec requirement:** When the run led to no other run, the activity closes the adapter and returns `source-closed`.

### Setup
```pseudo
source.runs["run-1"] = run_with("run-1", [0], next: null)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activity, input())
```

### Assertions
```pseudo
ASSERT log.calls == ["write:0", "close"]
ASSERT result == { status: "source-closed", offset: 1, handoff: "h1", runId: "run-1", skipped: 0 }
```

---

## TMPRA8b - Cancellation

**Test ID**: `temporal/unit/TMPRA8b/cancellation-0`

| Spec | Requirement |
|------|-------------|
| TMPRA8a | The adapter is aborted |
| TMPRA8b | The activity fails with the cancellation |
| TMPRA9 | A read in progress is woken |
| TMPRA3d | The channel is released |
| TMPRA1c | The pool is neither opened nor closed |

### Setup
```pseudo
source.runs["run-1"] = run_with("run-1", [0], open: true)
adapters["events"] = recording_adapter(log, with_abort: true)
```

### Test Steps
```pseudo
pending = run_activity(activity, input())
poll_until(() => log.calls == ["write:0"])
observations.cancel("CANCELLED")
AWAIT pending FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure IS the Temporal cancellation failure
ASSERT log.calls == ["write:0", "abort"]
ASSERT source.wakes == ["run-1"]
ASSERT pool.channels["chat"].released == 1
ASSERT pool HAS NOT BEEN opened or closed
```

---

## TMPRA8d - Cancellation ends a wait for flush

**Test ID**: `temporal/unit/TMPRA8d/cancel-during-flush-0`

**Spec requirement:** A cancellation also ends a wait for the adapter's `flush()` or `close()`.

### Setup
```pseudo
adapters["events"] = (channel, handoff) => { write: e => {}, flush: () => never_resolving_future(), close: ..., abort: () => {} }
source.runs["run-1"] = run_with("run-1", [0], open: true)
```

### Test Steps
```pseudo
pending = run_activity(activity, input(options: { checkpointBudget: 1 }))
poll_until(() => flush has been called)
observations.cancel("CANCELLED")
AWAIT pending FAILS WITH failure WITH timeout: 5 seconds
```

### Assertions
```pseudo
ASSERT failure IS the Temporal cancellation failure
```
