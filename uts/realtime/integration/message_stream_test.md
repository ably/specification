# Realtime MessageStream Integration Tests

Spec points: `RTL34`, `RTL35`, `TM2s6`, `RTMS2`, `RTMS3b`, `RTMS7`, `RTMS8`, `RTMS9`, `RTMS10`, `RTMS11`, `RTMS12f`, `RTMS13`, `RTMS17`

## Test Type
Integration test against Ably sandbox

## Protocol Variants
json, msgpack

Each test in this file runs once per protocol variant. The `PROTOCOL` variable
is set to `"json"` or `"msgpack"` for the current run. Client options should set
`useBinaryProtocol: PROTOCOL == "msgpack"`.

## Purpose

End-to-end verification of `MessageStream` against the Ably sandbox. The unit tests
(`realtime/unit/channels/message_stream.md`) cover the stream's client-side logic against a
mock that plays Ably's part. These tests check that Ably plays it as the stream assumes
(RTMS2):

- Ably accepts writes that carry `version.sequence`, applies them in order, and reports the
  stored sequence number in `version.sequence` (TM2s6), both to subscribers and from `getMessage`
- Ably refuses a write that skips past the stored sequence number with a 40901 whose
  `detail.sequence` the stream can parse (RTMS12f), so that a repair succeeds end to end (RTMS13)
- Ably acknowledges a write whose sequence number the message has already reached, without
  applying it (RTMS2c)
- The _content_ that the stream keeps, and so `stream.message` (RTMS3b), matches the message
  that Ably stores, for appends, updates, patches and a delete
- A stream adopted from another stream's `message` carries on from it (RTL35)
- A stream can repair a message whose `extras.userClaim` and `extras.privileged` its client may not
  send (RTL35e2, RTMS13b4)

## Sandbox Setup

Tests run against the Ably Sandbox at `https://sandbox.realtime.ably-nonprod.net`.

### App Provisioning

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str
  app_id = app_config.app_id

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

### Helpers

```pseudo
FUNCTION connect_client():
  client = Realtime(options: ClientOptions(
    key: api_key,
    endpoint: "nonprod:sandbox",
    useBinaryProtocol: PROTOCOL == "msgpack"
  ))
  client.connect()
  AWAIT_STATE client.connection.state == ConnectionState.connected
    WITH timeout: 10 seconds
  RETURN client

# Reads the message Ably stores once it has reached the given sequence number.
# Ably omits version.sequence while it is 0 (TM2s6).
FUNCTION stored_at_sequence(channel, serial, sequence):
  RETURN poll_until_success(
    condition: FUNCTION() =>
      msg = AWAIT channel.getMessage(serial)
      IF (msg.version.sequence ?? 0) == sequence:
        RETURN msg
      RETURN null
  )
```

### Notes
- All channel names use the `mutable:` namespace prefix. The test app setup configures
  the `mutable` namespace with `mutableMessages: true`, which allows the updates, appends,
  patches and deletes that a stream sends.
- A stream's write methods return without waiting for Ably (RTMS6a). Each test waits for
  `close()` or `flush()`, which resolve once Ably has applied the writes (RTMS16, RTMS17).

---

## RTL34, RTMS11, TM2s6 — a stream's writes are applied in order and numbered

**Test ID**: `realtime/integration/RTMS11b/stream-writes-applied-0`

| Spec | Requirement |
|------|-------------|
| RTL34 | `newMessageStream` publishes the message and returns a stream on its serial |
| RTMS11a, RTMS11b | Each write is sent with the next `version.sequence` |
| RTMS2b | Ably applies each write in turn, and stores its sequence number |
| TM2s6 | `version.sequence` is decoded on messages received by subscribers and from `getMessage` |
| RTMS3b | Once `close` resolves, `stream.message` matches the stored message |

Tests that appends, an update, and a final append made by `close` are delivered to a subscriber on another connection in order, each with its sequence number, and that the stored message holds every write.

### Setup
```pseudo
channel_name = "mutable:stream-writes-" + random_id()
client_a = connect_client()
client_b = connect_client()
channel_a = client_a.channels.get(channel_name)
channel_b = client_b.channels.get(channel_name)

AWAIT channel_b.attach()
received_messages = []
channel_b.subscribe((msg) => {
  received_messages.append(msg)
})
```

