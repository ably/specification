# Message.applyPatch Tests

Spec points: `TM9`, `TM9a`, `TM9b`, `TM9c`, `TM9d`, `TM9d1`–`TM9d4`, `TM9e`, `TM9f`, `TM9f1`–`TM9f5`, `TM9g`, `TM9g1`–`TM9g4`

## Test Type
Unit test (no mocking needed — `Message.applyPatch` is a pure function)

## Conventions

The message and the patch are built with `Message.fromEncoded` (TM3), as the SDK would decode them on receipt, so each operation's value is in the form MPD4 gives it. Two helpers keep the tests short:

```pseudo
FUNCTION decode(values):
  RETURN AWAIT Message.fromEncoded({ "serial": "s1", "timestamp": 1, ...values })

FUNCTION decode_patch(patches, values = {}):
  RETURN decode({
    "action": 6,  # MESSAGE_PATCH
    "version": { "serial": "v2", "timestamp": 2 },
    "patches": patches,
    ...values
  })
```

A message whose `data` is decoded JSON is built with `"encoding": "json"`; a message whose `data` is JSON text is built with the text and no encoding, so it decodes to a string.

When the result's `data` is JSON text, the tests parse it with the SDK's JSON parser (`json_parse`) and compare the JSON value, not the text, since TM9f5 does not specify the whitespace, member order, or form of numbers and strings in the resulting text (TM9f5a).

Every failure of `applyPatch` is an `ErrorInfo` with `statusCode` 400. Its `code` is 40013 for an operation that cannot be applied, whatever the reason (TM9e), and 40000 for a patch whose `action` or `serial` is wrong (TM9a, TM9b).

---

## TM9d, TM9f3, TM9g1 — applies operations to decoded JSON data

**Test ID**: `rest/unit/TM9f3/apply-to-decoded-data-0`

| Spec | Requirement |
|------|-------------|
| TM9d1 | The result's `action` is `MESSAGE_UPDATE` |
| TM9d4 | The result's `version` is the patch's `version` |
| TM9f3e | `set` with the last reference token `-` adds an element after the last one |
| TM9f3d | `set` of an object member adds the member if absent |
| TM9f3f | `append` concatenates a string value |
| TM9f3h | A value with `encoding` `json` is the JSON value its text represents |
| TM9g1 | Header operations `set` and `remove` change `extras.headers` |

Tests that `applyPatch` applies data and header operations to a message whose `data` is a decoded JSON object.

### Test Steps
```pseudo
message = decode({
  "name": "reply",
  "data": "{\"content\":[{\"type\":\"text\",\"text\":\"Hel\"}],\"meta\":{\"kept\":true}}",
  "encoding": "json",
  "extras": { "headers": { "status": "streaming", "model": "m1" } }
})
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/content/0/text", "data": "lo" },
    { "op": "set", "path": "/content/-", "data": "{\"type\":\"tool\"}", "encoding": "json" },
    { "op": "set", "path": "/done", "data": "true", "encoding": "json" }
  ],
  "extras": {
    "headers": [
      { "op": "set", "key": "status", "value": "complete" },
      { "op": "remove", "key": "model" }
    ]
  }
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.action == MessageAction.MESSAGE_UPDATE
ASSERT patched.serial == "s1"
ASSERT patched.name == "reply"
ASSERT patched.version.serial == "v2"
ASSERT patched.data == {
  "content": [{ "type": "text", "text": "Hello" }, { "type": "tool" }],
  "meta": { "kept": true },
  "done": true
}
ASSERT patched.encoding IS null OR patched.encoding == ""
ASSERT patched.extras == { "headers": { "status": "complete" } }
ASSERT patched.patches IS null
ASSERT patched IS Message
```

---

## TM9d — keeps the message's fields other than data, extras and version

**Test ID**: `rest/unit/TM9d/keeps-message-fields-0`

| Spec | Requirement |
|------|-------------|
| TM9d | The result has the message's attribute values, except those in TM9d1–TM9d4 |
| TM9d | The patch's own `clientId`, `connectionId` and `timestamp` do not affect the result |

Tests that the result takes only `action`, `data`, `encoding`, `extras` and `version` from applying the patch.

### Test Steps
```pseudo
message = decode({ "clientId": "author", "connectionId": "c1", "data": "Hel" })
patch = decode_patch(
  { "data": [{ "op": "append", "data": "lo" }] },
  { "clientId": "patcher", "connectionId": "c2", "timestamp": 2 }
)

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.clientId == "author"
ASSERT patched.connectionId == "c1"
ASSERT patched.timestamp == 1
ASSERT patched.version.serial == "v2"
ASSERT patched.data == "Hello"
```

