# REST Mutable Messages Integration Tests

Spec points: `RSL1n`, `RSL11`, `RSL14`, `RSL15`, `RSL15g`, `RSL15h`, `MPD3`, `RSAN1`, `RSAN2`, `RSAN3`

## Test Type
Integration test against Ably sandbox

## Protocol Variants
json, msgpack

Each test in this file runs once per protocol variant. The `PROTOCOL` variable
is set to `"json"` or `"msgpack"` for the current run. Client options should set
`useBinaryProtocol: PROTOCOL == "msgpack"`.

## Sandbox Setup

Tests run against the Ably Sandbox at `https://sandbox.realtime.ably-nonprod.net`.

### App Provisioning

Uses `ably-common/test-resources/test-app-setup.json` which provides:
- `keys[0]` — full access (default capability `{"*":["*"]}`)

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  full_access_key = app_config.keys[0].key_str
  app_id = app_config.app_id

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {full_access_key}
```

### Notes
- All clients use `useBinaryProtocol: PROTOCOL == "msgpack"` (see Protocol Variants)
- All clients use `endpoint: "nonprod:sandbox"`
- All channel names use the `mutable:` namespace prefix — the test app setup configures the `mutable` namespace with `mutableMessages: true`, which is required for getMessage, updateMessage, deleteMessage, appendMessage, patchMessage, and annotations
- The message store is eventually consistent: a just-written message (or version/annotation) may not be visible yet, and serial-scoped reads throw not-found until it is. Every store read below is therefore polled via `poll_until_success` (see the pseudocode conventions in `uts/README.md`), which treats any read error as "keep polling" rather than failure, raising the most recent one if the timeout expires.

### Annotation HTTP Body Format

The annotation publish and delete endpoints (`POST /channels/{channel}/messages/{serial}/annotations`)
expect the HTTP request body to be a **JSON array** containing a single annotation object:

```json
[{"type": "com.ably.reactions", "name": "like", "action": 0}]
```

Sending a bare object (not wrapped in an array) returns HTTP 400 "invalid request body".

The `action` field is **required** by the server and must be set by the SDK:
- `0` = `ANNOTATION_CREATE` (for publish)
- `1` = `ANNOTATION_DELETE` (for delete)

The SDK's `annotations.publish()` and `annotations.delete()` methods must set the
`action` field and wrap the annotation in an array before sending.

---

## RSL1n — publish returns serials from sandbox

**Test ID**: `rest/integration/RSL1n/publish-returns-serials-0`

**Spec requirement:** RSL1n — On success, returns a `PublishResult` containing message serials.

Tests that publish returns real serials from the Ably sandbox.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL1n-serials-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps and Assertions
```pseudo
# Single message
result1 = AWAIT channel.publish(name: "event1", data: "data1")
ASSERT result1 IS PublishResult
ASSERT result1.serials IS List
ASSERT result1.serials.length == 1
ASSERT result1.serials[0] IS String
ASSERT result1.serials[0].length > 0

# Multiple messages
result2 = AWAIT channel.publish(messages: [
  Message(name: "event2", data: "data2"),
  Message(name: "event3", data: "data3"),
  Message(name: "event4", data: "data4")
])
ASSERT result2.serials.length == 3
ASSERT ALL serial IN result2.serials: serial IS String AND serial.length > 0

# Serials should be unique
ASSERT result2.serials[0] != result2.serials[1]
ASSERT result2.serials[1] != result2.serials[2]
```

---

## RSL11 — getMessage retrieves published message

**Test ID**: `rest/integration/RSL11/get-message-by-serial-0`

**Spec requirement:** RSL11 — `getMessage()` retrieves a message by serial.

Tests that a published message can be retrieved by its serial.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL11-getMessage-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish a message and get its serial
publish_result = AWAIT channel.publish(name: "test-event", data: "hello world")
serial = publish_result.serials[0]

# Retrieve the message by serial (polled: getMessage throws not-found until the
# just-published message is visible in the eventually-consistent store)
msg = poll_until_success(condition: FUNCTION() => AWAIT channel.getMessage(serial))
```

