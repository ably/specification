# MessageStream Tests

Spec points: `RTL34`, `RTL34b`, `RTL34c`, `RTL34d`, `RTL34e`, `RTL34f`, `RTL35`, `RTL35a`, `RTL35b`, `RTL35c`, `RTL35d`, `RTL35e`, `RTL35e1`, `RTL35e2`, `TM2s6`, `RTMS3`–`RTMS18`

## Test Type
Unit test with mocked WebSocket

## Mock WebSocket Infrastructure

See `uts/realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification.

## Related Tests

A stream sends each write as `RealtimeChannel#updateMessage`, `#deleteMessage`, `#appendMessage` and `#patchMessage` do (RTL32), so these tests check only what the stream adds: the `version.sequence`, the `serial`, the `action`, and when each write is sent. `uts/realtime/unit/channels/channel_update_delete_message.md` and `uts/realtime/unit/channels/channel_patch_message.md` cover RTL32 itself. `uts/rest/unit/types/message_apply_patch.md` covers the rules of `Message.applyPatch` (TM9), which `MessageStream#patch` uses to keep its content (RTMS9c); the tests below check only that the stream applies them.

## Shared Setup

Every test uses `setup_stream_channel`, which connects a client to a mock server. The mock acknowledges each `MESSAGE_CREATE` (the publish that `newMessageStream` makes) with `create_serials`, or refuses it with `create_error` if that is given. It leaves every other `MESSAGE` `ProtocolMessage` for the test to acknowledge or refuse, so that the test controls the order and outcome of each write. The mock does not respond to `ATTACH`: the stream's writes do not need the channel to be attached (RTL32).

```pseudo
MESSAGE_SERIAL = "msg-serial-1"
RATE_LIMITED = ErrorInfo(code: 42910, statusCode: 429, message: "rate limit exceeded")
DENIED = ErrorInfo(code: 40160, statusCode: 401, message: "permission denied")
CIPHER = CipherParams(key: base64_decode("WUP6u0K7MXI5Zeo0VppPwg=="), algorithm: "aes", mode: "cbc")

# The NACK error with which Ably refuses a write whose sequence skips past the stored one (RTMS2d)
FUNCTION sequence_error(stored):
  RETURN ErrorInfo(
    code: 40901,
    statusCode: 409,
    message: "message sequence does not follow the current sequence " + stored,
    detail: { "sequence": stringify(stored) }
  )

# A publish need not send its action (absent means MESSAGE_CREATE), so a create is recognised either way
FUNCTION is_create(pm):
  action = pm.messages[0].toJson()["action"]
  RETURN action IS null OR action == 0

FUNCTION setup_stream_channel(create_serials = [MESSAGE_SERIAL], create_error = null):
  captured = []   # every MESSAGE ProtocolMessage the client sends, in order

  mock_ws = MockWebSocketClient(
    onConnectionAttempt: (conn) => {
      conn.respond_with_success(CONNECTED())
    },
    onMessageFromClient: (msg) => {
      IF msg.action == CLOSE:
        mock_ws.active_connection.send_to_client(CLOSED())
      IF msg.action == MESSAGE:
        captured.append(msg)
        IF is_create(msg):
          IF create_error IS NOT null:
            mock_ws.active_connection.send_to_client(NACK(
              msgSerial: msg.msgSerial, count: 1, error: create_error
            ))
          ELSE:
            mock_ws.active_connection.send_to_client(ACK(
              msgSerial: msg.msgSerial, count: 1, res: [{ "serials": create_serials }]
            ))
    }
  )

  client = Realtime(
    options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false, useBinaryProtocol: false),
    webSocketClient: mock_ws
  )
  client.connect()
  AWAIT_STATE client.connection.state == ConnectionState.connected
  channel = client.channels.get("test-RTMS-${random_id()}")

  # The MESSAGE ProtocolMessages sent for the stream's writes, repairs and abort message:
  # every one but the MESSAGE_CREATE, in the order sent
  FUNCTION writes():
    RETURN [pm FOR pm IN captured WHERE NOT is_create(pm)]

  # The wire form of the Message in the i-th of writes()
  FUNCTION wire(i):
    RETURN writes()[i].messages[0].toJson()

  # The version.sequence of the i-th of writes(), or null if it has none
  FUNCTION sequence_of(i):
    version = wire(i)["version"]
    IF version IS null OR "sequence" NOT IN version:
      RETURN null
    RETURN version["sequence"]

  FUNCTION ack(pm):
    mock_ws.active_connection.send_to_client(ACK(
      msgSerial: pm.msgSerial, count: 1, res: [{ "serials": ["version-" + pm.msgSerial] }]
    ))

  FUNCTION nack(pm, error):
    mock_ws.active_connection.send_to_client(NACK(msgSerial: pm.msgSerial, count: 1, error: error))

  FUNCTION await_writes(n):
    poll_until(writes().length >= n)

  RETURN { client, channel, mock_ws, captured, writes, wire, sequence_of, ack, nack, await_writes }
```

Wire action numbers (TM5): `MESSAGE_CREATE` 0, `MESSAGE_UPDATE` 1, `MESSAGE_DELETE` 2, `MESSAGE_APPEND` 5, `MESSAGE_PATCH` 6.

Every failure is checked by its `code` and `statusCode`. A stream's write methods (`append`, `update`, `patch`, `delete`) fail synchronously (RTMS6a), so the tests write them as `stream.append(...) FAILS WITH error`, with no `AWAIT`.

---

## RTL34c, RTL34e — newMessageStream publishes the message and returns a stream on its serial

**Test ID**: `realtime/unit/RTL34e/new-stream-on-serial-0`

| Spec | Requirement |
|------|-------------|
| RTL34c | Publish the message as `RealtimeChannel#publish` does |
| RTL34e | Return a `MessageStream` on the publish's serial, with the message's content and _storedSequence_ 0 |
| RTMS3a | `serial` is the serial of the message the stream writes to |
| RTMS3b | `message` holds the `serial`, the content, and `version.sequence` equal to _storedSequence_ |

Tests that `newMessageStream()` publishes the message with no `version.sequence`, and returns a stream whose `serial` and `message` match it.

### Test Steps and Assertions
```pseudo
{ client, channel, captured } = AWAIT setup_stream_channel()

stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

ASSERT captured.length == 1
ASSERT is_create(captured[0])
create = captured[0].messages[0].toJson()
ASSERT create["name"] == "ai"
ASSERT create["data"] == "The"
ASSERT create["version"] IS null OR "sequence" NOT IN create["version"]

ASSERT stream.serial == MESSAGE_SERIAL
ASSERT stream.message.serial == MESSAGE_SERIAL
ASSERT stream.message.name == "ai"
ASSERT stream.message.data == "The"
ASSERT stream.message.extras IS null
ASSERT stream.message.version.sequence == 0
CLOSE_CLIENT(client)
```

---

## RTL34c — newMessageStream fails with the error of the publish

**Test ID**: `realtime/unit/RTL34c/publish-failure-propagated-0`

**Spec requirement:** RTL34c — If the publish fails, `newMessageStream` must fail with the same `ErrorInfo`.

### Test Steps and Assertions
```pseudo
{ client, channel, writes } = AWAIT setup_stream_channel(create_error: DENIED)

AWAIT channel.newMessageStream(Message(name: "ai", data: "The")) FAILS WITH error
ASSERT error.code == 40160
ASSERT error.statusCode == 401
ASSERT writes().length == 0
CLOSE_CLIENT(client)
```

---

## RTL34d — newMessageStream fails when the publish returns no serial

**Test ID**: `realtime/unit/RTL34d/conflated-no-serial-0`

**Spec requirement:** RTL34d — If the first element of the `serials` of the `PublishResult` is null, because a conflation rule discarded the message, `newMessageStream` must fail with `code` 40000 and `statusCode` 400.

### Test Steps and Assertions
```pseudo
{ client, channel } = AWAIT setup_stream_channel(create_serials: [null])

AWAIT channel.newMessageStream(Message(name: "ai", data: "The")) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400
CLOSE_CLIENT(client)
```

---

## RTL34b, RTL35b — a stream is refused on an encrypted channel, without publishing

**Test ID**: `realtime/unit/RTL34b/encrypted-channel-refused-0`

