# Relay Workflow Tests

Spec points: `TMPR2a`, `TMPRW1b`, `TMPRW2`, `TMPRW3`, `TMPRW3a`, `TMPRW3b`, `TMPRW5`, `TMPRW5a`, `TMPRW5b`, `TMPRW5c`, `TMPRW6a`, `TMPRW6b`, `TMPRW6c`

## Test Type

Unit test in a Temporal test environment (`helpers/workflow_harness.md`), with a stub `ably.relay.route` activity and a signal recorder workflow standing in for the source (`helpers/relay_harness.md`).

## Setup

```pseudo
# Starts the signal recorder as the source, then ablyRelayWorkflow (by its type name, TMPR2a) with
# `input`, and waits for the relay to close. `results[i]` is the list of results or failures the stub
# activity returns, in turn, for route index i.
run_relay(input, results) => RelayRun {
  relay: WorkflowRun,               # the relay workflow's run, as in the workflow harness
  signals: List<Any>,               # the signals the source received, in order
  source_run_id: String
}

source_input(routes, activityOptions = null) => {
  sourceWorkflowId: <the signal recorder's workflow ID>,
  sourceRunId: <its run ID>,
  routes,
  checkpoints: { checkpointBudget: 10 },
  activityOptions
}

route_a = { topics: ["agent"], adapter: "events", channel: "chat-a" }
route_b = { topics: ["status"], adapter: "events", channel: "chat-b" }
```

---

## TMPRW1b - The first activity of each route

**Test ID**: `temporal/unit/TMPRW1b/initial-state-0`

| Spec | Requirement |
|------|-------------|
| TMPRW1b | Without `state`, each route starts at offset 0, handoff `null`, `runId` `sourceRunId` |
| TMPRW3 | The activity input is `{ sourceWorkflowId, route, routeIndex, checkpoint, options }` |
| TMPRW3a | The next activity starts from the previous result |
| TMPRW6c | The relay completes once no route is running and none failed |

### Test Steps
```pseudo
input = source_input([route_a])
run = run_relay(input, [[
  route_result("checkpoint", 4, "r1") WITH handoff = "h4",
  route_result("source-closed", 6, "r1")
]])
calls = run.relay.calls
```

### Assertions
```pseudo
ASSERT calls.length == 2
ASSERT calls[0].name == "ably.relay.route"
ASSERT calls[0].input == {
  sourceWorkflowId: input.sourceWorkflowId, route: route_a, routeIndex: 0,
  checkpoint: { offset: 0, handoff: null, runId: input.sourceRunId },
  options: { checkpointBudget: 10 }
}
ASSERT calls[1].input.checkpoint == { offset: 4, handoff: "h4", runId: "r1" }
ASSERT run.relay.failure IS null
ASSERT run.signals == []        # no route reached a completion
```

---

## TMPRW2 - Activity options

**Test ID**: `temporal/unit/TMPRW2/activity-options-0`

**Spec requirement:** The relay activities run with `activityOptions` over a 1 hour `startToCloseTimeout`, a 30 second `heartbeatTimeout`, and a retry policy of 1 s initial interval, 10 s maximum interval and 30 attempts. The fields of `activityOptions.retry` apply one by one.

### Test Steps
```pseudo
default_run = run_relay(source_input([route_a]), [[route_result("source-closed", 0, "r1")]])
custom_run = run_relay(
  source_input([route_a], activityOptions: { heartbeatTimeout: "5 seconds", retry: { maximumAttempts: 3 } }),
  [[route_result("source-closed", 0, "r1")]])
```

### Assertions
```pseudo
d = default_run.relay.scheduled[0]
ASSERT d.startToCloseTimeoutMs == 3600000
ASSERT d.heartbeatTimeoutMs == 30000
ASSERT d.retry.initialInterval == 1 second
ASSERT d.retry.maximumInterval == 10 seconds
ASSERT d.retry.maximumAttempts == 30

c = custom_run.relay.scheduled[0]
ASSERT c.startToCloseTimeoutMs == 3600000
ASSERT c.heartbeatTimeoutMs == 5000
ASSERT c.retry.initialInterval == 1 second
ASSERT c.retry.maximumInterval == 10 seconds
ASSERT c.retry.maximumAttempts == 3
```

---

## TMPRW5 - Answers complete() once every route has reached it

**Test ID**: `temporal/unit/TMPRW5/answer-completion-0`

| Spec | Requirement |
|------|-------------|
| TMPRW3a | `skipped` adds up; `completedRunId` is kept |
| TMPRW5 | The answer waits for every route that has not failed |
| TMPRW5a | Each run is answered once |
| TMPRW5b | The signal goes to that run, with `{ sourceRunId, completedRunId, routes }` |

