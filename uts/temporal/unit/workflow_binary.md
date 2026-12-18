# Workflow Binary Data Tests

Spec points: `TMPB1b`, `TMPB2a`, `TMPB2b`, `TMPB3`, `TMPB5a`, `TMPB5b`, `TMPB5c`, `TMPB6`, `TMPB7`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`. Clients are created with `idempotentPublishing: false`, so that inputs carry no generated IDs.

`bytes([...])` is a binary value in the language's idiomatic binary type (`Uint8Array` in JavaScript). Base64 values: `bytes([1, 2, 3])` is `"AQID"`, `bytes([7, 8])` is `"Bwg="`.

---

## TMPB2a - Binary message data is sent as base64

**Test ID**: `temporal/unit/TMPB2a/message-data-base64-0`

**Spec requirement:** Binary `data` is replaced by its base64 encoding, and `base64` is appended to the `encoding`.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat")
  AWAIT channel.publish("bin", bytes([1, 2, 3]))
  AWAIT channel.publish([
    { name: "with-encoding", data: bytes([1, 2, 3]), encoding: "utf-8" },
    { name: "empty-encoding", data: bytes([1, 2, 3]), encoding: "" },
    { name: "text", data: "plain" }
  ])
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.messages == [{ "name": "bin", "data": "AQID", "encoding": "base64" }]
ASSERT run.calls[1].input.messages == [
  { "name": "with-encoding", "data": "AQID", "encoding": "utf-8/base64" },
  { "name": "empty-encoding", "data": "AQID", "encoding": "base64" },
  { "name": "text", "data": "plain" }
]
```

---

## TMPB2b - Other messages and annotations

**Test ID**: `temporal/unit/TMPB2b/other-message-arguments-0`

**Spec requirement:** The encoding applies to `batchPublish()` messages, the message of an update, delete, append or patch, a message passed in place of a serial, and an annotation.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(idempotentPublishing: false)
  channel = client.channels.get("chat")
  AWAIT client.batchPublish({ channels: ["a"], messages: [{ data: bytes([1, 2, 3]) }] })
  AWAIT channel.appendMessage({ serial: "s1", data: bytes([1, 2, 3]) })
  AWAIT channel.getMessage({ name: "no-serial", data: bytes([1, 2, 3]) })
  AWAIT channel.annotations.publish("s1", { type: "t", data: bytes([1, 2, 3]) })
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.specs.messages == [{ "data": "AQID", "encoding": "base64" }]
ASSERT run.calls[1].input.message == { "serial": "s1", "data": "AQID", "encoding": "base64" }
ASSERT run.calls[2].input.serialOrMessage == { "name": "no-serial", "data": "AQID", "encoding": "base64" }
ASSERT run.calls[3].input.annotation == { "type": "t", "data": "AQID", "encoding": "base64" }
```

---

## TMPB3 - LiveObjects bytes are sent as base64

**Test ID**: `temporal/unit/TMPB3/object-bytes-base64-0`

**Spec requirement:** The `bytes` of a `mapSet` value, and of each `mapCreate` entry, are sent as base64 strings.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  AWAIT TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat").object.publish([
    { objectId: "map:1", mapSet: { key: "k", value: { bytes: bytes([7, 8]) } } },
    { objectId: "map:2", mapSet: { key: "k", value: { string: "s" } } }
  ])
  AWAIT TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat").object.publish(
    { mapCreate: { semantics: "lww", entries: { "a": { data: { bytes: bytes([7, 8]) } }, "b": { data: { number: 1 } } } } }
  )
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input.operations[0].mapSet.value == { "bytes": "Bwg=" }
ASSERT run.calls[0].input.operations[1].mapSet.value == { "string": "s" }
ASSERT run.calls[1].input.operations.mapCreate.entries == {
  "a": { "data": { "bytes": "Bwg=" } }, "b": { "data": { "number": 1 } }
}
```

---

## TMPB1b - Binary data anywhere else is rejected

**Test ID**: `temporal/unit/TMPB1b/binary-elsewhere-rejected-0`

**Spec requirement:** A binary value anywhere else in an activity input raises an invalid-argument failure whose message names the method and the location of the value.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  client = TemporalAblyHttpClient(idempotentPublishing: false)
  RETURN [
    capture_error(() => client.channels.get("chat").publish("e", { image: bytes([1]) })),
    capture_error(() => client.request("post", "/x", 3, null, { blob: bytes([1]) })),
    capture_error(() => client.push.admin.publish({ clientId: "c" }, { data: { blob: bytes([1]) } }))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.is_application_failure AND e.type == "AblyError"
                             AND e.details.code == 40003 AND e.details.statusCode == 400)