### Assertions
```pseudo
ASSERT msg IS Message
ASSERT msg.name == "test-event"
ASSERT msg.data == "hello world"
ASSERT msg.serial == serial
ASSERT msg.action == MessageAction.MESSAGE_CREATE
ASSERT msg.timestamp IS NOT null
```

---

## RSL15 — updateMessage updates a published message

**Test ID**: `rest/integration/RSL15/update-message-0`

**Spec requirement:** RSL15 — `updateMessage()` sends a PATCH that updates a message.

Tests that a published message can be updated and the update is visible via `getMessage()`.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15-update-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish original message
publish_result = AWAIT channel.publish(name: "original", data: "original-data")
serial = publish_result.serials[0]

# Update the message
update_result = AWAIT channel.updateMessage(
  Message(serial: serial, name: "updated", data: "updated-data"),
  operation: MessageOperation(description: "edited content")
)
```

### Assertions
```pseudo
# Update returns a version serial
ASSERT update_result IS UpdateDeleteResult
ASSERT update_result.versionSerial IS String
ASSERT update_result.versionSerial.length > 0

# Verify via getMessage — poll until the update is visible
updated_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.action == MessageAction.MESSAGE_UPDATE:
      RETURN msg
    RETURN null
)
ASSERT updated_msg.name == "updated"
ASSERT updated_msg.data == "updated-data"
ASSERT updated_msg.action == MessageAction.MESSAGE_UPDATE
ASSERT updated_msg.version.description == "edited content"
```

---

## RSL15 — deleteMessage deletes a published message

**Test ID**: `rest/integration/RSL15/delete-message-1`

**Spec requirement:** RSL15 — `deleteMessage()` sends a PATCH that marks a message as deleted.

Tests that a published message can be deleted.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15-delete-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish original message
publish_result = AWAIT channel.publish(name: "to-delete", data: "delete-me")
serial = publish_result.serials[0]

# Delete the message
delete_result = AWAIT channel.deleteMessage(
  Message(serial: serial)
)
```

### Assertions
```pseudo
ASSERT delete_result IS UpdateDeleteResult
ASSERT delete_result.versionSerial IS String
ASSERT delete_result.versionSerial.length > 0

# Verify via getMessage — poll until the delete is visible
deleted_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.action == MessageAction.MESSAGE_DELETE:
      RETURN msg
    RETURN null
)
ASSERT deleted_msg.action == MessageAction.MESSAGE_DELETE
```

---

## RSL14 — getMessageVersions returns version history

**Test ID**: `rest/integration/RSL14/get-message-versions-0`

**Spec requirement:** RSL14 — `getMessageVersions()` retrieves all versions of a message.

Tests that version history contains the original and all updates.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL14-versions-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish original
publish_result = AWAIT channel.publish(name: "versioned", data: "v1")
serial = publish_result.serials[0]

# Update twice
AWAIT channel.updateMessage(
  Message(serial: serial, data: "v2"),
  operation: MessageOperation(description: "first edit")
)
AWAIT channel.updateMessage(
  Message(serial: serial, data: "v3"),
  operation: MessageOperation(description: "second edit")
)

# Poll version history until all versions appear
versions = poll_until_success(
  condition: FUNCTION() =>
    result = AWAIT channel.getMessageVersions(serial)
    IF result.items.length >= 3:
      RETURN result
    RETURN null
)
```

### Assertions
```pseudo
ASSERT versions IS PaginatedResult
ASSERT versions.items.length >= 3  # Original + 2 updates

# All items should be Messages with the same serial
FOR item IN versions.items:
  ASSERT item IS Message
  ASSERT item.serial == serial
