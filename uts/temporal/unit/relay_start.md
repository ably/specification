# startAblyRelay Tests

Spec points: `TMPR4`, `TMPR5a`, `TMPR5b`, `TMPR5c`, `TMPR5d`, `TMPR5e`, `TMPR6a`, `TMPR6b`, `TMPR6c`, `TMPR7a`, `TMPR7b`, `TMPR8a`, `TMPR8b`, `TMPR8c`, `TMPR8d`, `TMPR8e`, `TMPR8f`

## Test Type

Unit test in a Temporal test environment (`helpers/workflow_harness.md`). `body` calls `startAblyRelay` with a fake stream (`helpers/relay_harness.md`) that records each `topic(name).publish(data)` call. No relay worker runs, so the child relay workflow starts but never runs an activity, unless the test signals the source itself.

```pseudo
route = { topics: ["agent"], adapter: "events", channel: "chat" }
stream = FakeStream()     # stream.published: List<{ topic, data }>
```

Not covered: `TMPR5f` (cron schedules) and `TMPR6d` (a later run of the chain), which need a workflow started with a cron schedule or one that continues as new. An implementation should test them in its own suite.

---

## TMPR5 - Invalid options

**Test ID**: `temporal/unit/TMPR5/invalid-options-0`

**Spec requirement:** `startAblyRelay` raises an invalid-argument failure (40003, 400) before it starts anything, for each invalid option.

### Test Steps
```pseudo
cases = [
  { routes: [] },                                                                  # TMPR5a
  { routes: "chat" },                                                              # TMPR5a
  { routes: [route, { topics: [], adapter: "events", channel: "c" }] },           # TMPR5b
  { routes: [{ topics: ["agent", ""], adapter: "events", channel: "c" }] },        # TMPR5b
  { routes: [{ topics: ["__ably"], adapter: "events", channel: "c" }] },           # TMPR5c
  { routes: [{ topics: ["agent"], adapter: "", channel: "c" }] },                  # TMPR5d
  { routes: [{ topics: ["agent"], adapter: "events" }] },                          # TMPR5d
  { routes: [route], checkpointBudget: 0 },                                        # TMPR5e
  { routes: [route], idleCheckpointMs: 1.5 },                                      # TMPR5e
  { routes: [route], completeTimeoutMs: -1 }                                       # TMPR5e
]
FOR options IN cases:
  run = run_workflow(body: () => capture_error(() => startAblyRelay(stream, options)))
  ASSERT run.result.is_application_failure == true
  ASSERT run.result.details.code == 40003
  ASSERT run.result.details.statusCode == 400
  ASSERT run.result.nonRetryable == true
  ASSERT the history of run has no child workflow started
```

### Assertions
```pseudo
# The message for the third case, whose invalid route is routes[1], names the route by its index.
ASSERT the third case's failure message CONTAINS "route 1"
```

---

## TMPR6 - Starts the relay as a child workflow

**Test ID**: `temporal/unit/TMPR6/start-child-0`

| Spec | Requirement |
|------|-------------|
| TMPR6a | The child's ID is `<workflowId>:ably:<firstExecutionRunId>` |
| TMPR6b | Its parent close policy is `ABANDON` |
| TMPR6c | Its input is `{ sourceWorkflowId, sourceRunId, routes, checkpoints, activityOptions }` |
| TMPR2a | Its type is `ablyRelayWorkflow` |

### Test Steps
```pseudo
run = run_workflow(body: () => {
  AWAIT startAblyRelay(stream, { routes: [route], checkpointBudget: 5, activityOptions: { heartbeatTimeout: "10 seconds" } })
  RETURN workflowInfo()
})
child = the StartChildWorkflowExecutionInitiated event in run's history
```

### Assertions
```pseudo
info = run.result
ASSERT child.workflowType == "ablyRelayWorkflow"
ASSERT child.workflowId == info.workflowId + ":ably:" + info.firstExecutionRunId
ASSERT child.parentClosePolicy == ABANDON
ASSERT child.input == {
  sourceWorkflowId: info.workflowId,
  sourceRunId: info.firstExecutionRunId,
  routes: [route],
  checkpoints: { checkpointBudget: 5 },
  activityOptions: { heartbeatTimeout: "10 seconds" }
}
```