| Spec | Requirement |
|------|-------------|
| RTL34b | On a channel with a `cipher`, `newMessageStream` must not publish, and must fail with `code` 40000 and `statusCode` 400 |
| RTL35b | On a channel with a `cipher`, `adoptMessageStream` must fail with `code` 40000 and `statusCode` 400 |

### Test Steps and Assertions
```pseudo
{ client, captured } = AWAIT setup_stream_channel()
channel = client.channels.get("test-RTL34b-${random_id()}", options: RealtimeChannelOptions(cipher: CIPHER))

AWAIT channel.newMessageStream(Message(name: "ai", data: "The")) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

channel.adoptMessageStream(Message(serial: MESSAGE_SERIAL, data: "The")) FAILS WITH adopt_error
ASSERT adopt_error.code == 40000
ASSERT adopt_error.statusCode == 400

process_pending_events()
ASSERT captured.length == 0
CLOSE_CLIENT(client)
```

---

## RTL34f — newMessageStream refuses an ephemeral message, without publishing

**Test ID**: `realtime/unit/RTL34f/ephemeral-refused-0`

**Spec requirement:** RTL34f — If the `extras` of the `Message` has an `ephemeral` member whose value is `true`, `newMessageStream` must not publish, and must fail with `code` 40000 and `statusCode` 400.

### Test Steps and Assertions
```pseudo
{ client, channel, captured } = AWAIT setup_stream_channel()

AWAIT channel.newMessageStream(Message(name: "ai", data: "The", extras: { "ephemeral": true })) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

process_pending_events()
ASSERT captured.length == 0
CLOSE_CLIENT(client)
```

---

## RTL35a, RTL35e — adoptMessageStream carries on from a message, without a request

**Test ID**: `realtime/unit/RTL35e/adopt-carries-on-0`

| Spec | Requirement |
|------|-------------|
| RTL35a | Returns a `MessageStream` synchronously, without sending a `ProtocolMessage` or making a REST request |
| RTL35e | The stream's `serial`, _content_ and _storedSequence_ are taken from the message's `serial`, `name`, `data`, `extras` and `version.sequence` |
| TM2s6 | `version.sequence` is the message's sequence number |

Tests that the stream's first write is numbered one more than the message's `version.sequence`, and that a repair carries the content it adopted.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => req.respond_with(500, {})
)
install_mock(mock_http)
{ client, channel, writes, wire, sequence_of, nack, await_writes } = AWAIT setup_stream_channel()
```

### Test Steps and Assertions
```pseudo
stream = channel.adoptMessageStream(Message(
  serial: MESSAGE_SERIAL,
  name: "ai",
  data: "The cat",
  extras: { "headers": { "step": "1" } },
  version: MessageVersion(serial: "version-9", sequence: 4)
))

ASSERT stream.serial == MESSAGE_SERIAL
ASSERT stream.message.version.sequence == 4
process_pending_events()
ASSERT writes().length == 0
ASSERT mock_http.captured_requests.length == 0

stream.append(Message(data: " sat"))
await_writes(1)
ASSERT sequence_of(0) == 5

# The NACK reports no stored sequence, so the repair is numbered one past the last write sent (RTMS13b3)
nack(writes()[0], RATE_LIMITED)
await_writes(2)
ASSERT wire(1)["action"] == 1
ASSERT sequence_of(1) == 6
ASSERT wire(1)["name"] == "ai"
ASSERT wire(1)["data"] == "The cat sat"
# No write changed the extras, so the repair leaves them out (RTMS13b4)
ASSERT "extras" NOT IN wire(1)
ASSERT stream.message.extras == { "headers": { "step": "1" } }
CLOSE_CLIENT(client)
```

---

## RTL35e — a message with no version.sequence is adopted at sequence 0

**Test ID**: `realtime/unit/RTL35e/adopt-default-sequence-1`

**Spec requirement:** RTL35e — _storedSequence_ is the message's `version.sequence`, or 0 if that is absent.

### Test Steps and Assertions
```pseudo
{ client, channel, sequence_of, await_writes } = AWAIT setup_stream_channel()

stream = channel.adoptMessageStream(Message(serial: MESSAGE_SERIAL, data: "The cat"))
ASSERT stream.message.version.sequence == 0

stream.append(Message(data: " sat"))
await_writes(1)
ASSERT sequence_of(0) == 1
CLOSE_CLIENT(client)
```

---

## RTL35c, RTL35d — adoptMessageStream refuses a message without a serial or with an invalid sequence

**Test ID**: `realtime/unit/RTL35c/adopt-invalid-message-0`

| Spec | Requirement |
|------|-------------|
| RTL35c | A message whose `serial` is absent or empty fails with `code` 40003 and `statusCode` 400 |
| RTL35d | A message whose `version.sequence` is not a non-negative integer fails with `code` 40003 and `statusCode` 400 |

A row whose input cannot be constructed in an SDK's language (such as a non-integer `sequence` where the type is an integer) is not applicable to that SDK.

### Test Cases

| ID | Message |
|----|---------|
| 1 | `Message(data: "The cat", version: MessageVersion(sequence: 4))` |
| 2 | `Message(serial: "", data: "The cat")` |
| 3 | `Message(serial: MESSAGE_SERIAL, version: MessageVersion(sequence: -1))` |
| 4 | `Message(serial: MESSAGE_SERIAL, version: MessageVersion(sequence: 1.5))` |

### Test Steps and Assertions
```pseudo
{ client, channel } = AWAIT setup_stream_channel()

FOR EACH test_case IN test_cases:
  channel.adoptMessageStream(test_case.message) FAILS WITH error
  ASSERT error.code == 40003
  ASSERT error.statusCode == 400
