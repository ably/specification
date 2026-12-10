# Workflow Idempotency Tests

Spec points: `TMPI1a`, `TMPI1b`, `TMPI1e`, `TMPI2`, `TMPI3`, `TMPI3a`, `TMPI4`, `TMPI5`, `TMPI6`, `TMPI7a`, `TMPI7b`, `TMPI7c`, `TMPO3a`, `TMPB8`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`, which defines `UUID_PATTERN` and `split_id`.

---

## TMPI2 - publish() assigns message IDs

**Test ID**: `temporal/unit/TMPI2/generated-message-ids-0`

| Spec | Requirement |
|------|-------------|
| TMPI2 | Each message gets `<base>:<index>` when none has an ID |
| TMPI1a | The base is a version 4 UUID |
| TMPI1b | Each call draws a new base |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  AWAIT channel.publish([{ name: "a" }, { name: "b" }, { name: "c" }])
  AWAIT channel.publish("d", "x")
})
```

### Assertions
```pseudo
first = run.calls[0].input.messages.map(m => split_id(m.id))
second = run.calls[1].input.messages.map(m => split_id(m.id))
ASSERT first.map(id => id.index) == [0, 1, 2]
ASSERT first.every(id => id.base == first[0].base)
ASSERT first[0].base MATCHES UUID_PATTERN
ASSERT second.length == 1
ASSERT second[0].index == 0
ASSERT second[0].base MATCHES UUID_PATTERN
ASSERT second[0].base != first[0].base
```

---

## TMPI2 - Messages with IDs are sent as they are

**Test ID**: `temporal/unit/TMPI2/caller-ids-kept-1`

**Spec requirement:** If any message has a non-empty `id`, no message is assigned one. An empty `id` counts as no ID.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  AWAIT channel.publish([{ name: "a", id: "mine" }, { name: "b" }])
  AWAIT channel.publish([{ name: "c", id: "" }])
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.messages == [{ "name": "a", "id": "mine" }, { "name": "b" }]
ASSERT split_id(run.calls[1].input.messages[0].id).base MATCHES UUID_PATTERN
```

---

## TMPI1e - Idempotent publishing disabled

**Test ID**: `temporal/unit/TMPI1e/disabled-no-keys-0`

**Spec requirement:** With `idempotentPublishing: false`, no IDs or keys are derived.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat")
  AWAIT channel.publish("a", "x")
  AWAIT channel.updateMessage({ serial: "s1" })
  AWAIT channel.annotations.publish("s1", { type: "reaction:distinct.v1" })
  AWAIT channel.object.publish({ objectId: "counter:1", counterInc: { number: 1 } })
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.messages == [{ "name": "a", "data": "x" }]
ASSERT run.calls[1].input.options == null
ASSERT run.calls[2].input.annotation == { "type": "reaction:distinct.v1" }
ASSERT run.calls[3].input.operations == { "objectId": "counter:1", "counterInc": { "number": 1 } }
```

---

## TMPI1a - Replay derives the same IDs

**Test ID**: `temporal/unit/TMPI1a/replay-same-ids-0`

**Spec requirement:** Each key is the same on every replay of the workflow.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  channel = client.channels.get("chat")
  AWAIT channel.publish([{ name: "a" }, { name: "b" }])
  AWAIT channel.updateMessage({ serial: "s1" })
  AWAIT channel.annotations.publish("s1", { type: "reaction:distinct.v1" })
})
replayed = AWAIT run.replay_inputs()
```

### Assertions
```pseudo
ASSERT replayed == run.calls.map(c => c.input)
```

---

## TMPI3 - batchPublish() assigns IDs per spec

**Test ID**: `temporal/unit/TMPI3/per-spec-bases-0`

| Spec | Requirement |
|------|-------------|
| TMPI3 | Each spec without IDs gets its own base |
| TMPI3a | A single message object is treated as an array of one, and sent as a single object |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  AWAIT TemporalAblyHttpClient().batchPublish([
    { channels: ["a"], messages: [{ name: "x" }, { name: "y" }] },
    { channels: ["b"], messages: { name: "z" } },
    { channels: ["c"], messages: [{ name: "w", id: "mine" }] }
  ])
})
```

### Assertions
```pseudo
specs = run.calls[0].input.specs
first = specs[0].messages.map(m => split_id(m.id))
ASSERT first.map(id => id.index) == [0, 1]
ASSERT specs[1].messages IS Object (not an array)
ASSERT split_id(specs[1].messages.id).index == 0
ASSERT split_id(specs[1].messages.id).base != first[0].base
ASSERT specs[2].messages == [{ "name": "w", "id": "mine" }]
```

---

## TMPI4 - updateMessage() and deleteMessage() get an idempotency key

**Test ID**: `temporal/unit/TMPI4/idempotency-key-0`

**Spec requirement:** Without a caller's `idempotencyKey`, the params are sent with the call's key. A caller's key is sent as it is.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  AWAIT channel.updateMessage({ serial: "s1" }, null, { p: "1" })
  AWAIT channel.deleteMessage({ serial: "s1" })
  AWAIT channel.updateMessage({ serial: "s1" }, null, { idempotencyKey: "mine" })
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.options.p == "1"
ASSERT run.calls[0].input.options.idempotencyKey MATCHES UUID_PATTERN
ASSERT run.calls[1].input.options.idempotencyKey MATCHES UUID_PATTERN
ASSERT run.calls[1].input.options.idempotencyKey != run.calls[0].input.options.idempotencyKey
ASSERT run.calls[2].input.options == { "idempotencyKey": "mine" }
```

---

## TMPI5 - appendMessage() and patchMessage() get no key

**Test ID**: `temporal/unit/TMPI5/no-key-for-append-0`

**Spec requirement:** Appends and patches are sent without an idempotency key, even when idempotent publishing is enabled.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  AWAIT channel.appendMessage({ serial: "s1", data: "more" })
  AWAIT channel.patchMessage({ serial: "s1" }, null, { p: "1" })
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.options == null
ASSERT run.calls[1].input.options == { "p": "1" }
```