The test terminates the child workflow when it ends.

---

## TMPR8 - complete() publishes a completion event and returns the answer

**Test ID**: `temporal/unit/TMPR8/complete-succeeded-0`

| Spec | Requirement |
|------|-------------|
| TMPR8b | `complete()` publishes `{ type: "__ably_completion", runId }` to `__ably` |
| TMPR7b | A signal with the run's own run ID answers it |
| TMPR8f | With no failed route, it resolves `{ status: "succeeded", routes }` |
| TMPR8a | A second call raises an Ably failure 40000/400, non-retryable |

### Test Steps
```pseudo
outcomes = [{ channel: "chat", topics: ["agent"], status: "completed", skipped: 0 }]
run = run_workflow(body: () => {
  relay = AWAIT startAblyRelay(stream, { routes: [route] })
  completing = relay.complete()
  # The test sends the signal from outside once the completion event is published:
  #   signal(workflowId, runId, "ably.relay.completed",
  #          { sourceRunId: firstExecutionRunId, completedRunId: runId, routes: outcomes })
  result = AWAIT completing
  second = capture_error(() => relay.complete())
  RETURN { result, second, published: stream.published, runId: workflowInfo().runId }
})
```

### Assertions
```pseudo
ASSERT run.result.published == [{ topic: "__ably", data: { type: "__ably_completion", runId: run.result.runId } }]
ASSERT run.result.result == { status: "succeeded", routes: outcomes }
ASSERT run.result.second.details.code == 40000
ASSERT run.result.second.details.statusCode == 400
ASSERT run.result.second.nonRetryable == true
```

---

## TMPR7a - Signals for another source or run are ignored

**Test ID**: `temporal/unit/TMPR7a/ignore-other-signals-0`

| Spec | Requirement |
|------|-------------|
| TMPR7a | A signal whose `sourceRunId` is not the first execution run ID is ignored |
| TMPR7b | A signal for another run is ignored; one without `completedRunId` answers |
| TMPR8e | A failed route makes `complete()` resolve `{ status: "failed", routes }`, and warn with the failed indexes |

### Test Steps
```pseudo
failed = [{ channel: "chat", topics: ["agent"], status: "failed", skipped: 0, error: { message: "x" } }]
run = run_workflow(body: () => {
  relay = AWAIT startAblyRelay(stream, { routes: [route], completeTimeoutMs: 600000 })
  RETURN AWAIT relay.complete()
})
# The test sends, in order, once the completion event is published:
#   { sourceRunId: "another-run", routes: [] }                                     ignored (TMPR7a)
#   { sourceRunId: <first run ID>, completedRunId: "another-run", routes: [] }     ignored (TMPR7b)
#   { sourceRunId: <first run ID>, routes: failed }                                answers (TMPR7b)
```

### Assertions
```pseudo
ASSERT run.result == { status: "failed", routes: failed }
ASSERT the worker logged a warning with attributes routes == [0]
```

---

## TMPR8d - complete() times out

**Test ID**: `temporal/unit/TMPR8d/complete-timeout-0`

**Spec requirement:** If no answer arrives within `completeTimeoutMs`, `complete()` warns with `completeTimeoutMs`, and resolves `{ status: "timed-out", routes: [] }`.

### Test Steps
```pseudo
run = run_workflow(body: () => {
  relay = AWAIT startAblyRelay(stream, { routes: [route], completeTimeoutMs: 1000 })
  RETURN AWAIT relay.complete()
})
```

### Assertions
```pseudo
ASSERT run.result == { status: "timed-out", routes: [] }
ASSERT the worker logged a warning with attributes completeTimeoutMs == 1000
```

Note: in a time-skipping test environment the timeout elapses at once. Otherwise the test waits for it.