CLOSE_CLIENT(client)
```

---

## RTMS6a, RTMS11a, RTMS11b, RTMS16c — writes are sent at once, numbered from 1, and confirmed in order

**Test ID**: `realtime/unit/RTMS11a/appends-pipelined-numbered-0`

| Spec | Requirement |
|------|-------------|
| RTMS6a | Write methods return without waiting for the outcome of any write, and return no value |
| RTMS11a | Each write is numbered one more than the last sent |
| RTMS11b | Each write is sent with the stream's `serial` and the write's `action` |
| RTMS12c | A success confirms writes up to the write's index |
| RTMS17e | `close` resolves once every write is confirmed |

Tests that three appends are sent before any is acknowledged, numbered 1 to 3, and that `close` waits for all three.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
stream.append(Message(data: " down", extras: { "headers": { "status": "done" } }))
await_writes(3)

FOR i IN [0, 1, 2]:
  ASSERT wire(i)["action"] == 5
  ASSERT wire(i)["serial"] == MESSAGE_SERIAL
ASSERT [wire(0)["data"], wire(1)["data"], wire(2)["data"]] == [" cat", " sat", " down"]
ASSERT [sequence_of(0), sequence_of(1), sequence_of(2)] == [1, 2, 3]

closing = stream.close()
ack(writes()[0])
ack(writes()[1])
process_pending_events()
ASSERT closing IS NOT complete

ack(writes()[2])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS11b — the write's operation is sent in version, with the sequence added

**Test ID**: `realtime/unit/RTMS11b/operation-with-sequence-0`

**Spec requirement:** RTMS11b — The `version` of the `Message` sent must hold the attributes of the write's operation, and a `sequence` equal to the write's sequence.

### Test Steps and Assertions
```pseudo
{ client, channel, wire, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"), MessageOperation(description: "token", metadata: { "k": "v" }))
await_writes(1)

ASSERT wire(0)["version"] == { "description": "token", "metadata": { "k": "v" }, "sequence": 1 }
CLOSE_CLIENT(client)
```

---

## RTMS12e, RTMS13 — a failed append is repaired with one update holding the full content

**Test ID**: `realtime/unit/RTMS13b4/repair-full-content-0`

| Spec | Requirement |
|------|-------------|
| RTMS6e | A write made while a repair is needed is held, not sent |
| RTMS12e | A failure sets _repairNeeded_, and takes _storedSequence_ from a 40901 |
| RTMS12g | The repair starts once no write is pending |
| RTMS13b2 | The attempt carries the held writes, which are not sent |
| RTMS13b3 | The attempt is numbered one more than _storedSequence_ |
| RTMS13b4 | The attempt is a `MESSAGE_UPDATE` with the `name` and `data` of the _content_, its `extras` since a write set them, and the operation of the latest write in its `version` |
| RTMS13d | After the attempt succeeds, later writes are numbered on from it |

Tests the repair after the second of three appends fails: the third is refused with a 40901 reporting stored sequence 1, an append made while the third is in flight is held, and the repair carries every write. The held append has an operation, which the repair sends as _lastOperation_ (RTMS4k), rather than the operation of the write that failed.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat", extras: { "headers": { "step": "1" } }))
stream.append(Message(data: " sat"))
stream.append(Message(data: " down"), MessageOperation(description: "down"))
await_writes(3)

ack(writes()[0])
nack(writes()[1], RATE_LIMITED)
process_pending_events()

# The third append is still in flight, so the repair waits for it, and this append is held
stream.append(Message(data: " quietly"), MessageOperation(description: "quietly", metadata: { "step": "4" }))
process_pending_events()
ASSERT writes().length == 3

nack(writes()[2], sequence_error(1))
await_writes(4)

ASSERT wire(3)["action"] == 1
ASSERT wire(3)["serial"] == MESSAGE_SERIAL
ASSERT sequence_of(3) == 2
ASSERT wire(3)["name"] == "ai"
ASSERT wire(3)["data"] == "The cat sat down quietly"
ASSERT wire(3)["extras"] == { "headers": { "step": "1" } }
ASSERT wire(3)["version"] == { "description": "quietly", "metadata": { "step": "4" }, "sequence": 2 }

ack(writes()[3])
process_pending_events()
# The repair carried " quietly", so it is not sent
ASSERT writes().length == 4

stream.append(Message(data: "."))
await_writes(5)
ASSERT wire(4)["action"] == 5
ASSERT sequence_of(4) == 3

closing = stream.close()
ack(writes()[4])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTL35e2, RTMS4p, RTMS13b4 — a repair sends the extras only if a write changed them

**Test ID**: `realtime/unit/RTMS13b4/repair-extras-only-if-changed-1`

| Spec | Requirement |
|------|-------------|
| RTL35e2 | The _content_ of an adopted stream leaves out `extras.userClaim` and `extras.privileged`, and the supplied `Message` is unchanged |
| RTMS7d, RTMS8b | An append or update that has `extras` sets _extrasChanged_ |
| RTMS9g | A header operation sets _extrasChanged_. `userClaim` and `privileged` operations are ignored |
| RTMS13b4 | An attempt has the `extras` of the _content_ if _extrasChanged_ is `true`, and no `extras` otherwise |

Tests that a repair never sends back the `userClaim` and `privileged` of the adopted message, which Ably can refuse, and leaves the `extras` out if no write has changed them, so that Ably keeps the stored ones.

### Test Cases

| ID | Write | `extras` of the repair and, afterwards, of `stream.message` |
|----|-------|-------------------------------------------------------------|
| 1 | `append(Message(data: " sat"))` | repair: absent; `message`: `{ "headers": { "step": "1" } }` |
| 2 | `append(Message(data: " sat", extras: { "headers": { "step": "2" } }))` | both: `{ "headers": { "step": "2" } }` |
| 3 | `update(Message(extras: { "headers": { "step": "2" } }))` | both: `{ "headers": { "step": "2" } }` |
| 4 | `patch(Message(patches: MessagePatches(extras: { "headers": [MessagePatchHeaderOperation(op: "set", key: "status", value: "done")] })))` | both: `{ "headers": { "step": "1", "status": "done" } }` |
| 5 | `patch(Message(patches: MessagePatches(extras: { "userClaim": MessagePatchUserClaimOperation(op: "set", value: "other") })))` | repair: absent; `message`: `{ "headers": { "step": "1" } }` |
| 6 | `delete()` | repair: absent; `message`: `{ "headers": { "step": "1" } }` |

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  { client, channel, writes, wire, ack, nack, await_writes } = AWAIT setup_stream_channel()
  adopted = Message(
    serial: MESSAGE_SERIAL,
    name: "ai",
    data: "The cat",
    extras: { "headers": { "step": "1" }, "userClaim": "moderator", "privileged": { "skipRule": "*" } }
  )
  stream = channel.adoptMessageStream(adopted)
  ASSERT stream.message.extras == { "headers": { "step": "1" } }
  ASSERT adopted.extras == { "headers": { "step": "1" }, "userClaim": "moderator", "privileged": { "skipRule": "*" } }

  test_case.write(stream)
  closing = stream.close()
  await_writes(1)
  nack(writes()[0], RATE_LIMITED)
  await_writes(2)

  ASSERT wire(1)["action"] == (2 IF test_case.id == 6 ELSE 1)
  IF test_case.repair_extras IS absent:
    ASSERT "extras" NOT IN wire(1)
  ELSE:
    ASSERT wire(1)["extras"] == test_case.repair_extras

  ack(writes()[1])
  AWAIT closing
  ASSERT stream.message.extras == test_case.message_extras
  CLOSE_CLIENT(client)
```

---

## RTL35e2 — extras that hold only userClaim and privileged are absent from the content

**Test ID**: `realtime/unit/RTL35e2/adopt-extras-left-absent-0`

**Spec requirement:** RTL35e2 — If leaving out `userClaim` and `privileged` leaves the `extras` with no members, the `extras` of the _content_ are absent.

### Test Steps and Assertions
```pseudo
{ client, channel } = AWAIT setup_stream_channel()

stream = channel.adoptMessageStream(Message(
  serial: MESSAGE_SERIAL, data: "The", extras: { "userClaim": "moderator", "privileged": { "skipRule": "*" } }
))
ASSERT stream.message.extras IS null
CLOSE_CLIENT(client)
```

---

## RTMS13b4 — a repair by a stream from newMessageStream leaves out extras that no write has changed

**Test ID**: `realtime/unit/RTMS13b4/new-stream-extras-omitted-2`

**Spec requirement:** RTMS13b4 — An attempt has no `extras` if _extrasChanged_ is `false`.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The", extras: { "headers": { "step": "1" } }))

stream.append(Message(data: " cat"))
await_writes(1)
nack(writes()[0], RATE_LIMITED)
await_writes(2)

ASSERT wire(1)["data"] == "The cat"
ASSERT "extras" NOT IN wire(1)
ASSERT stream.message.extras == { "headers": { "step": "1" } }
CLOSE_CLIENT(client)
```

---

## RTMS13d — writes made while a repair is in flight are sent after it, numbered on from it

**Test ID**: `realtime/unit/RTMS13d/held-writes-sent-after-0`

| Spec | Requirement |
|------|-------------|
| RTMS6e | A write made while _repairing_ is held |
| RTMS13e | An attempt refused with a 40901 that reports a stored sequence is made again from it |
| RTMS13d | Once an attempt succeeds, the held writes are sent in order, numbered on from it |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
await_writes(1)
nack(writes()[0], RATE_LIMITED)
await_writes(2)
# No stored sequence was reported, so the repair is numbered one past the last write sent
ASSERT sequence_of(1) == 2

nack(writes()[1], sequence_error(0))
await_writes(3)
ASSERT sequence_of(2) == 1

# Made while the second attempt is in flight
stream.append(Message(data: " sat"))
stream.update(Message(name: "ai-final"))
process_pending_events()
ASSERT writes().length == 3

ack(writes()[2])
await_writes(5)
ASSERT [wire(3)["action"], wire(4)["action"]] == [5, 1]
ASSERT [sequence_of(3), sequence_of(4)] == [2, 3]
ASSERT wire(3)["data"] == " sat"
ASSERT wire(4)["name"] == "ai-final"

closing = stream.close()
ack(writes()[3])
ack(writes()[4])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS5b — a held write is sent as it was when it was made

**Test ID**: `realtime/unit/RTMS5b/held-write-snapshot-0`

**Spec requirement:** RTMS5b — The SDK must send the write with the attribute values that the `Message` and `MessageOperation` had when the method was called, even if the user changes them afterwards.

Tests that a caller that reuses one `Message` for two appends, while the writes are held, sends both values. A language in which a `Message` cannot be changed after it is constructed may skip this test.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
await_writes(1)
nack(writes()[0], RATE_LIMITED)
await_writes(2)
nack(writes()[1], sequence_error(0))
await_writes(3)

# The second attempt is in flight
token = Message(data: " sat")
stream.append(token)
token.data = " down"
stream.append(token)
ack(writes()[2])
await_writes(5)

ASSERT [wire(3)["data"], wire(4)["data"]] == [" sat", " down"]
CLOSE_CLIENT(client)
```

---

## RTMS12e, RTMS13b3 — the repair is numbered past the last write sent when no stored sequence was reported

**Test ID**: `realtime/unit/RTMS13b3/repair-past-last-sent-0`

| Spec | Requirement |
|------|-------------|
| RTMS12e | A failure that does not report a stored sequence sets _storedSequenceUnknown_ |
| RTMS13b3 | With _storedSequenceUnknown_, the attempt is numbered one more than _lastSentSequence_ |
| RTMS13e | A 40901 that reports a stored sequence makes another attempt from it |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
stream.append(Message(data: " down"))
await_writes(3)
ack(writes()[0])
ack(writes()[1])
nack(writes()[2], RATE_LIMITED)
await_writes(4)

ASSERT sequence_of(3) == 4
ASSERT wire(3)["data"] == "The cat sat down"

nack(writes()[3], sequence_error(2))
await_writes(5)
ASSERT sequence_of(4) == 3

ack(writes()[4])
process_pending_events()
stream.append(Message(data: "."))
await_writes(6)
ASSERT sequence_of(5) == 4
CLOSE_CLIENT(client)
```

---

## RTMS12e, RTMS13b3 — a write lost after an earlier write applied without an outcome is repaired

**Test ID**: `realtime/unit/RTMS13b3/repair-after-lost-outcome-1`

| Spec | Requirement |
|------|-------------|
| RTMS2g | The outcome of a write does not always show whether it applied |
| RTMS13b3 | With _storedSequenceUnknown_, the attempt is numbered one more than _lastSentSequence_ |

Tests the case in which Ably refuses the first append after a timeout, but then applies it, and refuses the second for another reason. A repair numbered from the last acknowledged sequence (0) would be numbered 1, which Ably would acknowledge without applying, as a duplicate of the first append (RTMS2c), and the second append would be lost.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
await_writes(2)
nack(writes()[0], ErrorInfo(code: 50003, statusCode: 503, message: "timeout exceeded"))
nack(writes()[1], RATE_LIMITED)
await_writes(3)

ASSERT sequence_of(2) == 3

nack(writes()[2], sequence_error(1))
await_writes(4)
ASSERT sequence_of(3) == 2
ASSERT wire(3)["data"] == "The cat sat"

closing = stream.close()
ack(writes()[3])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS12c — the repair is numbered from the latest ACK when a NACKed write applied

**Test ID**: `realtime/unit/RTMS12c/repair-from-latest-ack-0`

**Spec requirement:** RTMS12c — On a success, if the write has a sequence, the SDK must set _storedSequence_ to it and _storedSequenceUnknown_ to `false`.

Tests that when Ably refuses the second append after a timeout but then applies it, so that the third applies after it, the repair is numbered from the third append's sequence.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
stream.append(Message(data: " down"))
await_writes(3)
ack(writes()[0])
nack(writes()[1], ErrorInfo(code: 50003, statusCode: 503, message: "timeout exceeded"))
ack(writes()[2])
await_writes(4)

ASSERT sequence_of(3) == 4
ASSERT wire(3)["data"] == "The cat sat down"

ack(writes()[3])
process_pending_events()
stream.append(Message(data: "."))
await_writes(5)
ASSERT sequence_of(4) == 5
CLOSE_CLIENT(client)
```

---

## RTMS12e, RTMS13e — the stream follows a stored sequence that a 40901 reports, even an earlier one

**Test ID**: `realtime/unit/RTMS12e/follow-reported-sequence-0`

| Spec | Requirement |
|------|-------------|
| RTMS12e | A 40901 that reports a stored sequence sets _storedSequence_ to it |
| RTMS13e | So does a 40901 on a repair attempt |

Ably's stored sequence does not go backwards, so it does not report one behind the last acknowledged write. The stream still follows the latest stored sequence it is told.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
stream.append(Message(data: " down"))
await_writes(3)
ack(writes()[0])
ack(writes()[1])
nack(writes()[2], RATE_LIMITED)
await_writes(4)
ASSERT sequence_of(3) == 4

nack(writes()[3], sequence_error(1))
await_writes(5)
ASSERT sequence_of(4) == 2
ASSERT wire(4)["data"] == "The cat sat down"

closing = stream.close()
ack(writes()[4])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS12f — a 40901 reports a stored sequence only in detail.sequence as decimal digits

**Test ID**: `realtime/unit/RTMS12f/stored-sequence-parse-0`

**Spec requirement:** RTMS12f — An `ErrorInfo` reports a stored sequence number if and only if its `code` is 40901 and its `detail` has a `sequence` member that is a non-empty string of decimal digits.

Tests that a 40901 whose `detail` has no usable `sequence` is treated as reporting no stored sequence, so the repair is numbered one past the last write sent (3), and that `"0"` is a usable stored sequence. A stream adopted at sequence 2 is used for the `"0"` case, so that its repair (numbered 1) differs from one numbered past the last write sent (4).

### Test Cases

| ID | `detail` | Adopted at | Expected repair sequence |
|----|----------|------------|--------------------------|
| 1 | absent | — (new stream) | 3 |
| 2 | `{ "sequence": "not-a-number" }` | — (new stream) | 3 |
| 3 | `{ "sequence": "" }` | — (new stream) | 3 |
| 4 | `{ "sequence": "-1" }` | — (new stream) | 3 |
| 5 | `{ "sequence": "0" }` | 2 | 1 |

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  { client, channel, writes, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
  error = ErrorInfo(code: 40901, statusCode: 409, message: "sequence mismatch", detail: test_case.detail)

  IF test_case.adopted_at IS null:
    stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))
    stream.append(Message(data: " cat"))
    stream.append(Message(data: " sat"))
    await_writes(2)
    ack(writes()[0])
    nack(writes()[1], error)
    await_writes(3)
    ASSERT sequence_of(2) == test_case.expected_repair_sequence
  ELSE:
    stream = channel.adoptMessageStream(Message(
      serial: MESSAGE_SERIAL, data: "The", version: MessageVersion(sequence: test_case.adopted_at)
    ))
    stream.append(Message(data: " cat"))
    await_writes(1)
    nack(writes()[0], error)
    await_writes(2)
    ASSERT sequence_of(1) == test_case.expected_repair_sequence
  CLOSE_CLIENT(client)
