# Realtime Publisher Channel Tests

Spec points: `RCP7`, `RCP8`, `RCP11`

## Test Type
Unit test with mocked WebSocket, and mocked HTTP for `getMessage`

## Mock Infrastructure

See `realtime/unit/helpers/mock_websocket.md` and `rest/unit/helpers/mock_http.md`.

## Shared Helpers

See `channel_pool/helpers/pool_harness.md` for `setup_pool`, `clients_for`, `has_channel` and the other
harness functions.

## Purpose

Tests the handles that `get()` returns: what `get()` does and does not do, that each operation is passed to
the channel without attaching it, when an operation fails before reaching a client, and how long the pool
keeps its record of a channel name once handles are released.

---

## RCP7c - get does not fail and performs no I/O, in any pool state

**Test ID**: `channel_pool/unit/RCP7c/get-never-fails-0`

**Spec requirement:** RCP7c — `get` must not fail, whatever the pool state, and must not resolve a client,
create a channel object, or perform any I/O.

### Setup
```pseudo
harness = setup_pool(size: 1)
```

### Test Steps
```pseudo
before_open = harness.pool.get("a")
AWAIT harness.pool.open()
while_open = harness.pool.get("b")
process_pending_events()
sent_while_open = harness.sent.length
has_b = has_channel(harness.clients[0], "b")
AWAIT harness.pool.close()
after_close = harness.pool.get("c")
```

### Assertions
```pseudo
ASSERT before_open.name == "a"
ASSERT while_open.name == "b"
ASSERT after_close.name == "c"
ASSERT sent_while_open == 0
ASSERT has_b == false
```

---

## RCP7b, RCP11c - Each get returns a distinct handle, released independently

**Test ID**: `channel_pool/unit/RCP7b/distinct-handles-0`

| Spec | Requirement |
|------|-------------|
| RCP7b | Each call to `get` returns a distinct handle |
| RCP11c | `release` affects only the handle it is called on |

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
```

### Test Steps
```pseudo
first = harness.pool.get("chat")
second = harness.pool.get("chat")
first.release()
result = AWAIT second.publish(name: "e", data: "d")
```

### Assertions
```pseudo
ASSERT first IS NOT SAME AS second
ASSERT result.serials == ["serial-0-0"]
```

---

## RCP8a, RCP8b1, RCP8f - publish passes the message to the channel without attaching

**Test ID**: `channel_pool/unit/RCP8b1/publish-without-attach-0`

| Spec | Requirement |
|------|-------------|
| RCP8a | `name` is the channel name |
| RCP8b1 | `publish` calls `RealtimeChannel#publish` on the resolved client, and returns its result |
| RCP8f | The pool never attaches the channel object |

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
result = AWAIT channel.publish(name: "greeting", data: "hello")
```

### Assertions
```pseudo
ASSERT channel.name == "chat"
ASSERT result.serials == ["serial-0-0"]
ASSERT harness.sent.map(s => s.msg.action) == [MESSAGE]
ASSERT harness.sent[0].msg.channel == "chat"
ASSERT harness.sent[0].msg.messages[0].name == "greeting"
ASSERT harness.sent[0].msg.messages[0].data == "hello"
ASSERT harness.clients[0].channels.get("chat").state == ChannelState.initialized
```

---

## RCP8b - Every operation is passed to the channel

**Test ID**: `channel_pool/unit/RCP8b/every-operation-0`

| Spec | Requirement |
|------|-------------|
| RCP8b1 | `publish` in every form of RTL6i |
| RCP8b2 | `updateMessage`, `deleteMessage`, `appendMessage` and `patchMessage` |
| RCP8b4 | `annotations#publish` and `annotations#delete` |