---

## TM9c — does not mutate the message

**Test ID**: `rest/unit/TM9c/message-not-mutated-0`

**Spec requirement:** TM9c — The SDK must not mutate the message, nor any value it holds, such as a JSON-encodable object or array in its `data` or its `extras`.

Tests that the message, its decoded data and its extras are unchanged after `applyPatch`.

### Test Steps
```pseudo
message = decode({
  "action": 0,  # MESSAGE_CREATE
  "data": "{\"a\":{\"text\":\"x\"},\"b\":{\"unchanged\":true},\"list\":[1]}",
  "encoding": "json",
  "extras": { "headers": { "h": "v" } }
})
before = message.toJson()
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/a/text", "data": "y" },
    { "op": "set", "path": "/list/-", "data": "2", "encoding": "json" }
  ],
  "extras": { "headers": [{ "op": "set", "key": "h", "value": "w" }] }
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT message.toJson() == before
ASSERT message.action == MessageAction.MESSAGE_CREATE
ASSERT message.data == { "a": { "text": "x" }, "b": { "unchanged": true }, "list": [1] }
ASSERT message.extras == { "headers": { "h": "v" } }

ASSERT patched.data == { "a": { "text": "xy" }, "b": { "unchanged": true }, "list": [1, 2] }
ASSERT patched.extras == { "headers": { "h": "w" } }
```

---

## TM9f5 — applies operations to JSON text

**Test ID**: `rest/unit/TM9f5/apply-to-json-text-0`

| Spec | Requirement |
|------|-------------|
| TM9f5 | For `data` holding JSON text, the result is JSON text representing the value that applying the operation (TM9f3) to the value of `data` gives |
| TM9f3d | `set` of an object member adds the member if absent |
| TM9f3e | `set` with the last reference token `-` adds an element after the last one |
| TM9f3f | `append` concatenates a string value |
| TM9f3h | A value with `encoding` `json` is the JSON value its text represents |

Tests that operations on a string holding JSON text give a string holding JSON text with the expected value, whatever the formatting of the original text.

### Test Steps
```pseudo
text = "{ \"content\" : [ {\"text\":\"Hel\"} ], \"n\": 1.0 }"
message = decode({ "data": text })
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/content/0/text", "data": "lo \"world\"" },
    { "op": "set", "path": "/obj", "data": "{ \"spaced\" : 1 }", "encoding": "json" },
    { "op": "set", "path": "/content/-", "data": "end" }
  ]
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.data IS String
ASSERT json_parse(patched.data) == {
  "content": [{ "text": "Hello \"world\"" }, "end"],
  "n": 1,
  "obj": { "spaced": 1 }
}
ASSERT patched.encoding IS null OR patched.encoding == ""
```

---

## TM9f3 — a path operation on binary data cannot be applied

**Test ID**: `rest/unit/TM9f3/path-on-binary-rejected-0`

**Spec requirement:** TM9f3 — An operation with a path applies to JSON held as a JSON-encodable object or array, or as a string holding JSON text. If `data` is anything else, including binary, the operation cannot be applied.

Tests that a path operation on binary `data` fails, even when the binary holds UTF-8 JSON text.

### Test Steps
```pseudo
text = "{ \"content\" : [ {\"text\":\"Hel\"} ] }"
message = decode({ "data": base64_encode(utf8_encode(text)), "encoding": "base64" })
patch = decode_patch({
  "data": [{ "op": "append", "path": "/content/0/text", "data": "lo" }]
})
```

### Assertions
```pseudo
Message.applyPatch(message, patch) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400
```

---

## TM9f5, TM9f3g — removes members and elements from JSON text

**Test ID**: `rest/unit/TM9f5/remove-from-json-text-0`

| Spec | Requirement |
|------|-------------|
| TM9f5 | For `data` holding JSON text, the result is JSON text representing the value that applying the operation (TM9f3) to the value of `data` gives |
| TM9f3g | `remove` removes the member from an object, or the element from an array, moving every later element to the index before it |

Tests removing a member or element that is followed by another, that is the last of several, and that is the only one, from JSON text kept outside an Ably message, passed as the message's `data`.