```

---

## RTMS13e — the stream stops after three repair attempts

**Test ID**: `realtime/unit/RTMS13e/repair-attempt-limit-0`

**Spec requirement:** RTMS13e — If an attempt fails with an error that reports a stored sequence number, and fewer than 3 attempts have been made, the SDK must make another attempt. Otherwise, it must stop the stream with the `ErrorInfo`.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
nack(writes()[0], RATE_LIMITED)

# Ably would accept the second and third attempts, which follow on from the stored sequence it
# reports. The mock refuses them too, to test the limit.
FOR attempt IN [1, 2, 3]:
  await_writes(1 + attempt)
  nack(writes()[attempt], sequence_error(0))

AWAIT closing FAILS WITH error
ASSERT error.code == 40901
ASSERT error.statusCode == 409

process_pending_events()
ASSERT writes().length == 4
CLOSE_CLIENT(client)
```

---

## RTMS14, RTMS16a — a failed repair stops the stream

**Test ID**: `realtime/unit/RTMS14/stop-on-repair-failure-0`

| Spec | Requirement |
|------|-------------|
| RTMS13e | An attempt that fails without reporting a stored sequence stops the stream |
| RTMS14 | Stopping fails every pending `flush` and `close` with the error |
| RTMS6b1 | Once stopped, a write fails with _stopError_ |
| RTMS16a | Once stopped, `flush` fails with _stopError_ |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
nack(writes()[0], DENIED)
await_writes(2)
nack(writes()[1], DENIED)

AWAIT closing FAILS WITH error
ASSERT error.code == 40160
ASSERT error.statusCode == 401

stream.append(Message(data: " sat")) FAILS WITH write_error
ASSERT write_error.code == 40160

AWAIT stream.flush() FAILS WITH flush_error
ASSERT flush_error.code == 40160