### Test Steps
```pseudo
stream = AWAIT channel_a.newMessageStream(Message(name: "ai", data: "The"))
stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
stream.update(Message(name: "ai-final"))
AWAIT stream.close(Message(data: " down", extras: { "headers": { "status": "done" } }))

poll_until(
  condition: FUNCTION() => received_messages.length >= 5,
  interval: 200ms,
  timeout: 10s
)
stored = stored_at_sequence(channel_a, stream.serial, 4)
```

### Assertions
```pseudo
ASSERT [m.action FOR m IN received_messages] == [
  MessageAction.MESSAGE_CREATE,
  MessageAction.MESSAGE_APPEND,
  MessageAction.MESSAGE_APPEND,
  MessageAction.MESSAGE_UPDATE,
  MessageAction.MESSAGE_APPEND
]
FOR m IN received_messages:
  ASSERT m.serial == stream.serial
ASSERT [m.version.sequence FOR m IN received_messages[1:]] == [1, 2, 3, 4]
ASSERT received_messages[1].data == " cat"
ASSERT received_messages[4].data == " down"

ASSERT stored.name == "ai-final"
ASSERT stored.data == "The cat sat down"
ASSERT stored.extras["headers"] == { "status": "done" }
ASSERT stored.version.sequence == 4

ASSERT stream.message.name == stored.name
ASSERT stream.message.data == stored.data
ASSERT stream.message.extras["headers"] == stored.extras["headers"]
ASSERT stream.message.version.sequence == 4
```

### Cleanup
```pseudo
AWAIT client_a.close()
AWAIT client_b.close()
```

---

## RTMS12f, RTMS13 — a write that skips past the stored sequence is repaired from the sequence Ably reports

**Test ID**: `realtime/integration/RTMS13e/repair-from-reported-sequence-0`

| Spec | Requirement |
|------|-------------|
| RTMS2d | Ably refuses a write that skips past the stored sequence number with a 40901 |
| RTMS12f | The 40901's `detail.sequence` reports the stored sequence number |
| RTMS13b3, RTMS13b4 | The repair is a `MESSAGE_UPDATE` holding the _content_, numbered one more than the stored sequence |
| RTMS13d | Once the repair succeeds, `flush` resolves |

Tests the whole repair path against Ably. The stream adopts a message that is at sequence 0 as if it were at sequence 5, so that its first append, numbered 6, skips past the stored sequence. Ably refuses it with a 40901 reporting sequence 0, and the stream repairs the message with an update numbered 1. If Ably did not report the stored sequence in a form the stream can parse, the stream would number its repair one past the last write sent (7), Ably would refuse that too, and `flush` would fail.

### Setup
```pseudo
channel_name = "mutable:stream-repair-" + random_id()
client = connect_client()
channel = client.channels.get(channel_name)

publish_result = AWAIT channel.publish(message: Message(name: "ai", data: "The"))
serial = publish_result.serials[0]
```

### Test Steps
```pseudo
stream = channel.adoptMessageStream(Message(
  serial: serial,
  name: "ai",
  data: "The",
  version: MessageVersion(sequence: 5)
))
stream.append(Message(data: " cat"))
AWAIT stream.flush()

stored = stored_at_sequence(channel, serial, 1)
```

### Assertions
```pseudo
ASSERT stream.message.version.sequence == 1
ASSERT stream.message.data == "The cat"

ASSERT stored.action == MessageAction.MESSAGE_UPDATE
ASSERT stored.name == "ai"
ASSERT stored.data == "The cat"
ASSERT stored.version.sequence == 1

# The stream carries on from the repair
stream.append(Message(data: " sat"))
AWAIT stream.close()
stored = stored_at_sequence(channel, serial, 2)
ASSERT stored.data == "The cat sat"
```

### Cleanup
```pseudo
AWAIT client.close()
```

---

## RTMS2c — a write whose sequence the message has already reached is acknowledged without being applied

**Test ID**: `realtime/integration/RTMS2c/duplicate-sequence-not-applied-0`

| Spec | Requirement |
|------|-------------|
| RTMS2c | Ably acknowledges a write whose `version.sequence` is not more than the stored sequence number, without applying it |
| RTL35e | An adopted stream numbers its first write one more than the `version.sequence` it was given |

The stream relies on this to send a write again, or to number a repair, without applying a change twice (RTMS13g). The test adopts a message from an out-of-date copy, so that the adopted stream's first append repeats a sequence number that the message has already reached.

