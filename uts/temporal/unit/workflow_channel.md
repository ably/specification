# Workflow Channel Tests

Spec points: `TMPN1a`, `TMPN1b`, `TMPN1c`, `TMPN2`, `TMPN3a`–`TMPN3e`, `TMPN4a`–`TMPN4d`, `TMPN5`, `TMPN6a`–`TMPN6d`, `TMPN7`, `TMPN8a`, `TMPN8b`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`. Unless a test says otherwise, clients are created with `idempotentPublishing: false`, so that inputs carry no generated IDs. Idempotency is tested in `workflow_idempotency.md`.

---

## TMPN1a - channels.get() caches channels

**Test ID**: `temporal/unit/TMPN1a/same-channel-object-0`

| Spec | Requirement |
|------|-------------|
| TMPN1a | `get()` returns the same object for the same name |
| TMPN1b | `get()` schedules no activity |
| TMPN2 | A channel has `name`, `presence`, `annotations` and `object` |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  a = client.channels.get("chat")
  b = client.channels.get("chat")
  c = client.channels.get("other")
  RETURN {
    same: a IS SAME OBJECT AS b, different: a IS NOT SAME OBJECT AS c, name: a.name,
    has_presence: a.presence != null, has_annotations: a.annotations != null, has_object: a.object != null
  }
})
```

### Assertions
```pseudo
ASSERT run.result == { same: true, different: true, name: "chat",
                       has_presence: true, has_annotations: true, has_object: true }
ASSERT run.calls.length == 0
```

---

## TMPN1c - channels.get() rejects channel options

**Test ID**: `temporal/unit/TMPN1c/channel-options-rejected-0`

**Spec requirement:** Channel options raise an invalid-argument failure rather than being ignored.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient()
  RETURN capture_error(() => client.channels.get("secret", { cipher: { key: "k" } }))
})
```

### Assertions
```pseudo
ASSERT run.result.type == "AblyError"
ASSERT run.result.details.code == 40003
ASSERT run.result.details.statusCode == 400
ASSERT run.calls.length == 0
```

Note: in a statically typed language whose `get()` signature takes no options, this test is not applicable.

---

## TMPN3 - publish() overloads

**Test ID**: `temporal/unit/TMPN3a/publish-overloads-0`

| Spec | Requirement |
|------|-------------|
| TMPN3a | `publish(name, data, options?)` sends `[{ name, data }]`; `name` may be null |
| TMPN3b | `publish(message, options?)` sends `[message]` |
| TMPN3c | `publish(messages, options?)` sends `messages` |
| TMPN3e | `options` is sent only when passed; resolves with the `PublishResult` |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat")
  r = AWAIT channel.publish("greeting", "hello", { quickAck: true })
  AWAIT channel.publish(null, { "a": 1 })
  AWAIT channel.publish({ name: "single", data: 1 }, { param: "x" })
  AWAIT channel.publish([{ name: "one" }, { name: "two" }])
  RETURN r
})
```

### Assertions
```pseudo
inputs = run.calls.map(c => c.input)
ASSERT run.calls.every(c => c.name == "ably.channel.publish")
ASSERT inputs[0] == { "channel": "chat", "messages": [{ "name": "greeting", "data": "hello" }], "options": { "quickAck": true } }
ASSERT inputs[1] == { "channel": "chat", "messages": [{ "name": null, "data": { "a": 1 } }] }
ASSERT inputs[2] == { "channel": "chat", "messages": [{ "name": "single", "data": 1 }], "options": { "param": "x" } }
ASSERT inputs[3] == { "channel": "chat", "messages": [{ "name": "one" }, { "name": "two" }] }
ASSERT run.result == { "serials": [null] }
```

---

## TMPN3d - publish() with an invalid first argument

**Test ID**: `temporal/unit/TMPN3d/invalid-first-argument-0`