### Test Steps
```pseudo
patch = decode_patch({
  "data": [
    { "op": "remove", "path": "/a/1" },
    { "op": "remove", "path": "/b" },
    { "op": "remove", "path": "/c" },
    { "op": "remove", "path": "/d/only" }
  ]
})
message = Message(serial: "s1", data: "{\"a\":[1,2,3],\"b\":2,\"c\":3,\"d\":{\"only\":true}}")

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.data IS String
ASSERT json_parse(patched.data) == { "a": [1, 3], "d": {} }
```

### Test Steps (last of several)
```pseudo
message2 = Message(serial: "s1", data: "{\"a\":1, \"b\":2}")
patch2 = decode_patch({ "data": [{ "op": "remove", "path": "/b" }] })

patched2 = Message.applyPatch(message2, patch2)
```

### Assertions (last of several)
```pseudo
ASSERT patched2.data IS String
ASSERT json_parse(patched2.data) == { "a": 1 }
```

---

## TM9f5, TM9f3a — escaped member names are matched by their value

**Test ID**: `rest/unit/TM9f5/escaped-member-name-0`

| Spec | Requirement |
|------|-------------|
| TM9f5 | Operations apply to the JSON value that the text represents, so a member name is the string its JSON string represents |
| TM9f3a | Each reference token is unescaped as RFC 6901 section 4 specifies |

Tests that a member whose name is escaped in the JSON text is found by its unescaped name, and that RFC 6901 escapes in the path are unescaped.

### Test Steps
```pseudo
message = decode({ "data": "{\"a\\u0062\":\"x\",\"c/d\":\"y\"}" })
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/ab", "data": "1" },
    { "op": "append", "path": "/c~1d", "data": "2" }
  ]
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.data IS String
ASSERT json_parse(patched.data) == { "ab": "x1", "c/d": "y2" }
```

---

## TM9f5, TM9f5d — strings written into JSON text are escaped

**Test ID**: `rest/unit/TM9f5/json-string-escaping-0`

| Spec | Requirement |
|------|-------------|
| TM9f5 | For `data` holding JSON text, the result is JSON text representing the value that applying the operation (TM9f3) to the value of `data` gives |
| TM9f5d | A string written into the resulting text, including a member name, is written as a JSON string |

Tests that strings written into JSON text, for both `append` and a new member's name, are escaped so that the text is valid JSON representing the strings exactly, including quotation marks, backslashes and control characters. TM9f5d only says that the SDK should write strings in the form that Ably does, so the test does not check the text itself.

### Test Steps
```pseudo
message = decode({ "data": "{\"t\":\"\"}" })
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/t", "data": "q\"b\\n\nt\tc\u0001\u001f/é<>&" },
    { "op": "set", "path": "/new\nkey", "data": "v" }
  ]
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT patched.data IS String
ASSERT json_parse(patched.data) == { "t": "q\"b\\n\nt\tc\u0001\u001f/é<>&", "new\nkey": "v" }
```

---

## TM9f2 — applies operations to the whole of data

**Test ID**: `rest/unit/TM9f2/apply-to-whole-data-0`

| Spec | Requirement |
|------|-------------|
| TM9f2a | `set` without a path replaces `data` and `encoding`; a `json` value of any type is decoded and the `encoding` is empty |
| TM9f2b | `append` to absent `data` sets it to the operation's `data`, string or binary, and the `encoding` is empty |
| TM9f2c | `append` of a string to a string, or binary to binary, concatenates them, and the `encoding` is empty |

Tests the operations without a `path`.