### Setup
```pseudo
channel_name = "mutable:stream-duplicate-" + random_id()
client = connect_client()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
first = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))
stale = first.message   # at sequence 0
first.append(Message(data: " cat"))
first.append(Message(data: " sat"))
AWAIT first.close()

second = channel.adoptMessageStream(stale)
second.append(Message(data: " again"))
# Acknowledged, so flush resolves, although Ably did not apply the append
AWAIT second.flush()

stored = stored_at_sequence(channel, first.serial, 2)
```

### Assertions
```pseudo
ASSERT stored.data == "The cat sat"
ASSERT stored.version.sequence == 2
```

### Cleanup
```pseudo
AWAIT client.close()
```

---

## RTMS9c, RTMS11b — a stream's patches are applied by Ably as the stream applies them

**Test ID**: `realtime/integration/RTMS9c/stream-patch-matches-stored-0`

| Spec | Requirement |
|------|-------------|
| RTMS9c | The stream applies each patch to its _content_ as `Message.applyPatch` does |
| RTMS11b | Each patch is sent as a `MESSAGE_PATCH` with the next `version.sequence` |
| RTMS2b | Ably checks the sequence of a patch as it does for other writes |

Tests that the _content_ the stream keeps after a series of patches is the message that Ably stores.

### Setup
```pseudo
channel_name = "mutable:stream-patch-" + random_id()
client = connect_client()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
stream = AWAIT channel.newMessageStream(Message(
  name: "ai",
  data: { "content": [{ "type": "text", "text": "The" }] },
  extras: { "headers": { "model": "m1" } }
))
stream.patch(Message(patches: MessagePatches(data: [
  MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " cat")
])))
stream.patch(Message(patches: MessagePatches(data: [
  MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " sat")
])))
stream.patch(Message(patches: MessagePatches(data: [
  MessagePatchDataOperation(op: "set", path: "/content/-", data: { "type": "tool", "name": "weather" })
])))
stream.patch(Message(patches: MessagePatches(extras: {
  "headers": [MessagePatchHeaderOperation(op: "set", key: "status", value: "done")]
})))
AWAIT stream.close()

stored = stored_at_sequence(channel, stream.serial, 4)
```

### Assertions
```pseudo
ASSERT stream.message.data == {
  "content": [{ "type": "text", "text": "The cat sat" }, { "type": "tool", "name": "weather" }]
}
ASSERT stream.message.extras["headers"] == { "model": "m1", "status": "done" }

ASSERT stored.data == stream.message.data
ASSERT stored.extras["headers"] == stream.message.extras["headers"]
ASSERT stored.version.sequence == 4
```

### Cleanup
```pseudo
AWAIT client.close()
```

---

## RTL35, RTMS3b — a stream adopted from another stream's message carries on from it

**Test ID**: `realtime/integration/RTL35e/adopt-from-stream-message-0`

| Spec | Requirement |
|------|-------------|
| RTMS3b | Once `close` resolves, `stream.message` holds the content and stored sequence number |
| RTL35e | A stream adopted from that message numbers its first write one more than its `version.sequence` |

Tests that a second client can carry on writing to a message from where a stream on the first client stopped.

### Setup
```pseudo
channel_name = "mutable:stream-adopt-" + random_id()
client_a = connect_client()
client_b = connect_client()
channel_a = client_a.channels.get(channel_name)
channel_b = client_b.channels.get(channel_name)
```

### Test Steps
```pseudo
first = AWAIT channel_a.newMessageStream(Message(name: "ai", data: "The"))
first.append(Message(data: " cat"))
first.append(Message(data: " sat"))
AWAIT first.close()
checkpoint = first.message

second = channel_b.adoptMessageStream(checkpoint)
second.append(Message(data: " down"))
AWAIT second.close()

stored = stored_at_sequence(channel_b, first.serial, 3)
```

### Assertions
```pseudo
ASSERT checkpoint.version.sequence == 2
ASSERT second.serial == first.serial
ASSERT stored.data == "The cat sat down"
ASSERT stored.version.sequence == 3
ASSERT second.message.data == stored.data
ASSERT second.message.version.sequence == 3
```

### Cleanup
```pseudo
AWAIT client_a.close()
AWAIT client_b.close()
```

---

## RTL35e2, RTMS13b4, RTMS13b5 — a repair does not send back the userClaim and privileged extras it adopted