**Spec requirement:** Any other first argument raises an invalid-argument failure.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  RETURN [ capture_error(() => channel.publish(42)), capture_error(() => channel.publish(true, "x")) ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.is_application_failure AND e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.result[0].details.message CONTAINS "publish()"
ASSERT run.calls.length == 0
```

Note: inputs that the language's type system cannot express make the test not applicable.

---

## TMPN4 - Serial or message arguments

**Test ID**: `temporal/unit/TMPN4b/serial-argument-0`

| Spec | Requirement |
|------|-------------|
| TMPN4a | A string is sent as it is |
| TMPN4b | A message with a non-empty `serial` is sent as the serial |
| TMPN4c | A message without a serial is sent as a message |
| TMPN5 | `getMessage` resolves with the message |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  got = AWAIT channel.getMessage("serial-1")
  AWAIT channel.getMessage({ serial: "serial-2", name: "big", data: "lots of data" })
  AWAIT channel.getMessage({ name: "no-serial" })
  AWAIT channel.getMessageVersions({ serial: "serial-3" }, { limit: 5 })
  AWAIT channel.annotations.get({ serial: "serial-4", data: "x" }, null)
  RETURN got
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input == { "channel": "chat", "serialOrMessage": "serial-1" }
ASSERT run.calls[1].input == { "channel": "chat", "serialOrMessage": "serial-2" }
ASSERT run.calls[2].input == { "channel": "chat", "serialOrMessage": { "name": "no-serial" } }
ASSERT run.calls[3].input == { "channel": "chat", "serialOrMessage": "serial-3", "params": { "limit": 5 } }
ASSERT run.calls[4].input == { "channel": "chat", "messageOrSerial": "serial-4", "params": null }
ASSERT run.result == { "serial": "serial-1", "name": "got" }
```

---

## TMPN4d - Invalid serial argument

**Test ID**: `temporal/unit/TMPN4d/invalid-serial-argument-0`

**Spec requirement:** A value that is neither a string nor a message raises an invalid-argument failure.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  RETURN [
    capture_error(() => channel.getMessage(null)),
    capture_error(() => channel.getMessageVersions(42)),
    capture_error(() => channel.annotations.publish(null, { type: "reaction:distinct.v1" }))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.result[0].details.message CONTAINS "getMessage()"
ASSERT run.calls.length == 0
```

---

## TMPN5 - history() and status()

**Test ID**: `temporal/unit/TMPN5/history-status-input-0`

**Spec requirement:** `history(params?)` and `status()` run their activities with the channel and params.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  page = AWAIT channel.history({ limit: 10, direction: "forwards" })
  status = AWAIT channel.status()
  RETURN { items: page.items, status: status }
})
```

### Assertions
```pseudo
ASSERT run.calls[0].name == "ably.channel.history"
ASSERT run.calls[0].input == { "channel": "chat", "params": { "limit": 10, "direction": "forwards" } }
ASSERT run.calls[1].name == "ably.channel.status"
ASSERT run.calls[1].input == { "channel": "chat" }
ASSERT run.result == { items: [], status: { "channelId": "chat" } }
```

---

## TMPN6 - Update, delete, append and patch inputs

**Test ID**: `temporal/unit/TMPN6b/message-operation-input-0`

| Spec | Requirement |
|------|-------------|
| TMPN6b | `message`, `operation` and `options` are sent |
| TMPN6d | Resolves with the `UpdateDeleteResult` |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat")
  message = { serial: "s1", data: "new" }
  operation = { description: "edit" }
  r = AWAIT channel.updateMessage(message, operation, { p: "1" })
  AWAIT channel.deleteMessage(message, operation)
  AWAIT channel.appendMessage(message, operation, { p: "2" })
  AWAIT channel.patchMessage({ serial: "s1", patches: { data: [{ op: "append", path: "/t", value: "x" }] } })
  RETURN r
})
```

### Assertions
```pseudo
ASSERT run.calls.map(c => c.name) == ["ably.channel.updateMessage", "ably.channel.deleteMessage",
                                       "ably.channel.appendMessage", "ably.channel.patchMessage"]