### Test Steps and Assertions
```pseudo
append = decode_patch({ "data": [{ "op": "append", "data": " world" }] })

# TM9f2c — string
ASSERT Message.applyPatch(decode({ "data": "hello" }), append).data == "hello world"

# TM9f2b — absent data
appended = Message.applyPatch(decode({}), append)
ASSERT appended.data == " world"
ASSERT appended.encoding IS null OR appended.encoding == ""

append_binary = decode_patch({ "data": [{ "op": "append", "data": "Aw==", "encoding": "base64" }] })

# TM9f2c — binary
appended = Message.applyPatch(decode({ "data": "AQI=", "encoding": "base64" }), append_binary)
ASSERT appended.data IS Binary
ASSERT appended.data == base64_decode("AQID")
ASSERT appended.encoding IS null OR appended.encoding == ""

# TM9f2b — absent data, binary
appended = Message.applyPatch(decode({}), append_binary)
ASSERT appended.data == base64_decode("Aw==")
ASSERT appended.encoding IS null OR appended.encoding == ""

# TM9f2a — set to a JSON value
set = decode_patch({ "data": [{ "op": "set", "data": "{\"a\":1}", "encoding": "json" }] })
patched = Message.applyPatch(decode({ "data": "hello" }), set)
ASSERT patched.data == { "a": 1 }
ASSERT patched.encoding IS null OR patched.encoding == ""

# TM9f2a — set to a string
set_string = decode_patch({ "data": [{ "op": "set", "data": "replaced" }] })
ASSERT Message.applyPatch(decode({ "data": "{\"a\":1}", "encoding": "json" }), set_string).data == "replaced"

# TM9f2a — set to a JSON scalar
FOR [text, value] IN [["null", null], ["1", 1], ["true", true], ["\"s\"", "s"]]:
  set_scalar = decode_patch({ "data": [{ "op": "set", "data": text, "encoding": "json" }] })
  patched = Message.applyPatch(decode({ "data": "hello" }), set_scalar)
  ASSERT patched.data == value
  ASSERT patched.encoding IS null OR patched.encoding == ""

# TM9f2a — set to binary
set_binary = decode_patch({ "data": [{ "op": "set", "data": "AQI=", "encoding": "base64" }] })
patched = Message.applyPatch(decode({ "data": "hello" }), set_binary)
ASSERT patched.data == base64_decode("AQI=")
ASSERT patched.encoding IS null OR patched.encoding == ""

# TM9f2a — set with another encoding, which is kept
set_encoded = decode_patch({ "data": [{ "op": "set", "data": "AQI=", "encoding": "cipher+aes-128-cbc/base64" }] })
patched = Message.applyPatch(decode({ "data": "hello" }), set_encoded)
ASSERT patched.data == base64_decode("AQI=")
ASSERT patched.encoding == "cipher+aes-128-cbc"
```

---

## TM9f2d — rejects whole-data operations that cannot be applied

**Test ID**: `rest/unit/TM9f2d/append-whole-non-string-0`

| Spec | Requirement |
|------|-------------|
| TM9f2b | `append` to absent `data` requires the operation's `encoding` to be empty |
| TM9f2d | Any other `append` without a path, and any `remove` without a path, cannot be applied |
| TM9e | Each fails with 40013 |

Tests that appending without a path to decoded JSON data, appending a JSON value without a path, and removing without a path, fail.

### Test Steps and Assertions
```pseudo
message = decode({ "data": "{\"a\":1}", "encoding": "json" })

append = decode_patch({ "data": [{ "op": "append", "data": "x" }] })
Message.applyPatch(message, append) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400

remove = decode_patch({ "data": [{ "op": "remove" }] })
Message.applyPatch(message, remove) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400

# A string cannot be appended to binary data, nor binary to a string
binary = decode({ "data": "AQI=", "encoding": "base64" })
Message.applyPatch(binary, append) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400

append_binary = decode_patch({ "data": [{ "op": "append", "data": "AQI=", "encoding": "base64" }] })
Message.applyPatch(decode({ "data": "text" }), append_binary) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400

# TM9f2b, TM9f2c — the operation's encoding must be empty
append_json = decode_patch({ "data": [{ "op": "append", "data": "\"x\"", "encoding": "json" }] })
FOR target IN [decode({}), decode({ "data": "text" })]:
  Message.applyPatch(target, append_json) FAILS WITH error
  ASSERT error.code == 40013
  ASSERT error.statusCode == 400
```

---

## TM9e — rejects the whole patch if any operation is rejected

**Test ID**: `rest/unit/TM9e/atomic-rejection-0`

**Spec requirement:** TM9e — If any operation cannot be applied, `applyPatch` must fail with an `ErrorInfo` with `code` 40013 and `statusCode` 400, and must not return a result. The `message` should identify the operation by its index.

Tests that a failure in the second operation fails the whole patch, and leaves the message unchanged.

### Test Steps
```pseudo
message = decode({ "data": "{\"a\":\"x\"}", "encoding": "json", "extras": { "headers": { "h": "v" } } })
patch = decode_patch({
  "data": [
    { "op": "append", "path": "/a", "data": "y" },
    { "op": "append", "path": "/missing", "data": "y" }
  ],
  "extras": { "headers": [{ "op": "set", "key": "h", "value": "w" }] }
})
```

### Assertions
```pseudo
Message.applyPatch(message, patch) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400

ASSERT message.data == { "a": "x" }
ASSERT message.extras == { "headers": { "h": "v" } }
```