**Test ID**: `realtime/integration/RTL35e2/repair-adopted-server-extras-0`

| Spec | Requirement |
|------|-------------|
| RTL35e2 | The _content_ of the stream leaves out `extras.userClaim` and `extras.privileged` |
| RTMS13b4 | A repair has no `extras` unless a write has changed them |
| RTMS13b5 | Ably keeps the stored `extras`, with the `userClaim` of the client that sent the repair, and without `privileged` if that client may not set it |

Tests that a stream can repair a message whose `extras` its client may not send. Ably refuses a `Message` from a client that has `extras.userClaim`, with 40032, and one that has `extras.privileged` from a client without the `privileged-headers` capability, with 40160. Either would stop the stream. As in `repair-from-reported-sequence-0`, the stream adopts the message at the wrong sequence, so that Ably refuses its first write.

### Test Cases

| ID | Write | Expected `extras.headers` |
|----|-------|---------------------------|
| 1 | `append(Message(data: " cat"))` | `{ "model": "m1" }` |
| 2 | `append(Message(data: " cat", extras: { "headers": { "model": "m2" } }))` | `{ "model": "m2" }` |

### Setup
```pseudo
# A client whose token has a user claim for every channel
FUNCTION connect_client_with_claim(claim, operations):
  client = Realtime(options: ClientOptions(
    authCallback: (params) => generate_jwt(
      key_name: extract_key_name(api_key),
      key_secret: extract_key_secret(api_key),
      ttl: 3600000,
      capability: json_stringify({ "*": operations }),
      additional_claims: { "ably.channel.*": claim }   # added to the JWT's payload as they are
    ),
    endpoint: "nonprod:sandbox",
    useBinaryProtocol: PROTOCOL == "msgpack"
  ))
  client.connect()
  AWAIT_STATE client.connection.state == ConnectionState.connected
    WITH timeout: 10 seconds
  RETURN client

operations = ["publish", "subscribe", "history", "message-update-any"]
author = connect_client_with_claim("author", operations + ["privileged-headers"])
editor = connect_client_with_claim("editor", operations)
```

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  channel_name = "mutable:stream-server-extras-" + random_id()
  channel = editor.channels.get(channel_name)

  publish_result = AWAIT author.channels.get(channel_name).publish(message: Message(
    name: "ai",
    data: "The",
    extras: { "headers": { "model": "m1" }, "privileged": { "skipRule": "*" } }
  ))
  serial = publish_result.serials[0]
  original = stored_at_sequence(channel, serial, 0)
  ASSERT original.extras["userClaim"] == "author"
  ASSERT original.extras["privileged"] == { "skipRule": "*" }

  stream = channel.adoptMessageStream(Message(
    serial: serial,
    name: original.name,
    data: original.data,
    extras: original.extras,
    version: MessageVersion(sequence: 5)
  ))
  test_case.write(stream)
  AWAIT stream.close()

  stored = stored_at_sequence(channel, serial, 1)
  ASSERT stored.action == MessageAction.MESSAGE_UPDATE
  ASSERT stored.data == "The cat"
  ASSERT stored.extras == { "headers": test_case.expected_headers, "userClaim": "editor" }
  ASSERT stream.message.extras == { "headers": test_case.expected_headers }
```

### Cleanup
```pseudo
AWAIT author.close()
AWAIT editor.close()
```

---

## RTMS10b — a stream's delete is applied, and the deleted message keeps its content

**Test ID**: `realtime/integration/RTMS10b/stream-delete-0`

| Spec | Requirement |
|------|-------------|
| RTMS10b | A delete keeps the _content_ |
| RTMS11b | The delete is sent as a `MESSAGE_DELETE` with the next `version.sequence` |

### Setup
```pseudo
channel_name = "mutable:stream-delete-" + random_id()
client = connect_client()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))
stream.append(Message(data: " cat"))
stream.delete(Message(extras: { "headers": { "status": "deleted" } }))
AWAIT stream.close()

stored = stored_at_sequence(channel, stream.serial, 2)
```

### Assertions
```pseudo
ASSERT stored.action == MessageAction.MESSAGE_DELETE
ASSERT stored.data == "The cat"
ASSERT stored.extras["headers"] == { "status": "deleted" }
ASSERT stored.version.sequence == 2
ASSERT stream.message.data == stored.data
```

### Cleanup
```pseudo
AWAIT client.close()
```