process_pending_events()
ASSERT writes().length == 2
CLOSE_CLIENT(client)
```

---

## RTMS11d, RTMS14 — the stream stops when the connection closes with writes in flight

**Test ID**: `realtime/unit/RTMS11d/connection-closed-stops-0`

**Spec requirement:** RTMS11d — The outcome of a write is failure if sending fails for any reason, such as a connection state in which the SDK cannot publish.

Tests that closing the connection fails the write in flight, that the repair fails because the connection is closed, and that the stream stops with that error.

### Test Steps and Assertions
```pseudo
{ client, channel, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
client.close()

AWAIT closing FAILS WITH error
stream.append(Message(data: " sat")) FAILS WITH write_error
ASSERT write_error.code == error.code
ASSERT write_error.statusCode == error.statusCode
```

---

## RTMS6b4 — an ephemeral write is refused

**Test ID**: `realtime/unit/RTMS6b4/ephemeral-refused-0`

| Spec | Requirement |
|------|-------------|
| RTMS6b4 | A write whose `extras.ephemeral` is `true` fails with `code` 40000 and `statusCode` 400 |
| RTMS6c | A refused write does not change the state of the stream, and sends nothing |

Tests that each write method refuses an ephemeral `Message`, and that the refused writes leave the _content_ unchanged, use no sequence number, and, for `delete`, leave the stream open.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, sequence_of, await_writes } = AWAIT setup_stream_channel()
data = { "text": "The" }
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: data))
ephemeral = { "ephemeral": true }

writes_to_try = [
  () => stream.append(Message(name: "other", extras: ephemeral)),
  () => stream.update(Message(data: "other", extras: ephemeral)),
  () => stream.patch(Message(
    patches: MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/text", data: " cat")]),
    extras: ephemeral
  )),
  () => stream.delete(Message(extras: ephemeral))
]
FOR EACH write IN writes_to_try:
  write() FAILS WITH error
  ASSERT error.code == 40000
  ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 0
ASSERT stream.message.name == "ai"
ASSERT stream.message.data == data
ASSERT stream.message.extras IS null

stream.update(Message(name: "ai-2"))
await_writes(1)
ASSERT sequence_of(0) == 1
CLOSE_CLIENT(client)
```

---

## RTMS12a — outcomes are processed in the order the writes were sent

**Test ID**: `realtime/unit/RTMS12a/outcomes-in-send-order-0`

| Spec | Requirement |
|------|-------------|
| RTMS11d | A write whose `data` the SDK cannot encode fails |
| RTMS12a | Outcomes are processed in the order in which the writes were sent |

Tests that a write that fails before it is sent, because its `data` cannot be encoded, does not cause a repair until the outcome of the earlier write that is still in flight is known: a write made in between is sent, not held. The test needs `data` that the SDK accepts in a `Message` but cannot encode, such as a number in ably-js, which the harness function `unencodable_data()` returns; an SDK whose `Message` type cannot hold such `data` may skip this test.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.update(Message(data: unencodable_data()))   # numbered 2, but never sent
await_writes(1)
process_pending_events()
ASSERT writes().length == 1

# The failure of the update has not been processed, so this is sent rather than held
stream.update(Message(data: "The dog"))
flushing = stream.flush()
await_writes(2)
ASSERT sequence_of(1) == 3

ack(writes()[0])
process_pending_events()
# The failure has now been processed, but the last update is still in flight
ASSERT writes().length == 2
ASSERT flushing IS NOT complete

nack(writes()[1], sequence_error(1))
await_writes(3)
ASSERT wire(2)["action"] == 1
ASSERT sequence_of(2) == 2
ASSERT wire(2)["data"] == "The dog"

ack(writes()[2])
AWAIT flushing
ASSERT stream.message.data == "The dog"
ASSERT stream.message.version.sequence == 2
CLOSE_CLIENT(client)
```

---

## RTMS16c, RTMS16d — flush waits for the writes made before it, and the stream stays open

**Test ID**: `realtime/unit/RTMS16c/flush-waits-for-target-0`

| Spec | Requirement |
|------|-------------|
| RTMS16c | `flush` resolves once _confirmedCount_ is at least _writeCount_ when it was called |
| RTMS16d | Writes may be made after `flush` is called |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, sequence_of, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
flushing = stream.flush()
stream.append(Message(data: " sat"))
await_writes(2)

# Resolves once the write made before the call is confirmed, not waiting for the later one
ack(writes()[0])
AWAIT flushing

stream.append(Message(data: " down"))
await_writes(3)
ASSERT sequence_of(2) == 3

closing = stream.close()
ack(writes()[1])
ack(writes()[2])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS3b, RTMS8b — message holds every write, with the stored sequence, once flush resolves

**Test ID**: `realtime/unit/RTMS3b/message-after-flush-0`

| Spec | Requirement |
|------|-------------|
| RTMS3b | `message` holds the `serial`, the _content_, and `version.sequence` equal to _storedSequence_ |
| RTMS7c, RTMS7d | An append concatenates `data` and replaces non-null `name` and `extras` |
| RTMS8b | An update replaces non-null `name`, `data` and `extras`, and leaves the others |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat", extras: { "headers": { "step": "1" } }))
stream.append(Message(data: " sat"))
stream.update(Message(name: "ai-2"))
flushing = stream.flush()
await_writes(3)
FOR i IN [0, 1, 2]:
  ack(writes()[i])
AWAIT flushing

msg = stream.message
ASSERT msg.serial == MESSAGE_SERIAL
ASSERT msg.name == "ai-2"
ASSERT msg.data == "The cat sat"
ASSERT msg.extras == { "headers": { "step": "1" } }
ASSERT msg.version.sequence == 3
CLOSE_CLIENT(client)
```

---

## RTMS7c — an append whose data does not match the content's type is refused

**Test ID**: `realtime/unit/RTMS7c/append-type-mismatch-0`

**Spec requirement:** RTMS7c — An append whose `data` and the _content_'s `data` are not both strings or both binary must fail with `code` 40003 and `statusCode` 400.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, sequence_of, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: base64_decode("AQI="))) FAILS WITH error
ASSERT error.code == 40003
ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 0
ASSERT stream.message.data == "The"

# The refused append used no sequence number (RTMS6c)
stream.append(Message(data: " cat"))
await_writes(1)
ASSERT sequence_of(0) == 1
CLOSE_CLIENT(client)
```

---

## RTMS6b3 — a write is refused once setOptions adds a cipher

**Test ID**: `realtime/unit/RTMS6b3/cipher-added-refused-0`

**Spec requirement:** RTMS6b3 — If the channel has a `cipher` channel option, such as one that `setOptions` added after the stream was created, a write must fail with `code` 40000 and `statusCode` 400.

### Test Steps and Assertions
```pseudo
{ client, channel, writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

AWAIT channel.setOptions(RealtimeChannelOptions(cipher: CIPHER))

stream.append(Message(data: " cat")) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 0
CLOSE_CLIENT(client)
```

---

## RTMS11e — a write held during a repair is not sent once setOptions adds a cipher, and the stream stops

**Test ID**: `realtime/unit/RTMS11e/cipher-added-held-write-stops-0`

| Spec | Requirement |
|------|-------------|
| RTMS11e | A write that the SDK is to send once the channel has a `cipher` is not sent, and the stream stops with `code` 40000 and `statusCode` 400 |
| RTMS13d | The held write is sent, so checked, once the repair succeeds |
| RTMS14 | A pending `flush` fails with the error, and so does a later write (RTMS6b1) |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
await_writes(1)
nack(writes()[0], RATE_LIMITED)
await_writes(2)

# Made while the repair is in flight, so held; the cipher is added after it was made
stream.append(Message(data: " sat"))
flushing = stream.flush()
AWAIT channel.setOptions(RealtimeChannelOptions(cipher: CIPHER))

ack(writes()[1])
AWAIT flushing FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400
ASSERT writes().length == 2

stream.append(Message(data: " down")) FAILS WITH write_error
ASSERT write_error.code == 40000
ASSERT write_error.statusCode == 400
CLOSE_CLIENT(client)
```

---

## RTMS13h — a repair is not sent once setOptions adds a cipher, and the stream stops

**Test ID**: `realtime/unit/RTMS13h/cipher-added-repair-stops-0`

| Spec | Requirement |
|------|-------------|
| RTMS13h | A repair attempt that the SDK is to send once the channel has a `cipher` is not sent, and the stream stops with `code` 40000 and `statusCode` 400 |
| RTMS14 | A pending `flush` fails with the error |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.append(Message(data: " sat"))
await_writes(2)
flushing = stream.flush()

# The repair waits for the outcome of the second append, and the cipher is added before it
nack(writes()[0], RATE_LIMITED)
process_pending_events()
AWAIT channel.setOptions(RealtimeChannelOptions(cipher: CIPHER))

ack(writes()[1])
AWAIT flushing FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400
ASSERT writes().length == 2
CLOSE_CLIENT(client)
```

---

## RTMS18d — abort does not send its message once setOptions adds a cipher

**Test ID**: `realtime/unit/RTMS18d/abort-message-cipher-not-sent-0`

| Spec | Requirement |
|------|-------------|
| RTMS18d | If the channel has a `cipher`, the `Message` passed to `abort` is not sent |
| RTMS18e | A pending `flush` still fails with `code` 40000 |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
await_writes(1)
flushing = stream.flush()
AWAIT channel.setOptions(RealtimeChannelOptions(cipher: CIPHER))

stream.abort(Message(extras: { "headers": { "status": "abort" } }))
AWAIT flushing FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 1
CLOSE_CLIENT(client)
```

---

## RTMS6b2 — every write is refused once the stream has closed, aborted or deleted its message

**Test ID**: `realtime/unit/RTMS6b2/refused-after-end-0`

**Spec requirement:** RTMS6b2 — If _aborted_, _closed_ or _deleted_ is `true`, a write must fail with `code` 40036 and `statusCode` 400.

The stream is adopted so that no publish is needed. For each way of ending the stream and each write method, the write fails, and nothing more is sent.

### Test Cases

| ID | End the stream with |
|----|---------------------|
| 1 | `stream.close()` |
| 2 | `stream.abort()` |
| 3 | `stream.delete()` |

### Test Steps and Assertions
```pseudo
{ client, channel, writes } = AWAIT setup_stream_channel()

FOR EACH test_case IN test_cases:
  stream = channel.adoptMessageStream(Message(serial: MESSAGE_SERIAL, data: { "text": "The" }))
  test_case.end(stream)   # the result of close() is not awaited
  process_pending_events()
  sent = writes().length

  writes_to_try = [
    () => stream.append(Message(data: " cat")),
    () => stream.update(Message(data: "The cat")),
    () => stream.patch(Message(patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "append", path: "/text", data: " cat")
    ]))),
    () => stream.delete()
  ]
  FOR EACH write IN writes_to_try:
    write() FAILS WITH error
    ASSERT error.code == 40036
    ASSERT error.statusCode == 400

  process_pending_events()
  ASSERT writes().length == sent
CLOSE_CLIENT(client)
```

---

## RTMS17b, RTMS17c — close appends its message last, and returns the same result when called again

**Test ID**: `realtime/unit/RTMS17c/close-appends-last-0`

| Spec | Requirement |
|------|-------------|
| RTMS17c | A `Message` passed to `close` is appended first |
| RTMS17b | A later call returns the same result as the first, ignores its arguments, and does nothing else |
| RTMS17d | After `close`, the stream refuses writes |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close(Message(extras: { "headers": { "status": "done" } }))
await_writes(2)
ASSERT wire(1)["action"] == 5
ASSERT wire(1)["extras"] == { "headers": { "status": "done" } }
ASSERT sequence_of(1) == 2

closing_again = stream.close(Message(data: " ignored"))
ASSERT closing_again IS SAME AS closing   # where the language returns a promise or future
process_pending_events()
ASSERT writes().length == 2

ack(writes()[0])
ack(writes()[1])
AWAIT closing
AWAIT closing_again

stream.append(Message(data: " sat")) FAILS WITH error
ASSERT error.code == 40036
CLOSE_CLIENT(client)
```

---

## RTMS17d, RTMS17e — close still ends the stream when it refuses its message

**Test ID**: `realtime/unit/RTMS17e/close-refused-message-0`

| Spec | Requirement |
|------|-------------|
| RTMS17c | If the append of the `Message` fails, `close` does not fail immediately |
| RTMS17d | The stream is closed even so |
| RTMS17e | Once the earlier writes are confirmed, `close` fails with the append's error |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close(Message(data: base64_decode("AQ==")))

stream.append(Message(data: " sat")) FAILS WITH write_error
ASSERT write_error.code == 40036

await_writes(1)
process_pending_events()
ASSERT closing IS NOT complete

ack(writes()[0])
AWAIT closing FAILS WITH error
ASSERT error.code == 40003
ASSERT error.statusCode == 400

# The refused message is never sent
process_pending_events()
ASSERT writes().length == 1
CLOSE_CLIENT(client)
```

---

## RTMS18c, RTMS18e — abort fails a pending close, ignores outcomes, and refuses writes

**Test ID**: `realtime/unit/RTMS18c/abort-ignores-outcomes-0`

| Spec | Requirement |
|------|-------------|
| RTMS18e | Pending `flush` and `close` calls fail with `code` 40000 and `statusCode` 400 |
| RTMS18c | Outcomes of writes already sent are ignored, and no repair is made |
| RTMS6b2 | Later writes fail with `code` 40036 |
| RTMS16b | Later `flush` calls fail with `code` 40000 |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
stream.abort()

AWAIT closing FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

nack(writes()[0], RATE_LIMITED)
process_pending_events()
ASSERT writes().length == 1

stream.append(Message(data: " sat")) FAILS WITH write_error
ASSERT write_error.code == 40036

AWAIT stream.flush() FAILS WITH flush_error
ASSERT flush_error.code == 40000
CLOSE_CLIENT(client)
```

---

## RTMS18b, RTMS18d — abort sends its message as an update without a sequence, without waiting for it

**Test ID**: `realtime/unit/RTMS18d/abort-message-no-sequence-0`

| Spec | Requirement |
|------|-------------|
| RTMS18d | The `Message` is sent as a `MESSAGE_UPDATE` with the stream's `serial`, the operation's attributes, and no `sequence`; its outcome is not awaited, and a failure is not repaired |
| RTMS18b | A second `abort` does nothing |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
stream.abort(Message(extras: { "headers": { "status": "abort" } }), MessageOperation(description: "aborted"))
await_writes(2)

ASSERT wire(1)["action"] == 1
ASSERT wire(1)["serial"] == MESSAGE_SERIAL
ASSERT wire(1)["extras"] == { "headers": { "status": "abort" } }
ASSERT wire(1)["version"] == { "description": "aborted" }

# close fails without either write being acknowledged
AWAIT closing FAILS WITH error
ASSERT error.code == 40000

nack(writes()[0], RATE_LIMITED)
nack(writes()[1], RATE_LIMITED)
process_pending_events()
ASSERT writes().length == 2

stream.abort(Message(extras: { "headers": { "status": "abort" } }))
process_pending_events()
ASSERT writes().length == 2
CLOSE_CLIENT(client)
```

---

## RTMS18d — abort sends its message after the stream has stopped on an error

**Test ID**: `realtime/unit/RTMS18d/abort-after-stop-1`

| Spec | Requirement |
|------|-------------|
| RTMS18d | The SDK must send the abort message even if _stopError_ is present |
| RTMS6b1 | A later write still fails with _stopError_, which is checked before _aborted_ |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
closing = stream.close()
await_writes(1)
nack(writes()[0], DENIED)
await_writes(2)
nack(writes()[1], DENIED)
AWAIT closing FAILS WITH error
ASSERT error.code == 40160

stream.abort(Message(extras: { "headers": { "status": "abort" } }))
await_writes(3)
ASSERT wire(2)["action"] == 1
ASSERT sequence_of(2) IS null
ASSERT wire(2)["extras"] == { "headers": { "status": "abort" } }

stream.append(Message(data: " sat")) FAILS WITH write_error
ASSERT write_error.code == 40160
CLOSE_CLIENT(client)
```

---

## RTMS18d — abort sends its message as a delete once the stream has deleted its message

**Test ID**: `realtime/unit/RTMS18d/abort-after-delete-2`

**Spec requirement:** RTMS18d — If _deleted_ is `true`, the SDK must send the `Message` as `RealtimeChannel#deleteMessage` does, with no `sequence`.

Tests that the message is not sent as an update, which would make the deleted message no longer deleted.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.delete()
await_writes(1)
stream.abort(Message(extras: { "headers": { "status": "abort" } }))
await_writes(2)

ASSERT wire(1)["action"] == 2
ASSERT wire(1)["serial"] == MESSAGE_SERIAL
ASSERT wire(1)["extras"] == { "headers": { "status": "abort" } }
ASSERT sequence_of(1) IS null
CLOSE_CLIENT(client)
```

---

## RTMS10b, RTMS13b4 — delete ends the stream, and a repair is sent as a delete with the full content

**Test ID**: `realtime/unit/RTMS10b/delete-ends-stream-0`

| Spec | Requirement |
|------|-------------|
| RTMS10b | A delete sets _deleted_, and keeps the _content_ |
| RTMS6b2 | Once _deleted_, a write fails with `code` 40036 |
| RTMS13b4 | Once _deleted_, a repair attempt is a `MESSAGE_DELETE` with the _content_ |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: "The"))

stream.append(Message(data: " cat"))
stream.delete()
stream.append(Message(data: " sat")) FAILS WITH error
ASSERT error.code == 40036

await_writes(2)
ASSERT wire(1)["action"] == 2
ASSERT sequence_of(1) == 2

nack(writes()[0], RATE_LIMITED)
nack(writes()[1], sequence_error(0))
await_writes(3)
ASSERT wire(2)["action"] == 2
ASSERT sequence_of(2) == 1
# The failed append is in the repair, since the deleted message keeps its content
ASSERT wire(2)["data"] == "The cat"

closing = stream.close()
ack(writes()[2])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS9c, RTMS11b — a patch is numbered with the other writes, and applied to the content

**Test ID**: `realtime/unit/RTMS9c/patch-sequenced-applied-0`

| Spec | Requirement |
|------|-------------|
| RTMS9c | A patch is applied to the _content_ as `Message.applyPatch` applies it |
| RTMS11b | A patch is sent as a `MESSAGE_PATCH`, with its operation and sequence in `version`, and its `patches` encoded per MPD3 |
| TM9c | Applying the patch does not change the `data` passed to `newMessageStream` |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, ack, await_writes } = AWAIT setup_stream_channel()
original = { "content": [{ "type": "text", "text": "The" }] }
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: original))

stream.append(Message(extras: { "headers": { "step": "1" } }))
stream.patch(
  Message(patches: MessagePatches(
    data: [
      MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " cat"),
      MessagePatchDataOperation(op: "set", path: "/content/-", data: { "type": "tool", "name": "weather" })
    ],
    extras: { "headers": [MessagePatchHeaderOperation(op: "set", key: "status", value: "streaming")] }
  )),
  MessageOperation(description: "token")
)
flushing = stream.flush()
await_writes(2)

ASSERT wire(1)["action"] == 6
ASSERT wire(1)["serial"] == MESSAGE_SERIAL
ASSERT wire(1)["version"] == { "description": "token", "sequence": 2 }
ops = wire(1)["patches"]["data"]
ASSERT ops[0] == { "op": "append", "path": "/content/0/text", "data": " cat" }
ASSERT ops[1]["op"] == "set"
ASSERT ops[1]["path"] == "/content/-"
ASSERT json_parse(ops[1]["data"]) == { "type": "tool", "name": "weather" }
ASSERT ops[1]["encoding"] == "json"
ASSERT wire(1)["patches"]["extras"] == { "headers": [{ "op": "set", "key": "status", "value": "streaming" }] }

ack(writes()[0])
ack(writes()[1])
AWAIT flushing

ASSERT stream.message.name == "ai"
ASSERT stream.message.data == {
  "content": [{ "type": "text", "text": "The cat" }, { "type": "tool", "name": "weather" }]
}
ASSERT stream.message.extras == { "headers": { "step": "1", "status": "streaming" } }
ASSERT stream.message.version.sequence == 2

ASSERT original == { "content": [{ "type": "text", "text": "The" }] }
CLOSE_CLIENT(client)
```

---

## RTMS9c, RTMS13b4 — a failed patch is repaired with one update holding the patched content

**Test ID**: `realtime/unit/RTMS9c/patch-repair-content-1`

| Spec | Requirement |
|------|-------------|
| RTMS9c | The _content_ holds the result of every patch |
| RTMS13b4 | A repair is a `MESSAGE_UPDATE` with the _content_, and no `patches` |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: { "content": [{ "type": "text", "text": "The" }] }))