```

---

## RSL15 — appendMessage appends to a published message

**Test ID**: `rest/integration/RSL15/append-message-2`

**Spec requirement:** RSL15 — `appendMessage()` sends a PATCH with `MESSAGE_APPEND` action.

Tests that a message can be appended to.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15-append-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish original
publish_result = AWAIT channel.publish(name: "appendable", data: "original")
serial = publish_result.serials[0]

# Append to the message
append_result = AWAIT channel.appendMessage(
  Message(serial: serial, data: "appended-data"),
  operation: MessageOperation(description: "appended content")
)
```

### Assertions
```pseudo
ASSERT append_result IS UpdateDeleteResult
ASSERT append_result.versionSerial IS String
ASSERT append_result.versionSerial.length > 0
```

---

## RSL15 — patchMessage patches values inside JSON data and headers

**Test ID**: `rest/integration/RSL15/patch-message-3`

| Spec | Requirement |
|------|-------------|
| RSL15b1 | `patchMessage()` sends a PATCH with `MESSAGE_PATCH` action |
| RSL15e | Returns an `UpdateDeleteResult` |
| RSL15g | The `data` of each operation in `patches` is encoded per MPD3 |

Tests that Ably accepts the `patches` that the SDK sends, and applies its data and header operations to the stored message, as `getMessage()` shows.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15-patch-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish a message with JSON object data and headers
publish_result = AWAIT channel.publish(message: Message(
  name: "patchable",
  data: { "content": [{ "text": "Hel" }], "status": "draft", "tmp": true },
  extras: { "headers": { "draft": "true", "author": "a" } }
))
serial = publish_result.serials[0]

# Patch values inside data, and the headers
patch_result = AWAIT channel.patchMessage(
  Message(
    serial: serial,
    patches: MessagePatches(
      data: [
        MessagePatchDataOperation(op: "append", path: "/content/0/text", data: "lo"),
        MessagePatchDataOperation(op: "set", path: "/status", data: "done"),
        MessagePatchDataOperation(op: "set", path: "/count", data: 2),
        MessagePatchDataOperation(op: "set", path: "/content/-", data: { "text": "world" }),
        MessagePatchDataOperation(op: "remove", path: "/tmp")
      ],
      extras: {
        "headers": [
          MessagePatchHeaderOperation(op: "set", key: "status", value: "complete"),
          MessagePatchHeaderOperation(op: "remove", key: "draft")
        ]
      }
    )
  ),
  operation: MessageOperation(description: "patched content")
)

# Poll until the patched version is visible
patched_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.version.serial == patch_result.versionSerial:
      RETURN msg
    RETURN null
)
```

### Assertions
```pseudo
ASSERT patch_result IS UpdateDeleteResult
ASSERT patch_result.versionSerial IS String
ASSERT patch_result.versionSerial.length > 0

ASSERT patched_msg.serial == serial
ASSERT patched_msg.name == "patchable"
ASSERT patched_msg.action == MessageAction.MESSAGE_UPDATE
ASSERT patched_msg.version.description == "patched content"

ASSERT patched_msg.data == {
  "content": [{ "text": "Hello" }, { "text": "world" }],
  "status": "done",
  "count": 2
}
ASSERT patched_msg.extras["headers"] == { "author": "a", "status": "complete" }
```

---

## RSL15g, MPD3 — patch values of every type are applied as sent

**Test ID**: `rest/integration/RSL15g/patch-values-round-trip-0`

| Spec | Requirement |
|------|-------------|
| RSL15g | The `data` of each operation in `patches` is encoded per MPD3 |
| MPD3a | A string is sent unchanged |
| MPD3c | Any other value, including a number, boolean or `null`, is sent as JSON text with `encoding` `json` |

Tests that Ably decodes the value of each operation, as the SDK encodes it with the current protocol, into the value that the SDK was given.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15g-values-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
publish_result = AWAIT channel.publish(name: "values", data: { "initial": true })
serial = publish_result.serials[0]

patch_result = AWAIT channel.patchMessage(
  Message(
    serial: serial,
    patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "set", path: "/string", data: "text"),
      MessagePatchDataOperation(op: "set", path: "/number", data: 42),
      MessagePatchDataOperation(op: "set", path: "/boolean", data: false),
      MessagePatchDataOperation(op: "set", path: "/null", data: null),
      MessagePatchDataOperation(op: "set", path: "/object", data: { "b": 1 }),
      MessagePatchDataOperation(op: "set", path: "/array", data: [1, "two"])
    ])
  )
)

patched_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.version.serial == patch_result.versionSerial:
      RETURN msg
    RETURN null
)
```