---

## TM9f1, TM9f3 — rejects operations that cannot be applied

**Test ID**: `rest/unit/TM9f3/invalid-operations-rejected-0`

| Spec | Requirement |
|------|-------------|
| TM9f1 | An `op` other than `set`, `append` or `remove`, or, other than for a `set` without a path, an `encoding` other than absent or `json`, cannot be applied |
| TM9f3 | A path operation requires `data` to be a JSON object or array |
| TM9f3a | A `path` must be a JSON Pointer |
| TM9f3b | Every reference token but the last must reference an existing value |
| TM9f3c | The parent must be an object or array |
| TM9f3e | `set` of an array element requires `-` or an existing index |
| TM9f3f | `append` requires an existing string, and cannot use `-` |
| TM9f3g | `remove` requires an existing value, and cannot use `-` |
| TM9f3i | An operation with a binary value cannot be applied |
| TM9e | Each case fails with 40013 |

Tests each case that cannot be applied, against both decoded JSON data and JSON text, since the SDK applies operations to each form separately (TM9f4, TM9f5).

### Test Steps and Assertions
```pseudo
cases = [
  # [data, operation]
  [{ "a": 1 },  { "op": "append", "path": "/a", "data": "x" }],    # TM9f3f: not a string
  [{ "a": [] }, { "op": "append", "path": "/a/-", "data": "x" }],  # TM9f3f: "-"
  [{ "a": "x" }, { "op": "append", "path": "/a", "data": "\"y\"", "encoding": "json" }],  # TM9f3f: encoding not empty
  [{ "a": [] }, { "op": "remove", "path": "/a/-" }],               # TM9f3g: "-"
  [{ "a": [] }, { "op": "set", "path": "/a/0", "data": "x" }],     # TM9f3e: no element 0
  [{ "a": [1] }, { "op": "set", "path": "/a/01", "data": "x" }],   # TM9f3e: leading zero is not an index
  [{ "a": 1 },  { "op": "set", "path": "/a/b", "data": "x" }],     # TM9f3c: parent is a number
  [{ "a": 1 },  { "op": "set", "path": "/x/y", "data": "x" }],     # TM9f3b: /x does not exist
  [{ "a": 1 },  { "op": "set", "path": "a", "data": "x" }],        # TM9f3a: no leading "/"
  [{ "a": 1 },  { "op": "set", "path": "/~2", "data": "x" }],      # TM9f3a: invalid "~" escape
  [{ "a": 1 },  { "op": "remove", "path": "/b" }],                 # TM9f3g: /b does not exist
  [{ "a": 1 },  { "op": "move", "path": "/a" }],                   # TM9f1: unknown op
  [{ "a": 1 },  { "op": "set", "path": "/a", "data": "x", "encoding": "utf-8" }],  # TM9f1: encoding not json
  [{ "a": 1 },  { "op": "set", "path": "/a", "data": "AQI=", "encoding": "base64" }]  # TM9f3i: binary value
]

FOR [data, op] IN cases:
  FOR message IN [
    decode({ "data": json_stringify(data), "encoding": "json" }),  # decoded JSON
    decode({ "data": json_stringify(data) })                       # JSON text
  ]:
    patch = decode_patch({ "data": [op] })
    Message.applyPatch(message, patch) FAILS WITH error
    ASSERT error.code == 40013
    ASSERT error.statusCode == 400

# TM9f3 — a path operation on data that is not a JSON object or array
not_container = decode({ "data": "plain text" })
patch = decode_patch({ "data": [{ "op": "set", "path": "/a", "data": "x" }] })
Message.applyPatch(not_container, patch) FAILS WITH error
ASSERT error.code == 40013

# TM9f1 — an encoding other than json cannot be applied to an append to the whole of data either
append_encoded = decode_patch({ "data": [{ "op": "append", "data": "x", "encoding": "utf-8" }] })
Message.applyPatch(decode({ "data": "text" }), append_encoded) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400
```

---

## TM9g1 — rejects removing a header that does not exist

**Test ID**: `rest/unit/TM9g1/remove-missing-header-0`

**Spec requirement:** TM9g1 — `remove` cannot be applied if `extras.headers` does not have the header.

### Test Steps and Assertions
```pseudo
message = decode({ "data": "x" })
patch = decode_patch({ "extras": { "headers": [{ "op": "remove", "key": "h" }] } })

Message.applyPatch(message, patch) FAILS WITH error
ASSERT error.code == 40013
ASSERT error.statusCode == 400
```