stream.patch(Message(patches: MessagePatches(data: [
  MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " cat")
])))
stream.patch(Message(patches: MessagePatches(extras: {
  "headers": [MessagePatchHeaderOperation(op: "set", key: "status", value: "done")]
})))
await_writes(2)
nack(writes()[0], RATE_LIMITED)
nack(writes()[1], sequence_error(0))
await_writes(3)

ASSERT wire(2)["action"] == 1
ASSERT sequence_of(2) == 1
ASSERT wire(2)["name"] == "ai"
ASSERT wire(2)["encoding"] == "json"
ASSERT json_parse(wire(2)["data"]) == { "content": [{ "type": "text", "text": "The cat" }] }
ASSERT wire(2)["extras"] == { "headers": { "status": "done" } }
ASSERT "patches" NOT IN wire(2)

closing = stream.close()
ack(writes()[2])
AWAIT closing
CLOSE_CLIENT(client)
```

---

## RTMS9c — a patch that cannot be applied to the content is refused, and sends nothing

**Test ID**: `realtime/unit/RTMS9c/patch-cannot-apply-2`

**Spec requirement:** RTMS9c — If `Message.applyPatch` would fail per TM9e, `patch` must fail with `code` 40038 and `statusCode` 400.

Tests a patch whose path does not exist, one that appends to an object, one that removes a header that is not set, and one whose second operation fails, so that its first is not applied either. Each leaves the _content_ unchanged, and uses no sequence number.

### Test Cases

| ID | `patches` |
|----|-----------|
| 1 | `MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/content/1/text", data: " cat")])` |
| 2 | `MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/content/0", data: " cat")])` |
| 3 | `MessagePatches(extras: { "headers": [MessagePatchHeaderOperation(op: "remove", key: "status")] })` |
| 4 | `MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " cat"), MessagePatchDataOperation(op: "remove", path: "/missing")])` |