### Assertions
```pseudo
ASSERT patched_msg.data == {
  "initial": true,
  "string": "text",
  "number": 42,
  "boolean": false,
  "null": null,
  "object": { "b": 1 },
  "array": [1, "two"]
}
```

---

## RSL15 — patchMessage patches JSON text held in string data

**Test ID**: `rest/integration/RSL15/patch-json-text-4`

| Spec | Requirement |
|------|-------------|
| RSL15b1 | `patchMessage()` sends a PATCH with `MESSAGE_PATCH` action |
| TM9f5 | Patching JSON text gives JSON text representing the patched value (the behaviour of Ably that `Message.applyPatch` mirrors) |

Tests that when a message's `data` is a string holding JSON text, Ably patches it and stores a string holding JSON text with the value that `Message.applyPatch` is specified to give (see `rest/unit/types/message_apply_patch.md`). The test parses the stored text with the SDK's JSON parser (`json_parse`) and compares the JSON value, not the text. The realtime test `realtime/integration/RTL32/patch-json-text-apply-5` checks that the SDK's `applyPatch` gives the same value.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15-patch-text-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# A string, not an object: it is sent and stored as text, with no encoding
text = "{ \"content\" : [ {\"text\":\"Hel\"} ], \"tmp\": 1, \"n\": 1.0 }"
publish_result = AWAIT channel.publish(name: "text", data: text)
serial = publish_result.serials[0]

patch_result = AWAIT channel.patchMessage(
  Message(
    serial: serial,
    patches: MessagePatches(data: [
      MessagePatchDataOperation(op: "append", path: "/content/0/text", data: "lo \"world\""),
      MessagePatchDataOperation(op: "set", path: "/content/-", data: "end"),
      MessagePatchDataOperation(op: "remove", path: "/tmp"),
      MessagePatchDataOperation(op: "set", path: "/obj", data: { "spaced": 1 })
    ])
  )
)

patched_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.version.serial == patch_result.versionSerial:
      RETURN msg
    RETURN null
)
```

### Assertions
```pseudo
ASSERT patched_msg.data IS String
ASSERT json_parse(patched_msg.data) == {
  "content": [{ "text": "Hello \"world\"" }, "end"],
  "n": 1,
  "obj": { "spaced": 1 }
}
ASSERT patched_msg.encoding IS null OR patched_msg.encoding == ""
```

---

## RSL15h — patchMessage fails on an encrypted channel, while updateMessage works

**Test ID**: `rest/integration/RSL15h/patch-encrypted-channel-rejected-0`

| Spec | Requirement |
|------|-------------|
| RSL15h | On a channel with a `cipher`, `patchMessage()` does not send the request, and fails with `code` 40000 and `statusCode` 400; the other operations are not affected |
| RSL5a | Message payloads on a channel with a `cipher` are encrypted when sent and decrypted when received |

Tests that on an encrypted channel `patchMessage()` fails and leaves the stored message unchanged, while `updateMessage()` still updates it, with its data encrypted and decrypted. The only version after the original is the update's, so the patch did not reach Ably.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSL15h-encrypted-" + random_id()
channel = client.channels.get(channel_name, options: RestChannelOptions(
  cipher: CipherParams(key: base64_decode("WUP6u0K7MXI5Zeo0VppPwg=="), algorithm: "aes", mode: "cbc")
))
```