---

## TMPI6 - Annotations get an ID

**Test ID**: `temporal/unit/TMPI6/annotation-id-0`

**Spec requirement:** An annotation without an `id` is sent with `<base>:0`. One with an `id` is sent as it is.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  annotations = TemporalAblyHttpClient().channels.get("chat").annotations
  AWAIT annotations.publish("s1", { type: "reaction:distinct.v1" })
  AWAIT annotations.delete("s1", { type: "reaction:distinct.v1", id: "mine" })
})
```

### Assertions
```pseudo
id = split_id(run.calls[0].input.annotation.id)
ASSERT id.base MATCHES UUID_PATTERN
ASSERT id.index == 0
ASSERT run.calls[1].input.annotation.id == "mine"
```

---

## TMPI7c - object.publish() assigns operation IDs

**Test ID**: `temporal/unit/TMPI7c/operation-ids-0`

**Spec requirement:** When enabled and no operation has an ID, each operation gets `<base>:<index>`.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  AWAIT TemporalAblyHttpClient().channels.get("chat").object.publish([
    { objectId: "counter:1", counterInc: { number: 1 } },
    { path: "scores.alice", counterInc: { number: 2 } }
  ])
})
```

### Assertions
```pseudo
ids = run.calls[0].input.operations.map(op => split_id(op.id))
ASSERT ids.map(id => id.index) == [0, 1]
ASSERT ids[0].base MATCHES UUID_PATTERN
ASSERT ids[1].base == ids[0].base
```

---

## TMPI7a - Operations that cannot be deduplicated

**Test ID**: `temporal/unit/TMPI7a/not-deduplicated-rejected-0`

| Spec | Requirement |
|------|-------------|
| TMPI7a | An operation that cannot be deduplicated raises an invalid-argument failure naming it, before any activity |
| TMPI7b | `mapCreate`, `counterCreate`, or a `path` containing `*` |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient().channels.get("chat").object
  RETURN [
    capture_error(() => object.publish({ path: "votes", counterCreate: { count: 0 } })),
    capture_error(() => object.publish([
      { objectId: "counter:1", counterInc: { number: 1 } },
      { mapCreate: { semantics: "lww", entries: {} } }
    ])),
    capture_error(() => object.publish({ path: "scores.*", counterInc: { number: 1 } }))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.is_application_failure AND e.type == "AblyError"
                             AND e.details.code == 40003 AND e.details.statusCode == 400)
ASSERT run.result[1].details.message CONTAINS "operations[1]"
ASSERT run.calls.length == 0
```

---

## TMPI7a - Not checked when an operation has an ID or idempotency is off for the call

**Test ID**: `temporal/unit/TMPI7a/caller-id-or-disabled-1`

| Spec | Requirement |
|------|-------------|
| TMPI7a | The check applies only when enabled and no operation has an ID |
| TMPO3a | The call's `idempotentPublishing` overrides the client's |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient().channels.get("chat").object
  AWAIT object.publish({ path: "votes", counterCreate: { count: 0 }, id: "mine" })
  AWAIT object.publish({ path: "votes", counterCreate: { count: 0 } }, { idempotentPublishing: false })
  disabled_client = TemporalAblyHttpClient(idempotentPublishing: false)
  AWAIT disabled_client.channels.get("chat").object.publish(
    { objectId: "counter:1", counterInc: { number: 1 } }, { idempotentPublishing: true })
})
```

### Assertions
```pseudo
ASSERT run.calls.length == 3
ASSERT run.calls[0].input.operations == { "path": "votes", "counterCreate": { "count": 0 }, "id": "mine" }
ASSERT run.calls[1].input.operations == { "path": "votes", "counterCreate": { "count": 0 } }
ASSERT split_id(run.calls[2].input.operations.id).base MATCHES UUID_PATTERN
```

---

## TMPB8 - The caller's objects are not modified

**Test ID**: `temporal/unit/TMPB8/caller-objects-unmodified-0`

**Spec requirement:** Assigning IDs and keys, and encoding, produces copies: the objects passed in are not modified.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  message = { name: "a", data: bytes([1, 2]) }
  options = { p: "1" }
  annotation = { type: "reaction:distinct.v1" }
  operation = { objectId: "counter:1", counterInc: { number: 1 } }
  AWAIT channel.publish(message)
  AWAIT channel.updateMessage({ serial: "s1" }, null, options)
  AWAIT channel.annotations.publish("s1", annotation)
  AWAIT channel.object.publish(operation)
  RETURN { message, options, annotation, operation }
})
```

### Assertions
```pseudo
ASSERT run.result.message == { name: "a", data: bytes([1, 2]) }
ASSERT run.result.options == { p: "1" }
ASSERT run.result.annotation == { type: "reaction:distinct.v1" }
ASSERT run.result.operation == { objectId: "counter:1", counterInc: { number: 1 } }
```