### Test Steps
```pseudo
input = source_input([route_a, route_b])
R = input.sourceRunId
run = run_relay(input, [
  [route_result("checkpoint", 3, R, skipped: 1),
   route_result("completed", 5, R, completedRunId: R, skipped: 1),
   gated(signalled, route_result("completed", 7, R, completedRunId: R)),
   gated(signalled, route_result("source-closed", 7, R))],
  [route_result("completed", 2, R, completedRunId: R),
   gated(signalled, route_result("source-closed", 2, R))]
])
```

### Assertions
```pseudo
ASSERT run.signals == [{
  sourceRunId: R,
  completedRunId: R,
  routes: [
    { channel: "chat-a", topics: ["agent"], status: "completed", skipped: 2 },
    { channel: "chat-b", topics: ["status"], status: "completed", skipped: 0 }
  ]
}]
ASSERT run.relay.failure IS null
```

The gates keep both routes from closing before the answer: a `source-closed` route would hold it up. Route `chat-a` reaches the same completion again after the answer, which must not answer it twice (TMPRW5a).

---

## TMPRW5c - A signal that cannot be delivered

**Test ID**: `temporal/unit/TMPRW5c/signal-not-delivered-0`

**Spec requirement:** If the signal cannot be delivered, the relay logs a warning with `sourceWorkflowId` and `error`, and carries on.

### Test Steps
```pseudo
# The signal recorder closes before the relay answers.
input = source_input([route_a])
close_source(input.sourceWorkflowId)
run = run_relay(input, [[
  route_result("completed", 2, input.sourceRunId, completedRunId: input.sourceRunId),
  route_result("source-closed", 2, input.sourceRunId)
]])
```

### Assertions
```pseudo
ASSERT run.relay.failure IS null
ASSERT run.relay.calls.length == 2
ASSERT the relay's worker logged a warning with attributes sourceWorkflowId == input.sourceWorkflowId and error
```

---

## TMPRW3b - A failed route

**Test ID**: `temporal/unit/TMPRW3b/route-failure-0`

| Spec | Requirement |
|------|-------------|
| TMPRW3b | A failed activity marks the route failed, with the failure's message and type; the other routes carry on |
| TMPRW5 | A failed route does not hold up the answer |
| TMPRW6b | The relay fails with a non-retryable `AblyRelayRouteFailed` naming each failed route's channel and error, with the outcomes as its first detail |

### Test Steps
```pseudo
input = source_input([route_a, route_b])
R = input.sourceRunId
run = run_relay(input, [
  [ApplicationFailure(message: "rejected", type: "AblyError", nonRetryable: true)],
  [gated(route_done(0), route_result("completed", 2, R, completedRunId: R)),
   gated(signalled, route_result("source-closed", 2, R))]
])
```

### Assertions
```pseudo
outcomes = [
  { channel: "chat-a", topics: ["agent"], status: "failed", skipped: 0, error: { message: "rejected", type: "AblyError" } },
  { channel: "chat-b", topics: ["status"], status: "completed", skipped: 0 }
]
ASSERT run.signals == [{ sourceRunId: R, completedRunId: R, routes: outcomes }]
ASSERT run.relay.calls.filter(c => c.input.routeIndex == 1).length == 2
failure = run.relay.failure.cause         # the application failure the workflow failed with
ASSERT failure.type == "AblyRelayRouteFailed"
ASSERT failure.nonRetryable == true
ASSERT failure.message CONTAINS "chat-a"
ASSERT failure.message CONTAINS "rejected"
ASSERT failure.details[0] == outcomes
```

---

## TMPRW6a - Every route failed

**Test ID**: `temporal/unit/TMPRW6a/all-routes-failed-0`

**Spec requirement:** If every route has failed, the relay signals the source's latest run with `{ sourceRunId, routes }`, without `completedRunId`.

### Test Steps
```pseudo
input = source_input([route_a])
run = run_relay(input, [[ApplicationFailure(message: "bad", type: "AblyRelayInvalidAdapter", nonRetryable: true)]])
```

### Assertions
```pseudo
ASSERT run.signals == [{
  sourceRunId: input.sourceRunId,
  routes: [{ channel: "chat-a", topics: ["agent"], status: "failed", skipped: 0,
             error: { message: "bad", type: "AblyRelayInvalidAdapter" } }]
}]
ASSERT run.relay.failure.cause.type == "AblyRelayRouteFailed"
```
