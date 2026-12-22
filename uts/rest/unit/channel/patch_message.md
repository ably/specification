# REST Channel PatchMessage Tests

Spec points: `RSL15`, `RSL15a`, `RSL15b`, `RSL15b1`, `RSL15e`, `RSL15g`, `RSL15h`, `MPD3`, `MPD3a`, `MPD3b`, `MPD3c`, `MPD3d`, `MPD3e`, `MPD3f`

## Test Type
Unit test with mocked HTTP client

## Mock HTTP Infrastructure

These tests use the mock HTTP infrastructure defined in `uts/rest/unit/helpers/mock_http.md`.

## Related Tests

`patchMessage()` shares the behaviour of `updateMessage()`, `deleteMessage()` and `appendMessage()` that `uts/rest/unit/channel/update_delete_message.md` covers (RSL15b7, RSL15c, RSL15e, RSL15f, serial URL-encoding). The tests below cover what is specific to `patchMessage()`: its action, and the encoding of the `patches` field.

---

## RSL15b, RSL15b1 — patchMessage sends PATCH with action MESSAGE_PATCH

**Test ID**: `rest/unit/RSL15b1/patch-sends-patch-action-0`

| Spec | Requirement |
|------|-------------|
| RSL15b | The SDK must send a PATCH to `/channels/{channelName}/messages/{serial}` with whatever fields were in the user-supplied `Message` |
| RSL15b1 | `action` set to `MESSAGE_PATCH` for `patchMessage()` |
| RSL15e | On success, returns an `UpdateDeleteResult` |

Tests that `patchMessage()` sends a PATCH request with the `MESSAGE_PATCH` action and the `patches` field, and returns the version serial.

### Setup
```pseudo
channel_name = "test-RSL15-patch-${random_id()}"
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: false
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
result = AWAIT channel.patchMessage(
  Message(
    serial: "msg-serial-1",
    patches: MessagePatches(
      data: [
        MessagePatchDataOperation(op: "append", path: "/content/0/text", data: " more text")
      ],
      extras: {
        "headers": [
          MessagePatchHeaderOperation(op: "set", key: "status", value: "complete"),
          MessagePatchHeaderOperation(op: "remove", key: "draft")
        ]
      }
    )
  )
)
```

### Assertions
```pseudo
ASSERT captured_requests.length == 1

request = captured_requests[0]
ASSERT request.method == "PATCH"
ASSERT request.url.path == "/channels/" + encode_uri_component(channel_name) + "/messages/msg-serial-1"

body = parse_json(request.body)
ASSERT body["action"] == 6  # MESSAGE_PATCH numeric value
ASSERT body["serial"] == "msg-serial-1"
ASSERT body["patches"]["data"] == [
  { "op": "append", "path": "/content/0/text", "data": " more text" }
]
ASSERT body["patches"]["extras"]["headers"] == [
  { "op": "set", "key": "status", "value": "complete" },
  { "op": "remove", "key": "draft" }
]

ASSERT result IS UpdateDeleteResult
ASSERT result.versionSerial == "vs1"
```

---

## RSL15g, MPD3 — patch operation values encoded with the JSON protocol

**Test ID**: `rest/unit/RSL15g/patch-values-encoded-json-0`

| Spec | Requirement |
|------|-------------|
| RSL15g | The `data` of each operation in `patches` must be encoded per MPD3 |
| MPD3a | A string is sent unchanged |
| MPD3c | Any other value, including a number, boolean or `null`, is stringified as JSON with `encoding` `json` |
| MPD3d | An operation without `data` is sent without `data` or `encoding` |
| MPD3e | Binary is sent as Base64 with the `encoding` `base64` |

Tests that each operation's value is encoded for the JSON protocol, including JSON values that are not objects or arrays, and binary.

### Setup
```pseudo
channel_name = "test-RSL15g-json-${random_id()}"
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: false
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
AWAIT channel.patchMessage(
  Message(
    serial: "s1",
    patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "append", path: "/text", data: "lo"),
      MessagePatchDataOperation(op: "set", path: "/obj", data: { "b": 1 }),
      MessagePatchDataOperation(op: "set", path: "/list/-", data: [1, 2]),
      MessagePatchDataOperation(op: "set", path: "/count", data: 42),
      MessagePatchDataOperation(op: "set", path: "/done", data: true),
      MessagePatchDataOperation(op: "set", path: "/cleared", data: null),
      MessagePatchDataOperation(op: "remove", path: "/old"),
      MessagePatchDataOperation(op: "append", data: base64_decode("AQI="))
    ])
  )
)
```