### Test Steps and Assertions
```pseudo
{ client, channel, writes, sequence_of, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: { "content": [{ "type": "text", "text": "The" }] }))

FOR EACH test_case IN test_cases:
  stream.patch(Message(patches: test_case.patches)) FAILS WITH error
  ASSERT error.code == 40038
  ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 0
ASSERT stream.message.data == { "content": [{ "type": "text", "text": "The" }] }

stream.append(Message(name: "ai-2"))
await_writes(1)
ASSERT sequence_of(0) == 1
CLOSE_CLIENT(client)
```

---

## RTMS9c — an operation whose data is JSON text is applied as the value it represents

**Test ID**: `realtime/unit/RTMS9c/patch-json-text-3`

| Spec | Requirement |
|------|-------------|
| RTMS9c | Each operation is encoded per MPD3 and decoded per MPD4 before it is applied to the _content_ |
| MPD3a | JSON text supplied with the `encoding` `json` is sent unchanged |

### Test Steps and Assertions
```pseudo
{ client, channel, wire, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: { "a": 0 }))

stream.patch(Message(patches: MessagePatches(data: [
  MessagePatchDataOperation(op: "set", path: "/a", data: "{\"b\":1}", encoding: "json")
])))
await_writes(1)

ASSERT wire(0)["patches"]["data"] == [{ "op": "set", "path": "/a", "data": "{\"b\":1}", "encoding": "json" }]
ASSERT stream.message.data == { "a": { "b": 1 } }
CLOSE_CLIENT(client)
```

---

## RTMS9b — a patch that cannot be sent is refused

**Test ID**: `realtime/unit/RTMS9b/patch-cannot-send-0`

**Spec requirement:** RTMS9b — If `patchMessage` would refuse to send the `patches` per MPD3b or MPD3f, `patch` must fail with the `code` and `statusCode` that the clause specifies.

### Test Cases

| ID | Spec | Operation | Expected `code` |
|----|------|-----------|-----------------|
| 1 | MPD3b | `MessagePatchDataOperation(op: "set", path: "/count", data: "1", encoding: "base64")` | 40000 |
| 2 | MPD3b | `MessagePatchDataOperation(op: "set", path: "/count", data: base64_decode("AQ=="))` | 40000 |
| 3 | MPD3f1 | `MessagePatchDataOperation(op: "set", path: "/count")` | 40000 |
| 4 | MPD3f2 | `MessagePatchDataOperation(op: "append", path: "/text", data: 1)` | 40000 |
| 5 | MPD3f3 | `MessagePatchDataOperation(op: "remove", path: "/count", data: "1")` | 40000 |
| 6 | MPD3f4 | `MessagePatchDataOperation(op: "move", path: "/count", data: "/total")` | 40000 |

