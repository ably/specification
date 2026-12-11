# Workflow Client Tests

Spec points: `TMPC1b`, `TMPC2d`, `TMPC3a`, `TMPC3b`, `TMPC3c`, `TMPC3d`, `TMPC4`, `TMPC5`, `TMPC6`, `TMPC7`, `TMPC8`, `TMPF3`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`.

---

## TMPC1b - Constructing the client outside a workflow

**Test ID**: `temporal/unit/TMPC1b/construct-outside-workflow-0`

**Spec requirement:** Constructing a `TemporalAblyHttpClient` must not schedule an activity or call an API that only works inside a running workflow, so that it may be constructed when a workflow module is loaded.

### Test Steps
```pseudo
# Outside any workflow
client = TemporalAblyHttpClient()
channel = client.channels.get("chat")
```

### Assertions
```pseudo
ASSERT client IS TemporalAblyHttpClient    # no error was raised
ASSERT channel.name == "chat"
```

---

## TMPC2d - activityOptions and localActivityOptions together

**Test ID**: `temporal/unit/TMPC2d/both-options-task-failure-0`

**Spec requirement:** Setting both options throws the language's standard invalid-argument error, which fails the workflow task rather than the workflow.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(activityOptions: { startToCloseTimeout: "10s" },
                                  localActivityOptions: { startToCloseTimeout: "10s" })
  AWAIT client.time()
})
```

### Assertions
```pseudo
ASSERT run.task_failure IS the language's invalid-argument error    # TypeError in JavaScript, seen in the
                                                                   # failure's stack trace
ASSERT run.failure == null
ASSERT run.calls.length == 0
```

---

## TMPC3a - Regular activity with the default timeout

**Test ID**: `temporal/unit/TMPC3a/default-activity-options-0`

**Spec requirement:** Each operation schedules exactly one regular activity, with a default `startToCloseTimeout` of 30 seconds.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  RETURN AWAIT client.time()
})
```

### Assertions
```pseudo
ASSERT run.result == 1700000000000
ASSERT run.calls.length == 1
ASSERT run.calls[0].name == "ably.time"
ASSERT run.calls[0].isLocal == false
ASSERT run.scheduled.length == 1
ASSERT run.scheduled[0].startToCloseTimeoutMs == 30000
```

---

## TMPC3a - activityOptions over the defaults

**Test ID**: `temporal/unit/TMPC3a/activity-options-applied-1`

**Spec requirement:** `activityOptions` are applied over the default, field by field.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(activityOptions: {
    startToCloseTimeout: "10 seconds",
    retry: { maximumAttempts: 3 }
  })
  AWAIT client.time()
})
```

### Assertions
```pseudo
ASSERT run.scheduled[0].startToCloseTimeoutMs == 10000
ASSERT run.scheduled[0].retry.maximumAttempts == 3
```

---

## TMPC3b - Local activities

**Test ID**: `temporal/unit/TMPC3b/local-activity-options-0`

**Spec requirement:** With `localActivityOptions`, each operation runs as a local activity, with the options applied over the default `startToCloseTimeout` of 30 seconds.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(localActivityOptions: { retry: { maximumAttempts: 2 } })
  AWAIT client.channels.get("chat").publish("status", "thinking")
})
```

### Assertions
```pseudo
ASSERT run.calls.length == 1
ASSERT run.calls[0].name == "ably.channel.publish"
ASSERT run.calls[0].isLocal == true
ASSERT run.calls[0].startToCloseTimeoutMs == 30000
ASSERT run.scheduled.length == 0      # no regular activity was scheduled
```

---

## TMPC4 - Activity summaries

**Test ID**: `temporal/unit/TMPC4/summaries-0`

| Spec | Requirement |
|------|-------------|
| TMPC4a | `<operation> <channel>` for channel operations |
| TMPC4b | `time` |
| TMPC4c | `request <METHOD> <path>`, without params |
| TMPC4d | `batchPublish (<n> channels)` with distinct names, `batchPresence (<n> channels)`, `1 channel` |
| TMPC4e | `push.admin.<path>` |
| TMPC4f | `<summary> (<relation> page)` for a related page |

### Setup
```pseudo
responders = {
  "ably.channel.history": (input) =>
    input.params == { "page": "2" }
      ? { "items": [], "links": {} }
      : { "items": [], "links": { "next": { "page": "2" } } }
}
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  channel = client.channels.get("chat:123")
  AWAIT channel.publish("e", "d")
  AWAIT channel.presence.get()
  page = AWAIT channel.history()
  AWAIT page.next()
  AWAIT client.time()
  AWAIT client.request("post", "/keys", 3, { "secret": "s" }, { "a": 1 })
  AWAIT client.batchPublish([
    { channels: ["a", "b"], messages: [{ name: "x" }] },
    { channels: ["b"], messages: [{ name: "y" }] }
  ])
  AWAIT client.batchPresence(["a"])
  AWAIT client.push.admin.deviceRegistrations.save({ id: "device-1" })
}, responders)
```

### Assertions
```pseudo
ASSERT run.scheduled.map(a => a.summary) == [
  "publish chat:123",
  "presence.get chat:123",
  "history chat:123",
  "history chat:123 (next page)",
  "time",
  "request POST /keys",
  "batchPublish (2 channels)",
  "batchPresence (1 channel)",
  "push.admin.deviceRegistrations.save"
]
```

---

## TMPC3c - A summary in the options is overridden

**Test ID**: `temporal/unit/TMPC3c/summary-overrides-options-0`

**Spec requirement:** The integration's summary overrides any summary in the options.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(activityOptions: { summary: "mine" })
  AWAIT client.channels.get("chat").status()
})
```

### Assertions
```pseudo
ASSERT run.scheduled[0].summary == "status chat"
```