Tests that each operation reaches the client as the protocol message the same call on a `RealtimeChannel`
sends.

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
AWAIT channel.publish([Message(name: "a"), Message(name: "b")])
AWAIT channel.publish(Message(name: "c"))
AWAIT channel.publish(name: "d", data: "x")
AWAIT channel.updateMessage(Message(serial: "s1", data: "edited"))
AWAIT channel.appendMessage(Message(serial: "s1", data: " more"))
AWAIT channel.deleteMessage(Message(serial: "s1"))
AWAIT channel.patchMessage(Message(serial: "s1", patches: { data: [{ op: "append", path: "/text", data: "lo" }] }))
AWAIT channel.annotations.publish("s1", OutboundAnnotation(type: "reaction:distinct.v1", name: "like"))
AWAIT channel.annotations.delete("s1", OutboundAnnotation(type: "reaction:distinct.v1", name: "like"))
```

### Assertions
```pseudo
ASSERT harness.sent.map(s => s.msg.action) == [
  MESSAGE, MESSAGE, MESSAGE, MESSAGE, MESSAGE, MESSAGE, MESSAGE, ANNOTATION, ANNOTATION
]
ASSERT harness.sent[0].msg.messages.map(m => m.name) == ["a", "b"]
ASSERT harness.sent[1].msg.messages[0].name == "c"
ASSERT harness.sent[2].msg.messages[0].name == "d"
# MESSAGE_UPDATE, MESSAGE_APPEND, MESSAGE_DELETE, MESSAGE_PATCH (TM5)
ASSERT harness.sent[3..6].map(s => s.msg.messages[0].action) == [1, 5, 2, 6]
ASSERT harness.sent.all(s => s.msg.channel == "chat")
```

---

## RCP8b3 - getMessage reads the message over REST without attaching

**Test ID**: `channel_pool/unit/RCP8b3/get-message-rest-0`

**Spec requirement:** RCP8b3 — `getMessage` calls `RealtimeChannel#getMessage` (RTL28), which makes a REST
request (RSL11b).

### Setup
```pseudo
harness = setup_pool(size: 1)
paths = []
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    paths.append(req.url.path)
    req.respond_with(200, { "name": "reply", "data": "hello", "serial": "s1" })
  }
)
install_mock(mock_http)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
message = AWAIT channel.getMessage("s1")
```

### Assertions
```pseudo
ASSERT message.name == "reply"
ASSERT message.data == "hello"
ASSERT message.serial == "s1"
ASSERT paths == ["/channels/" + encode_uri_component("chat") + "/messages/" + encode_uri_component("s1")]
ASSERT harness.sent.filter(s => s.msg.action == ATTACH) == []
```

---

## RCP8c1 - An operation on a released handle fails with 40000

**Test ID**: `channel_pool/unit/RCP8c1/released-handle-0`

**Spec requirement:** RCP8c1 — an operation on a released handle fails with 40000 / 400, without reaching a
client.

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
channel.release()
```

### Test Steps
```pseudo
AWAIT channel.publish(name: "e", data: "d") FAILS WITH publish_error
AWAIT channel.getMessage("s1") FAILS WITH get_error
```

### Assertions
```pseudo
FOR error IN [publish_error, get_error]:
  ASSERT error.code == 40000
  ASSERT error.statusCode == 400
ASSERT harness.sent == []
```

---

## RCP8c - A released handle is checked before the pool state

**Test ID**: `channel_pool/unit/RCP8c1/released-before-pool-state-1`

**Spec requirement:** RCP8c — the conditions are checked in order, so a released handle on a closed pool fails
with 40000 (RCP8c1), not 80017 (RCP8c3).

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
channel.release()
AWAIT harness.pool.close()
```

### Test Steps
```pseudo
AWAIT channel.publish(name: "e", data: "d") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40000
```

---

## RCP8c2 - An operation before open fails with 40000

**Test ID**: `channel_pool/unit/RCP8c2/before-open-0`

**Spec requirement:** RCP8c2 — an operation while the pool is `INITIALIZED` fails with 40000 / 400.

### Setup
```pseudo
harness = setup_pool(size: 1)
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
AWAIT channel.publish(name: "e", data: "d") FAILS WITH publish_error
AWAIT channel.getMessage("s1") FAILS WITH get_error
```

### Assertions
```pseudo
FOR error IN [publish_error, get_error]:
  ASSERT error.code == 40000
  ASSERT error.statusCode == 400
ASSERT harness.clients.length == 0
```

---

## RCP8d - An operation while the pool is opening goes ahead

**Test ID**: `channel_pool/unit/RCP8d/operation-while-opening-0`

| Spec | Requirement |
|------|-------------|
| RCP5c2 | The clients exist before `open` first yields |
| RCP8d | An operation while the pool is `OPENING` proceeds, and meets its client's connection state |
| RCP9g | It is queued while the connection is `CONNECTING` |

### Setup
```pseudo
harness = setup_pool(size: 1)
harness.hold.add(0)
```