Row 4 is not applicable to an SDK whose `MessagePatchDataOperation` cannot hold a number in the `data` of an `append`, and row 6 to one whose `op` cannot hold an unknown value.

### Test Steps and Assertions
```pseudo
{ client, channel, writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: { "content": [] }))

FOR EACH test_case IN test_cases:
  stream.patch(Message(patches: MessagePatches(data: [test_case.operation]))) FAILS WITH error
  ASSERT error.code == test_case.expected_code
  ASSERT error.statusCode == 400

process_pending_events()
ASSERT writes().length == 0
ASSERT stream.message.data == { "content": [] }
CLOSE_CLIENT(client)
```

---

## RTMS4a, RTMS13c — a repair keeps the encoding of the data

**Test ID**: `realtime/unit/RTMS4a/repair-keeps-encoding-0`

| Spec | Requirement |
|------|-------------|
| RTL35e | The _content_ takes the `encoding` of the adopted message |
| RTMS7e | An append without `data` leaves the `encoding` of the _content_ unchanged |
| RTMS8b | An update that sets the `data` also sets the `encoding`, to absent if the `Message` has none |
| RTMS13c | An attempt has the `data` and `encoding` of the _content_ |

An SDK whose `Message` cannot be constructed with an `encoding` may skip this test.

### Test Cases

| ID | Write | Repair `data` | Repair `encoding` |
|----|-------|---------------|-------------------|
| 1 | `append(Message(name: "ai-2"))` | `"{\"a\":1}"` | `"json"` |
| 2 | `update(Message(data: "plain"))` | `"plain"` | absent |

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  { client, channel, writes, wire, nack, await_writes } = AWAIT setup_stream_channel()
  stream = channel.adoptMessageStream(Message(serial: MESSAGE_SERIAL, data: "{\"a\":1}", encoding: "json"))

  test_case.write(stream)
  await_writes(1)
  nack(writes()[0], RATE_LIMITED)
  await_writes(2)

  ASSERT wire(1)["action"] == 1
  ASSERT wire(1)["data"] == test_case.repair_data
  IF test_case.repair_encoding IS absent:
    ASSERT "encoding" NOT IN wire(1)
  ELSE:
    ASSERT wire(1)["encoding"] == test_case.repair_encoding
  CLOSE_CLIENT(client)
```

---

## RTMS13c — a repair sends a number, boolean or null that a patch set as JSON text

**Test ID**: `realtime/unit/RTMS13c/repair-json-scalar-data-0`

**Spec requirement:** RTMS13c — If the `data` of the _content_ is a number, a boolean or a JSON `null`, which a patch can set, the `data` of a repair attempt must be the JSON text that represents it, with the `encoding` `json`.

### Test Cases

| ID | Value set | JSON text |
|----|-----------|-----------|
| 1 | `42` | `"42"` |
| 2 | `true` | `"true"` |
| 3 | `null` | `"null"` |

Row 3 is not applicable to an SDK in which a `set` operation with `null` `data` cannot be told apart from one with no `data`.

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  { client, channel, writes, wire, ack, nack, await_writes } = AWAIT setup_stream_channel()
  stream = channel.adoptMessageStream(Message(
    serial: MESSAGE_SERIAL, data: { "content": [{ "type": "text", "text": "The" }] }
  ))

  stream.patch(Message(patches: MessagePatches(data: [
    MessagePatchDataOperation(op: "set", data: test_case.value)
  ])))
  closing = stream.close()
  await_writes(1)
  ASSERT wire(0)["patches"]["data"] == [{ "op": "set", "data": test_case.json_text, "encoding": "json" }]

  nack(writes()[0], RATE_LIMITED)
  await_writes(2)
  ASSERT wire(1)["action"] == 1
  ASSERT wire(1)["data"] == test_case.json_text
  ASSERT wire(1)["encoding"] == "json"

  ack(writes()[1])
  AWAIT closing
  ASSERT stream.message.data == test_case.value
  CLOSE_CLIENT(client)
```

---

## RTL35e1, RTMS7c, RTMS8b — null data does not reach the content, so a repair does not send it as JSON null

**Test ID**: `realtime/unit/RTMS13c/null-data-left-absent-0`

| Spec | Requirement |
|------|-------------|
| RTL35e1 | A `data` of null is absent from the _content_ |
| RTMS7c | An append whose `data` is null leaves the `data` of the _content_ unchanged |
| RTMS8b | An update whose `data` is null leaves the `data` of the _content_ unchanged |
| RTMS13c | Only data that a patch sets is sent as JSON text |

### Test Cases

| ID | Adopted `data` | Write | Repair `data` |
|----|----------------|-------|---------------|
| 1 | `null` | `update(Message(name: "ai", data: null))` | absent |
| 2 | `"The"` | `append(Message(data: null))` | `"The"` |
| 3 | `"The"` | `update(Message(name: "ai", data: null))` | `"The"` |

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  { client, channel, writes, wire, ack, nack, await_writes } = AWAIT setup_stream_channel()
  stream = channel.adoptMessageStream(Message(serial: MESSAGE_SERIAL, data: test_case.adopted_data))

  test_case.write(stream)
  closing = stream.close()
  await_writes(1)

  nack(writes()[0], RATE_LIMITED)
  await_writes(2)
  ASSERT wire(1)["action"] == 1
  IF test_case.repair_data IS absent:
    ASSERT "data" NOT IN wire(1)
    ASSERT "encoding" NOT IN wire(1)
  ELSE:
    ASSERT wire(1)["data"] == test_case.repair_data
    ASSERT "encoding" NOT IN wire(1)

  ack(writes()[1])
  AWAIT closing
  ASSERT stream.message.data == (test_case.repair_data IF test_case.repair_data IS NOT absent ELSE null)
  CLOSE_CLIENT(client)
```

---

## RTMS9f — a patch with no operations is sent, and repaired if Ably refuses it

**Test ID**: `realtime/unit/RTMS9f/empty-patch-sent-0`

**Spec requirement:** RTMS9f — The SDK must not fail a `Message` because its `patches` are absent or have no operations. Such a write leaves the _content_ unchanged, and Ably decides whether to accept it.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, sequence_of, ack, nack, await_writes } = AWAIT setup_stream_channel()
data = { "content": [{ "type": "text", "text": "The" }] }
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: data))
empty = ErrorInfo(code: 40000, statusCode: 400, message: "a message.patch requires at least one patch operation")

stream.patch(Message())
stream.patch(Message(patches: MessagePatches()))
await_writes(2)
ASSERT [wire(0)["action"], wire(1)["action"]] == [6, 6]
ASSERT [sequence_of(0), sequence_of(1)] == [1, 2]

nack(writes()[0], empty)
nack(writes()[1], empty)
await_writes(3)
ASSERT wire(2)["action"] == 1
ASSERT sequence_of(2) == 3
ASSERT json_parse(wire(2)["data"]) == data

nack(writes()[2], sequence_error(0))
await_writes(4)
ASSERT sequence_of(3) == 1
closing = stream.close()
ack(writes()[3])
AWAIT closing
ASSERT stream.message.data == data
ASSERT stream.message.version.sequence == 1
CLOSE_CLIENT(client)
```

---

## RTMS9d — a patch sends its name, data and extras, but does not apply them to the content

**Test ID**: `realtime/unit/RTMS9d/patch-fields-not-applied-0`

**Spec requirement:** RTMS9d — The SDK must send the `name`, `data` and `extras` of the `Message` with the write, but must not apply them to the _content_.

### Test Steps and Assertions
```pseudo
{ client, channel, writes, wire, ack, await_writes } = AWAIT setup_stream_channel()
stream = AWAIT channel.newMessageStream(Message(name: "ai", data: { "content": [{ "type": "text", "text": "The" }] }))

stream.patch(Message(
  name: "other",
  data: "other",
  extras: { "headers": { "other": "x" } },
  patches: MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " cat")])
))
flushing = stream.flush()
await_writes(1)
ASSERT wire(0)["name"] == "other"
ASSERT wire(0)["data"] == "other"
ASSERT wire(0)["extras"] == { "headers": { "other": "x" } }

ack(writes()[0])
AWAIT flushing
ASSERT stream.message.name == "ai"
ASSERT stream.message.data == { "content": [{ "type": "text", "text": "The cat" }] }
ASSERT stream.message.extras IS null
CLOSE_CLIENT(client)
```