### Assertions
```pseudo
ops = parse_json(captured_requests[0].body)["patches"]["data"]
ASSERT ops.length == 8

# MPD3a — string unchanged
ASSERT ops[0] == { "op": "append", "path": "/text", "data": "lo" }

# MPD3c — every other JSON value as JSON text
ASSERT ops[1]["data"] IS String
ASSERT parse_json(ops[1]["data"]) == { "b": 1 }
ASSERT ops[1]["encoding"] == "json"
ASSERT parse_json(ops[2]["data"]) == [1, 2]
ASSERT ops[2]["encoding"] == "json"
ASSERT ops[3]["data"] == "42"
ASSERT ops[3]["encoding"] == "json"
ASSERT ops[4]["data"] == "true"
ASSERT ops[4]["encoding"] == "json"
ASSERT ops[5]["data"] == "null"
ASSERT ops[5]["encoding"] == "json"

# MPD3d — no data, no encoding
ASSERT ops[6] == { "op": "remove", "path": "/old" }

# MPD3e — binary as Base64
ASSERT ops[7] == { "op": "append", "data": "AQI=", "encoding": "base64" }
```

---

## RSL15g, MPD3 — patch operation values encoded with the MessagePack protocol

**Test ID**: `rest/unit/RSL15g/patch-values-encoded-msgpack-1`

| Spec | Requirement |
|------|-------------|
| RSL15g | The `data` of each operation in `patches` must be encoded per MPD3 |
| MPD3a | A string is sent unchanged, as a string |
| MPD3c | Any other value is stringified as JSON, sent as a MessagePack string, with `encoding` `json` |
| MPD3e | Binary is sent as MessagePack binary |

Tests that each operation's value is encoded for the MessagePack protocol.

### Setup
```pseudo
channel_name = "test-RSL15g-msgpack-${random_id()}"
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: true  # MessagePack
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
AWAIT channel.patchMessage(
  Message(
    serial: "s1",
    patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "append", path: "/text", data: "lo"),
      MessagePatchDataOperation(op: "set", path: "/count", data: 42),
      MessagePatchDataOperation(op: "append", data: base64_decode("AQI="))
    ])
  )
)
```

### Assertions
```pseudo
body = msgpack_decode(captured_requests[0].body)
ASSERT body["action"] == 6
ops = body["patches"]["data"]

ASSERT ops[0]["data"] == "lo"
ASSERT "encoding" NOT IN ops[0] OR ops[0]["encoding"] IS null

# JSON value as a MessagePack string
ASSERT ops[1]["data"] IS String
ASSERT ops[1]["data"] == "42"
ASSERT ops[1]["encoding"] == "json"

# binary as MessagePack binary
ASSERT ops[2]["data"] IS Binary
ASSERT ops[2]["data"] == base64_decode("AQI=")
ASSERT "encoding" NOT IN ops[2] OR ops[2]["encoding"] IS null
```

---

## MPD3b — patchMessage fails on binary with a path, or an unsupported encoding

**Test ID**: `rest/unit/MPD3b/patch-values-rejected-0`

**Spec requirement:** MPD3b — If the `encoding` of an operation is neither absent nor `json`, or its `data` is binary and it has a `path` or an `encoding` of `json`, the SDK must not send the request, and `patchMessage` must fail with an `ErrorInfo` with `code` 40000 and `statusCode` 400.

Tests that each operation that cannot be sent fails `patchMessage()` without sending a request.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
channel = client.channels.get("test-MPD3b-${random_id()}")
```

### Test Steps and Assertions
```pseudo
FOR op IN [
  MessagePatchDataOperation(op: "append", path: "/bin", data: base64_decode("AQI=")),
  MessagePatchDataOperation(op: "set", data: base64_decode("AQI="), encoding: "json"),
  MessagePatchDataOperation(op: "set", path: "/a", data: "x", encoding: "utf-8")
]:
  AWAIT channel.patchMessage(Message(
    serial: "s1",
    patches: MessagePatches(data: [op])
  )) FAILS WITH error
  ASSERT error.code == 40000
  ASSERT error.statusCode == 400