### Test Steps
```pseudo
publish_result = AWAIT channel.publish(name: "secret", data: { "text": "Hel" })
serial = publish_result.serials[0]

AWAIT channel.patchMessage(Message(
  serial: serial,
  patches: MessagePatches(data: [
    MessagePatchDataOperation(op: "append", path: "/text", data: "lo")
  ])
)) FAILS WITH patch_error

update_result = AWAIT channel.updateMessage(
  Message(serial: serial, data: { "text": "Hello" }),
  operation: MessageOperation(description: "updated")
)

updated_msg = poll_until_success(
  condition: FUNCTION() =>
    msg = AWAIT channel.getMessage(serial)
    IF msg.version.serial == update_result.versionSerial:
      RETURN msg
    RETURN null
)

versions = poll_until_success(
  condition: FUNCTION() =>
    page = AWAIT channel.getMessageVersions(serial)
    IF page.items.length >= 2:
      RETURN page
    RETURN null
)
```

### Assertions
```pseudo
ASSERT patch_error.code == 40000
ASSERT patch_error.statusCode == 400

ASSERT updated_msg.action == MessageAction.MESSAGE_UPDATE
ASSERT updated_msg.data == { "text": "Hello" }
ASSERT updated_msg.version.description == "updated"

# The original and the update, and no version from the patch
ASSERT versions.items.length == 2
FOR item IN versions.items:
  ASSERT item.version.serial IN [serial, update_result.versionSerial]
```

---

## RSAN1, RSAN2 — publish and delete annotations on a message

**Test ID**: `rest/integration/RSAN1/annotation-lifecycle-0`

| Spec | Requirement |
|------|-------------|
| RSAN1 | `RestAnnotations#publish` creates an annotation on a message |
| RSAN2 | `RestAnnotations#delete` deletes an annotation from a message |
| RSAN3 | `RestAnnotations#get` retrieves annotations for a message |

Tests the full annotation lifecycle: create, verify, delete.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSAN-lifecycle-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish a message to annotate
publish_result = AWAIT channel.publish(name: "annotatable", data: "content")
serial = publish_result.serials[0]

# Create an annotation
AWAIT channel.annotations.publish(serial, Annotation(
  type: "com.ably.reactions",
  name: "like"
))

# Verify annotation exists — poll until it appears
annotations = poll_until_success(
  condition: FUNCTION() =>
    result = AWAIT channel.annotations.get(serial)
    IF result.items.length >= 1:
      RETURN result
    RETURN null
)
ASSERT annotations.items.length >= 1

found = false
FOR ann IN annotations.items:
  IF ann.type == "com.ably.reactions" AND ann.name == "like":
    found = true
    ASSERT ann.action == AnnotationAction.ANNOTATION_CREATE
    ASSERT ann.messageSerial == serial
ASSERT found == true

# Delete the annotation
AWAIT channel.annotations.delete(serial, Annotation(
  type: "com.ably.reactions",
  name: "like"
))
```

---

## RSAN3 — get annotations returns PaginatedResult

**Test ID**: `rest/integration/RSAN3/get-annotations-paginated-0`

**Spec requirement:** RSAN3c — Returns a `PaginatedResult<Annotation>` containing decoded annotations.

Tests that multiple annotations can be retrieved as a paginated result.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
channel_name = "mutable:test-RSAN3-paginated-" + random_id()
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Publish a message
publish_result = AWAIT channel.publish(name: "multi-annotated", data: "content")
serial = publish_result.serials[0]

# Publish multiple annotations
AWAIT channel.annotations.publish(serial, Annotation(
  type: "com.ably.reactions",
  name: "like"
))
AWAIT channel.annotations.publish(serial, Annotation(
  type: "com.ably.reactions",
  name: "heart"
))

# Retrieve annotations — poll until both appear
result = poll_until_success(
  condition: FUNCTION() =>
    r = AWAIT channel.annotations.get(serial)
    IF r.items.length >= 2:
      RETURN r
    RETURN null
)
```

### Assertions
```pseudo
ASSERT result IS PaginatedResult
ASSERT result.items.length >= 2

FOR ann IN result.items:
  ASSERT ann IS Annotation
  ASSERT ann.messageSerial == serial
  ASSERT ann.type == "com.ably.reactions"
  ASSERT ann.timestamp IS NOT null
```