---

## TM9g1 — set header adds extras and headers when absent

**Test ID**: `rest/unit/TM9g1/set-header-adds-extras-1`

**Spec requirement:** TM9g1 — `set` sets the member of `extras.headers` named by its `key`, adding `extras` and `extras.headers` if they are absent.

### Test Steps and Assertions
```pseudo
message = decode({ "data": "x" })
patch = decode_patch({ "extras": { "headers": [{ "op": "set", "key": "status", "value": "done" }] } })

ASSERT Message.applyPatch(message, patch).extras == { "headers": { "status": "done" } }
```

---

## TM9d, TM9g2, TM9g4 — sets or removes the user claim, ignoring the patch's own extras

**Test ID**: `rest/unit/TM9g2/user-claim-operations-0`

| Spec | Requirement |
|------|-------------|
| TM9g2 | `userClaim` `set` sets `extras.userClaim`; `remove` deletes it, if present |
| TM9g4 | If deleting `extras.userClaim` leaves `extras` empty, the result has no `extras` |
| TM9d | The patch's own `extras` do not affect the result |

### Test Steps and Assertions
```pseudo
message = decode({ "data": "x", "extras": { "headers": { "h": "v" }, "userClaim": "moderator" } })

set = decode_patch(
  { "data": [{ "op": "append", "data": "y" }], "extras": { "userClaim": { "op": "set", "value": "guest" } } },
  { "extras": { "push": { "notification": { "title": "t" } }, "userClaim": "guest" } }
)
patched = Message.applyPatch(message, set)
ASSERT patched.extras == { "headers": { "h": "v" }, "userClaim": "guest" }
ASSERT patched.version.serial == "v2"

remove = decode_patch({
  "data": [{ "op": "append", "data": "y" }],
  "extras": { "userClaim": { "op": "remove" } }
})
ASSERT Message.applyPatch(message, remove).extras == { "headers": { "h": "v" } }

# Removing a missing claim succeeds, and leaves no extras (TM9g4)
unclaimed = decode({ "data": "x" })
ASSERT Message.applyPatch(unclaimed, remove).extras IS null
```

---

## TM9g3 — removes privileged extras

**Test ID**: `rest/unit/TM9g3/privileged-remove-0`

**Spec requirement:** TM9g3 — `privileged` `remove` deletes `extras.privileged`, if present.

### Test Steps and Assertions
```pseudo
message = decode({ "data": "x", "extras": { "headers": { "h": "v" }, "privileged": { "skipRule": "*" } } })
patch = decode_patch({
  "extras": {
    "headers": [{ "op": "set", "key": "h", "value": "w" }],
    "privileged": { "op": "remove" }
  }
})

ASSERT Message.applyPatch(message, patch).extras == { "headers": { "h": "w" } }
```

---

## TM9a, TM9b — rejects a patch for another message, or a message that is not a patch

**Test ID**: `rest/unit/TM9a/reject-non-patch-or-serial-0`

| Spec | Requirement |
|------|-------------|
| TM9a | If the patch's `action` is not `MESSAGE_PATCH`, fail with 40000 |
| TM9b | If the patch's `serial` is not the message's `serial`, fail with 40000 |

### Test Steps and Assertions
```pseudo
message = decode({ "data": "x" })

# TM9b
other = decode_patch({ "data": [{ "op": "append", "data": "y" }] }, { "serial": "s2" })
Message.applyPatch(message, other) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400

# TM9a
Message.applyPatch(message, message) FAILS WITH error
ASSERT error.code == 40000
ASSERT error.statusCode == 400
```

---

## TM9f4 — sets a member named like a language-reserved key as an ordinary member

**Test ID**: `rest/unit/TM9f4/reserved-member-name-0`

**Spec requirement:** TM9f4 — The SDK must add or set a member named by a reference token as an ordinary member of the object.

Tests that a member named `__proto__` (special in JavaScript) is set as an ordinary member. Other languages run the same test; it guards against any name the language's object model treats specially.

### Test Steps
```pseudo
message = decode({ "data": "{}", "encoding": "json" })
patch = decode_patch({
  "data": [{ "op": "set", "path": "/__proto__", "data": "{\"polluted\":true}", "encoding": "json" }]
})

patched = Message.applyPatch(message, patch)
```

### Assertions
```pseudo
ASSERT keys(patched.data) == ["__proto__"]
ASSERT patched.data["__proto__"] == { "polluted": true }
```