ASSERT captured_requests.length == 0
```

---

## MPD3f — patchMessage fails on an operation without the form its op requires

**Test ID**: `rest/unit/MPD3f/patch-operations-rejected-0`

| Spec | Requirement |
|------|-------------|
| MPD3f1 | A `set` whose `data` is absent is refused |
| MPD3f2 | An `append` whose `data` is neither a string nor binary, or that has an `encoding`, is refused |
| MPD3f3 | A `remove` that has an `encoding`, or `data` other than `null`, is refused |
| MPD3f4 | An operation whose `op` is not `set`, `append` or `remove` is refused |
| MPD3d | A `remove` whose `data` is `null` is sent without `data` or `encoding` |

Tests that each operation that does not have the form its `op` requires fails `patchMessage()` with 40000 without sending a request, and that a `remove` with `null` `data` is still sent.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret", useBinaryProtocol: false))
channel = client.channels.get("test-MPD3f-${random_id()}")
```

### Test Cases

| ID | Spec | Operation |
|----|------|-----------|
| 1 | MPD3f1 | `MessagePatchDataOperation(op: "set", path: "/a")` |
| 2 | MPD3f2 | `MessagePatchDataOperation(op: "append", path: "/text")` |
| 3 | MPD3f2 | `MessagePatchDataOperation(op: "append", path: "/count", data: 1)` |
| 4 | MPD3f2 | `MessagePatchDataOperation(op: "append", path: "/text", data: "\"x\"", encoding: "json")` |
| 5 | MPD3f3 | `MessagePatchDataOperation(op: "remove", path: "/a", data: "x")` |
| 6 | MPD3f3 | `MessagePatchDataOperation(op: "remove", path: "/a", encoding: "json")` |
| 7 | MPD3f4 | `MessagePatchDataOperation(op: "move", path: "/a", data: "/b")` |

Row 3 is not applicable to an SDK whose `MessagePatchDataOperation` cannot hold a number in the `data` of an `append`, and row 7 to one whose `op` cannot hold an unknown value.

### Test Steps and Assertions
```pseudo
FOR EACH test_case IN test_cases:
  AWAIT channel.patchMessage(Message(
    serial: "s1",
    patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "set", path: "/ok", data: "fine"),
      test_case.operation
    ])
  )) FAILS WITH error
  ASSERT error.code == 40000
  ASSERT error.statusCode == 400

ASSERT captured_requests.length == 0

# MPD3d — a remove whose data is null is sent, without data or encoding
AWAIT channel.patchMessage(Message(
  serial: "s1",
  patches: MessagePatches(data: [MessagePatchDataOperation(op: "remove", path: "/a", data: null)])
))
ASSERT captured_requests.length == 1
ASSERT parse_json(captured_requests[0].body)["patches"]["data"] == [{ "op": "remove", "path": "/a" }]
```

---

## RSL15h — patchMessage fails on a channel with a cipher

**Test ID**: `rest/unit/RSL15h/patch-encrypted-channel-rejected-0`

**Spec requirement:** RSL15h — If the channel has a `cipher` channel option, `patchMessage()` must not send the request, and must fail with an `ErrorInfo` with `code` 40000 and `statusCode` 400. This does not apply to `updateMessage()`, `deleteMessage()` or `appendMessage()`.

Tests that `patchMessage()` fails without sending a request on a channel with a cipher, and that `updateMessage()` on the same channel is still sent.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
channel = client.channels.get("test-RSL15h-${random_id()}", options: RestChannelOptions(
  cipher: CipherParams(key: base64_decode("WUP6u0K7MXI5Zeo0VppPwg=="), algorithm: "aes", mode: "cbc")
))
```

### Test Steps and Assertions
```pseudo
AWAIT channel.patchMessage(Message(
  serial: "s1",
  patches: MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/text", data: "x")])
)) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400
ASSERT captured_requests.length == 0

# Other operations are still sent on an encrypted channel
AWAIT channel.updateMessage(Message(serial: "s1", data: "updated"))
ASSERT captured_requests.length == 1
```

---

## RSL15a — patchMessage requires a serial

**Test ID**: `rest/unit/RSL15a/patch-serial-required-0`

**Spec requirement:** RSL15a — The first argument is a `Message` object, which must contain a populated `serial` field.

Tests that `patchMessage()` fails, without sending a request, when the message has no serial. The error code matches the one `update_delete_message.md` asserts for the sibling operations.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, { "versionSerial": "vs1" })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
channel = client.channels.get("test-RSL15a-patch-${random_id()}")
```

### Test Steps and Assertions
```pseudo
AWAIT channel.patchMessage(Message(
  patches: MessagePatches(data: [MessagePatchDataOperation(op: "append", path: "/text", data: "x")])
)) FAILS WITH error
ASSERT error.code == 40003

ASSERT captured_requests.length == 0
```