ASSERT run.result[0].details.message CONTAINS "publish()"
ASSERT run.result[0].details.message CONTAINS "messages[0].data.image"
ASSERT run.result[1].details.message CONTAINS "request()"
ASSERT run.result[1].details.message CONTAINS "body.blob"
ASSERT run.result[2].details.message CONTAINS "payload.data.blob"
ASSERT run.calls.length == 0
```

---

## TMPB5 - Message data in results is decoded

**Test ID**: `temporal/unit/TMPB5a/result-data-decoded-0`

| Spec | Requirement |
|------|-------------|
| TMPB5a | `data` whose last encoding is `base64` is decoded to bytes, and that encoding removed |
| TMPB5b | `encoding` is `null` when none remains |
| TMPB5c | Other messages are returned as they are |

### Setup
```pseudo
responders = {
  "ably.channel.history": (input) => { "links": {}, "items": [
    { "data": "AQID", "encoding": "base64" },
    { "data": "AQID", "encoding": "utf-8/base64" },
    { "data": "text", "encoding": null },
    { "data": "AQID", "encoding": "json" }
  ] },
  "ably.channel.getMessage": (input) => { "serial": "s1", "data": "Bwg=", "encoding": "base64" }
}
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  channel = TemporalAblyHttpClient().channels.get("chat")
  page = AWAIT channel.history()
  message = AWAIT channel.getMessage("s1")
  RETURN { items: page.items, message }
}, responders)
```

### Assertions
```pseudo
items = run.result.items
ASSERT items[0].data IS Bytes AND items[0].data == bytes([1, 2, 3])
ASSERT items[0].encoding == null
ASSERT items[1].data IS Bytes AND items[1].data == bytes([1, 2, 3])
ASSERT items[1].encoding == "utf-8"
ASSERT items[2] == { "data": "text", "encoding": null }
ASSERT items[3] == { "data": "AQID", "encoding": "json" }
ASSERT run.result.message.data == bytes([7, 8])
ASSERT run.result.message.encoding == null
```

---

## TMPB6 - Full-format object.get() decodes bytes, compact does not

**Test ID**: `temporal/unit/TMPB6/object-get-bytes-0`

**Spec requirement:** In a full-format result, `bytes` at any depth are decoded to binary. A compact-format result is returned as the activity returned it.

### Setup
```pseudo
responders = { "ably.channel.object.get": (input) =>
  input.params.compact == false
    ? { "objectId": "root", "map": { "semantics": "lww", "entries": {
        "blob": { "data": { "bytes": "Bwg=" } },
        "nested": { "data": { "objectId": "map:1", "map": { "semantics": "lww", "entries": {
          "inner": { "data": { "bytes": "AQID" } } } } } },
        "count": { "data": { "objectId": "counter:1", "counter": { "data": { "number": 1 } } } }
      } } }
    : { "blob": "Bwg=" }
}
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient().channels.get("chat").object
  RETURN { full: AWAIT object.get({ compact: false }), compact: AWAIT object.get({ compact: true }) }
}, responders)
```

### Assertions
```pseudo
entries = run.result.full.map.entries
ASSERT entries.blob.data.bytes IS Bytes AND entries.blob.data.bytes == bytes([7, 8])
ASSERT entries.nested.data.map.entries.inner.data.bytes == bytes([1, 2, 3])
ASSERT entries.count.data.counter == { "data": { "number": 1 } }
ASSERT run.result.compact == { "blob": "Bwg=" }
ASSERT run.calls[0].input == { "channel": "chat", "params": { "compact": false } }
```

---

## TMPB7 - request() results keep base64 strings

**Test ID**: `temporal/unit/TMPB7/request-base64-kept-0`

**Spec requirement:** Binary values in the result of `request()` are returned as base64 strings, not decoded.

### Setup
```pseudo
responders = { "ably.request": (input) => {
  "items": [{ "data": "AQID", "encoding": "base64" }], "links": {},
  "statusCode": 200, "success": true, "headers": {}
} }
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => (AWAIT TemporalAblyHttpClient().request("get", "/x", 3)).items, responders)
```

### Assertions
```pseudo
ASSERT run.result == [{ "data": "AQID", "encoding": "base64" }]
```