ASSERT run.calls[0].input == { "channel": "chat", "message": { "serial": "s1", "data": "new" },
                               "operation": { "description": "edit" }, "options": { "p": "1" } }
ASSERT run.calls[1].input.options == null
ASSERT run.calls[2].input.options == { "p": "2" }
ASSERT run.calls[3].input.message == { "serial": "s1", "patches": { "data": [{ "op": "append", "path": "/t", "value": "x" }] } }
ASSERT run.result == { "versionSerial": "v1" }
```

---

## TMPN6a - Invalid message

**Test ID**: `temporal/unit/TMPN6a/invalid-message-0`

**Spec requirement:** A `message` that is not an object, or is an array, raises an invalid-argument failure.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  RETURN [
    capture_error(() => channel.updateMessage(null)),
    capture_error(() => channel.deleteMessage("s1")),
    capture_error(() => channel.appendMessage([{ serial: "s1" }])),
    capture_error(() => channel.patchMessage(42))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.type == "AblyError" AND e.details.code == 40003 AND e.details.statusCode == 400)
ASSERT run.result[0].details.message CONTAINS "updateMessage()"
ASSERT run.calls.length == 0
```

---

## TMPN7 - Presence

**Test ID**: `temporal/unit/TMPN7/presence-input-0`

**Spec requirement:** `presence.get()` and `presence.history()` run their activities, and resolve with paginated results.

### Setup
```pseudo
responders = { "ably.channel.presence.get": (input) => { "items": [{ "clientId": "c1", "action": 1 }], "links": {} } }
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  presence = TemporalAblyHttpClient().channels.get("chat").presence
  members = AWAIT presence.get({ clientId: "c1" })
  AWAIT presence.history()
  RETURN members.items
}, responders)
```

### Assertions
```pseudo
ASSERT run.calls[0].name == "ably.channel.presence.get"
ASSERT run.calls[0].input == { "channel": "chat", "params": { "clientId": "c1" } }
ASSERT run.calls[1].name == "ably.channel.presence.history"
ASSERT run.calls[1].input == { "channel": "chat" }
ASSERT run.result == [{ "clientId": "c1", "action": 1 }]
```

---

## TMPN8 - Annotations

**Test ID**: `temporal/unit/TMPN8a/annotations-input-0`

| Spec | Requirement |
|------|-------------|
| TMPN8a | `publish` and `delete` send `messageOrSerial` and `annotation`, and resolve with no value |
| TMPN8b | `get` runs `ably.channel.annotations.get` |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  annotations = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat").annotations
  p = AWAIT annotations.publish("s1", { type: "reaction:distinct.v1", name: "👍" })
  AWAIT annotations.delete({ serial: "s1" }, { type: "reaction:distinct.v1", name: "👍" })
  AWAIT annotations.get("s1", { limit: 2 })
  RETURN p
})
```

### Assertions
```pseudo
ASSERT run.calls.map(c => c.name) == ["ably.channel.annotations.publish", "ably.channel.annotations.delete",
                                       "ably.channel.annotations.get"]
ASSERT run.calls[0].input == { "channel": "chat", "messageOrSerial": "s1",
                               "annotation": { "type": "reaction:distinct.v1", "name": "👍" } }
ASSERT run.calls[1].input.messageOrSerial == "s1"
ASSERT run.calls[2].input == { "channel": "chat", "messageOrSerial": "s1", "params": { "limit": 2 } }
ASSERT run.result == null
```

---

## TMPN8a - Invalid annotation

**Test ID**: `temporal/unit/TMPN8a/invalid-annotation-1`

**Spec requirement:** An `annotation` that is not an object, or is an array, raises an invalid-argument failure.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  annotations = TemporalAblyHttpClient().channels.get("chat").annotations
  RETURN [
    capture_error(() => annotations.publish("s1", null)),
    capture_error(() => annotations.delete("s1", ["x"]))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.calls.length == 0
```