---

## TMPC3d - A failed activity rejects with an activity failure

**Test ID**: `temporal/unit/TMPC3d/activity-failure-0`

**Spec requirement:** If the activity fails, the operation rejects with the activity failure whose cause is the activity's failure.

### Setup
```pseudo
DETAILS = { "code": 40160, "statusCode": 401, "message": "Not permitted" }
responders = { "ably.channel.publish": (input) => RAISE ably_failure(DETAILS, nonRetryable: true) }
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  RETURN capture_error(() => client.channels.get("chat").publish("e", "d"))
}, responders)
```

### Assertions
```pseudo
ASSERT run.result.is_activity_failure == true
ASSERT run.result.activity_type == "ably.channel.publish"
ASSERT run.result.details == DETAILS
ASSERT run.calls.length == 1    # non-retryable, so not retried
```

---

## TMPC5 - time()

**Test ID**: `temporal/unit/TMPC5/time-0`

**Spec requirement:** `time()` runs `ably.time` with no input and resolves with its result.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => AWAIT TemporalAblyHttpClient().time())
```

### Assertions
```pseudo
ASSERT run.result == 1700000000000
ASSERT run.calls[0].input == null
```

---

## TMPC6a - request() with an invalid method or path

**Test ID**: `temporal/unit/TMPC6a/invalid-method-path-0`

**Spec requirement:** A `method` or `path` that is not a string raises an invalid-argument failure (TMPF3) before any activity is scheduled.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  RETURN [
    capture_error(() => client.request(42, "/time", 3)),
    capture_error(() => client.request("get", null, 3))
  ]
})
```

### Assertions
```pseudo
FOR error IN run.result:
  ASSERT error.is_application_failure == true
  ASSERT error.type == "AblyError"
  ASSERT error.nonRetryable == true
  ASSERT error.details.code == 40003
  ASSERT error.details.statusCode == 400
  ASSERT error.details.href == "https://help.ably.io/error/40003"
  ASSERT error.details.remediation IS String
ASSERT run.result[0].details.message CONTAINS "method"
ASSERT run.result[1].details.message CONTAINS "path"
ASSERT run.calls.length == 0
```

---

## TMPC6b - request() input and result

**Test ID**: `temporal/unit/TMPC6b/request-input-0`

**Spec requirement:** `request()` runs `ably.request` with its arguments, and resolves with a `TemporalAblyHttpPaginatedResponse`.

### Setup
```pseudo
responders = { "ably.request": (input) => {
  "items": [{ "n": 1 }], "links": {}, "statusCode": 201, "success": true,
  "headers": { "content-type": "application/json" }
} }
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  response = AWAIT TemporalAblyHttpClient().request("post", "/things", 3, { "q": "1" }, { "a": 1 }, { "X-Custom": "y" })
  RETURN { items: response.items, statusCode: response.statusCode, success: response.success,
           errorCode: response.errorCode, errorMessage: response.errorMessage, headers: response.headers }
}, responders)
```

### Assertions
```pseudo
ASSERT run.calls[0].name == "ably.request"
ASSERT run.calls[0].input == {
  "method": "post", "path": "/things", "version": 3,
  "params": { "q": "1" }, "body": { "a": 1 }, "headers": { "X-Custom": "y" }
}
ASSERT run.result == {
  items: [{ "n": 1 }], statusCode: 201, success: true,
  errorCode: null, errorMessage: null, headers: { "content-type": "application/json" }
}
```

---

## TMPC7 - batchPublish() input

**Test ID**: `temporal/unit/TMPC7/batch-publish-input-0`

**Spec requirement:** `batchPublish()` runs `ably.batchPublish` with `specs` in the form the caller passed: one spec, or an array.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(idempotentPublishing: false)
  single = AWAIT client.batchPublish({ channels: ["a"], messages: [{ name: "x" }] })
  many = AWAIT client.batchPublish([{ channels: ["a"], messages: [{ name: "x" }] }])
  RETURN [single, many]
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input == { "specs": { "channels": ["a"], "messages": [{ "name": "x" }] } }
ASSERT run.calls[1].input == { "specs": [{ "channels": ["a"], "messages": [{ "name": "x" }] }] }
ASSERT run.result[0] == { "successCount": 0, "failureCount": 0, "results": [] }
ASSERT run.result[1] == [{ "successCount": 0, "failureCount": 0, "results": [] }]
```

---

## TMPC8a - batchPresence() with invalid channels

**Test ID**: `temporal/unit/TMPC8a/invalid-channels-0`

**Spec requirement:** If `channels` is not an array of strings, `batchPresence()` raises an invalid-argument failure.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  RETURN [
    capture_error(() => client.batchPresence("a,b")),
    capture_error(() => client.batchPresence(["a", 1]))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.calls.length == 0
```

---

## TMPC8b - batchPresence() input and decoded result

**Test ID**: `temporal/unit/TMPC8b/batch-presence-decoded-0`

**Spec requirement:** `batchPresence()` runs `ably.batchPresence`, and decodes the presence messages of each success result per TMPB5.

### Setup
```pseudo
responders = { "ably.batchPresence": (input) => [{
  "successCount": 1, "failureCount": 0,
  "results": [{ "channel": "a", "presence": [{ "clientId": "c1", "data": "AQID", "encoding": "base64" }] }]
}] }
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  batches = AWAIT TemporalAblyHttpClient().batchPresence(["a"])
  RETURN batches[0].results[0].presence[0]
}, responders)
```

### Assertions
```pseudo
ASSERT run.calls[0].input == { "channels": ["a"] }
ASSERT run.result.data IS Bytes
ASSERT run.result.data == bytes([1, 2, 3])
ASSERT run.result.encoding == null
```