### Test Steps
```pseudo
opening = harness.pool.open()
published = harness.pool.get("chat").publish(name: "e", data: "d")
poll_until(() => 0 IN harness.held)
process_pending_events()
sent_before_connected = clients_for(harness, "chat").length

release_held(harness, 0)
AWAIT opening
result = AWAIT published
```

### Assertions
```pseudo
ASSERT sent_before_connected == 0
ASSERT result.serials == ["serial-0-0"]
ASSERT clients_for(harness, "chat") == [0]
```

---

## RCP8h - Disposing a handle releases it

**Test ID**: `channel_pool/unit/RCP8h/dispose-releases-0`

**Spec requirement:** RCP8h — where the language has a scoped-release protocol, the handle implements it by
calling `release`.

Not applicable to SDKs in languages without such a protocol. Render `dispose(channel)` as the protocol's
method (`channel[Symbol.dispose]()`, `channel.close()` on an `AutoCloseable`, `channel.Dispose()`), or as the
end of a scoped block (`using`, try-with-resources, `with`).

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
dispose(channel)
AWAIT channel.publish(name: "e", data: "d") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40000
```

---

## RCP11b - The channel object is released once every handle is released

**Test ID**: `channel_pool/unit/RCP11b/release-last-handle-0`

**Spec requirement:** RCP11b — once no handle holds the name and no operation on it is in flight, the pool calls
`Channels#release` on the bound client for the name.

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
first = harness.pool.get("chat")
second = harness.pool.get("chat")
AWAIT first.publish(name: "e", data: "d")
```

### Test Steps and Assertions
```pseudo
ASSERT has_channel(harness.clients[0], "chat") == true
first.release()
ASSERT has_channel(harness.clients[0], "chat") == true
second.release()
ASSERT has_channel(harness.clients[0], "chat") == false
```

---

## RCP11c - A second release of a handle takes no action

**Test ID**: `channel_pool/unit/RCP11c/release-idempotent-0`

**Spec requirement:** RCP11c — calling `release` again on the same handle takes no action, so it cannot end
another handle's hold.

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
held = harness.pool.get("chat")
released = harness.pool.get("chat")
AWAIT held.publish(name: "e", data: "1")
bound = clients_for(harness, "chat")[0]
```

### Test Steps and Assertions
```pseudo
released.release()
released.release()
ASSERT has_channel(harness.clients[bound], "chat") == true

held.release()
ASSERT has_channel(harness.clients[bound], "chat") == false
```

---

## RCP11a, RCP11d - A name keeps its binding while an operation on it is in flight

**Test ID**: `channel_pool/unit/RCP11a/binding-kept-while-in-flight-0`

| Spec | Requirement |
|------|-------------|
| RCP11a | The record is kept while an operation on the name is in flight |
| RCP11d | An operation in flight when its handle is released continues |

Tests that a name released while its publish is unacknowledged keeps its client, so the next holder of the name
publishes through the same client.

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
harness.hold_acks = true
```

### Test Steps
```pseudo
first = harness.pool.get("chat")
published = first.publish(name: "e", data: "1")
poll_until(() => clients_for(harness, "chat").length == 1)
bound = clients_for(harness, "chat")[0]
first.release()
still_held = has_channel(harness.clients[bound], "chat")

second = harness.pool.get("chat")
republished = second.publish(name: "e", data: "2")
poll_until(() => clients_for(harness, "chat").length == 2)
release_acks(harness)
AWAIT published
AWAIT republished
second.release()
```

### Assertions
```pseudo
ASSERT still_held == true
ASSERT clients_for(harness, "chat") == [bound, bound]
ASSERT has_channel(harness.clients[bound], "chat") == false
```

---

## RCP11b, RCP9e - A released name no longer counts towards its client's bound count

**Test ID**: `channel_pool/unit/RCP11b/released-name-frees-client-1`

**Spec requirement:** RCP11b — discarding a name's record decrements the bound count of its client, so a new
name goes to that client (RCP9b).

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
a = harness.pool.get("a")
b = harness.pool.get("b")
AWAIT a.publish(name: "e", data: "d")
AWAIT b.publish(name: "e", data: "d")
```

### Test Steps
```pseudo
a.release()
AWAIT harness.pool.get("c").publish(name: "e", data: "d")
```

### Assertions
```pseudo
ASSERT clients_for(harness, "a") != clients_for(harness, "b")
ASSERT clients_for(harness, "c") == clients_for(harness, "a")
```
