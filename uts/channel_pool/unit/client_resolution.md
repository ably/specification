# Realtime Channel Pool Client Resolution Tests

Spec points: `RCP9`, `RCP10`

## Test Type
Unit test with mocked WebSocket, and mocked HTTP for `getMessage`

## Mock Infrastructure

See `realtime/unit/helpers/mock_websocket.md` and `rest/unit/helpers/mock_http.md`.

## Shared Helpers

See `channel_pool/helpers/pool_harness.md` for `setup_pool`, `clients_for`, `disconnect_client`,
`fail_client`, `reconnect_client`, `attempts_of` and `has_channel`.

## Purpose

Tests which pool client serves each operation: affinity of a name to its connected client, balancing new
names by bound count, moving a name off a client that is not connected, keeping it when no client is
connected, and how the pool reconnects a failed client.

---

## RCP9a - Every handle on a name goes through one client

**Test ID**: `channel_pool/unit/RCP9a/name-affinity-0`

**Spec requirement:** RCP9a — while the bound client is `CONNECTED`, every operation on the name, through any
handle, goes through it.

### Setup
```pseudo
harness = setup_pool(size: 4)
AWAIT harness.pool.open()
first = harness.pool.get("chat")
second = harness.pool.get("chat")
```

### Test Steps
```pseudo
AWAIT first.publish(name: "e", data: "1")
AWAIT second.publish(name: "e", data: "2")
AWAIT first.publish(name: "e", data: "3")
```

### Assertions
```pseudo
ASSERT clients_for(harness, "chat").length == 3
ASSERT Set(clients_for(harness, "chat")).size == 1
```

---

## RCP9b - New names go to the connected client with the lowest bound count

**Test ID**: `channel_pool/unit/RCP9b/balance-by-bound-count-0`

| Spec | Requirement |
|------|-------------|
| RCP9b | An unbound name is bound to the `CONNECTED` client with the lowest bound count |
| RCP9e | Ties may be broken by any means |

Six names over three connected clients must bind two names to each client, whatever the tie-break.

### Setup
```pseudo
harness = setup_pool(size: 3)
AWAIT harness.pool.open()
names = ["a", "b", "c", "d", "e", "f"]
handles = names.map(name => harness.pool.get(name))
```

### Test Steps
```pseudo
FOR handle IN handles:
  AWAIT handle.publish(name: "e", data: "d")
```

### Assertions
```pseudo
counts = [0, 0, 0]
FOR name IN names:
  counts[clients_for(harness, name)[0]] += 1
ASSERT counts == [2, 2, 2]
```

---

## RCP9b - A new name goes to a connected client while there is one

**Test ID**: `channel_pool/unit/RCP9b/prefer-connected-client-1`

**Spec requirement:** RCP9b — an unbound name is bound to a `CONNECTED` client when any client is `CONNECTED`,
even if a client that is not connected has a lower bound count.

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
# Client 1 has one name bound, client 0 none.
held = harness.pool.get("held")
disconnect_client(harness, 0)
AWAIT held.publish(name: "e", data: "d")
```

### Test Steps
```pseudo
AWAIT harness.pool.get("chat").publish(name: "e", data: "d")
```

### Assertions
```pseudo
ASSERT clients_for(harness, "held") == [1]
ASSERT clients_for(harness, "chat") == [1]
```

---

## RCP9b, RCP9f - A name moves to a connected client when its client is not connected

**Test ID**: `channel_pool/unit/RCP9f/move-off-disconnected-client-0`

| Spec | Requirement |
|------|-------------|
| RCP9b | A name bound to a client that is not `CONNECTED` is bound to a `CONNECTED` client |
| RCP9f | The pool releases the name's channel object from the client it moves from |

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
AWAIT channel.publish(name: "e", data: "1")
bound = clients_for(harness, "chat")[0]
other = 1 - bound
```

### Test Steps
```pseudo
disconnect_client(harness, bound)
AWAIT channel.publish(name: "e", data: "2")
```

### Assertions
```pseudo
ASSERT clients_for(harness, "chat") == [bound, other]
ASSERT has_channel(harness.clients[bound], "chat") == false
ASSERT has_channel(harness.clients[other], "chat") == true
```

---

## RCP9c, RCP9g - A bound name stays on its client, and is queued, when no client is connected

**Test ID**: `channel_pool/unit/RCP9c/keep-binding-none-connected-0`

| Spec | Requirement |
|------|-------------|
| RCP9c | With no client `CONNECTED`, a bound name stays on its client |
| RCP9g | The operation meets that client's connection state: queued while `DISCONNECTED` |

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
AWAIT channel.publish(name: "e", data: "1")
bound = clients_for(harness, "chat")[0]
disconnect_client(harness, 0)
disconnect_client(harness, 1)
```

### Test Steps
```pseudo
published = channel.publish(name: "e", data: "2")
process_pending_events()
sent_while_disconnected = clients_for(harness, "chat")

reconnect_client(harness, bound)
AWAIT published
```

### Assertions
```pseudo
ASSERT sent_while_disconnected == [bound]
ASSERT clients_for(harness, "chat") == [bound, bound]
```

---

## RCP9d - An unbound name goes to the client with the lowest bound count when no client is connected

**Test ID**: `channel_pool/unit/RCP9d/unbound-none-connected-0`

| Spec | Requirement |
|------|-------------|
| RCP9d | With no client `CONNECTED`, an unbound name is bound to the client with the lowest bound count among all clients |
| RCP9g | The operation is queued on that client while it is `DISCONNECTED` |

### Setup
```pseudo
harness = setup_pool(size: 2)
harness.refuse.add(0)
harness.refuse.add(1)
AWAIT harness.pool.open()
```

### Test Steps
```pseudo
published_a = harness.pool.get("a").publish(name: "e", data: "d")
published_b = harness.pool.get("b").publish(name: "e", data: "d")
process_pending_events()
sent_while_disconnected = harness.sent.length

reconnect_client(harness, 0)
reconnect_client(harness, 1)
AWAIT published_a
AWAIT published_b
```

### Assertions
```pseudo
ASSERT sent_while_disconnected == 0
ASSERT sorted(clients_for(harness, "a") + clients_for(harness, "b")) == [0, 1]
```

---

## RCP9g - An operation on a failed client fails as RealtimeChannel#publish does

**Test ID**: `channel_pool/unit/RCP9g/failed-client-fails-as-publish-0`

**Spec requirement:** RCP9g — the operation meets the client's connection state per RTL6c, so on a `FAILED`
connection it fails as `RealtimeChannel#publish` does in that state (RTL6c4).

RTL6c4 requires only that the publish fails, so the error is compared with the one a `RealtimeChannel` on the
same client gives, rather than with a fixed code.

### Setup
```pseudo
harness = setup_pool(size: 1, failedRetryTimeout: 60000)
AWAIT harness.pool.open()
fail_client(harness, 0)
```

### Test Steps
```pseudo
AWAIT harness.pool.get("chat").publish(name: "e", data: "d") FAILS WITH error
AWAIT harness.clients[0].channels.get("other").publish(name: "e", data: "d") FAILS WITH channel_error
```

### Assertions
```pseudo
ASSERT error.code == channel_error.code
ASSERT error.statusCode == channel_error.statusCode
ASSERT clients_for(harness, "chat") == []
```

---

## RCP9g - With queueMessages false, an operation is not queued

**Test ID**: `channel_pool/unit/RCP9g/queue-messages-false-1`

**Spec requirement:** RCP9g — the pool does not alter how the client handles the operation, so with
`queueMessages: false` (TO3g) an operation on a `DISCONNECTED` connection fails rather than being queued
(RTL6c4).

### Setup
```pseudo
harness = setup_pool(size: 1, queueMessages: false)
AWAIT harness.pool.open()
disconnect_client(harness, 0)
```

### Test Steps
```pseudo
AWAIT harness.pool.get("chat").publish(name: "e", data: "d") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT clients_for(harness, "chat") == []
```

The error is the one `RealtimeChannel#publish` gives in that state (RTL6c4), which this file does not pin down.

---

## RCP8b3 - getMessage does not depend on the connection state

**Test ID**: `channel_pool/unit/RCP8b3/get-message-without-connection-1`

**Spec requirement:** RCP8b3 — `getMessage` makes a REST request, so its outcome does not depend on the
resolved client's connection state.

### Setup
```pseudo
harness = setup_pool(size: 1, failedRetryTimeout: 60000)
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => req.respond_with(200, { "name": "reply", "data": "hello", "serial": "s1" })
)
install_mock(mock_http)
AWAIT harness.pool.open()
fail_client(harness, 0)
```

### Test Steps
```pseudo
message = AWAIT harness.pool.get("chat").getMessage("s1")
```

### Assertions
```pseudo
ASSERT message.serial == "s1"
```

---

## RCP10a, RCP10b, RCP10c - A failed client is reconnected after failedRetryTimeout

**Test ID**: `channel_pool/unit/RCP10a/reconnect-failed-client-0`

| Spec | Requirement |
|------|-------------|
| RCP10a | Each time a client's connection enters `FAILED`, the pool schedules a reconnect after `failedRetryTimeout` |
| RCP10b | A due reconnect calls `connect()` on a client that is still `FAILED` |
| RCP10c | The existing client is reconnected, not replaced |

The client fails again on its first reconnect, and is reconnected again.

### Setup
```pseudo
enable_fake_timers()
harness = setup_pool(size: 2, failedRetryTimeout: 1000)
AWAIT harness.pool.open()
fail_client(harness, 1)
attempts_when_failed = attempts_of(harness, 1)
```

### Test Steps
```pseudo
ADVANCE_TIME(999)
process_pending_events()
attempts_before_timeout = attempts_of(harness, 1)

ADVANCE_TIME(1)
poll_until(() => attempts_of(harness, 1) == attempts_when_failed + 1)
AWAIT_STATE harness.clients[1].connection.state == ConnectionState.failed

harness.reject.remove(1)
ADVANCE_TIME(1000)
AWAIT_STATE harness.clients[1].connection.state == ConnectionState.connected
```

### Assertions
```pseudo
ASSERT attempts_before_timeout == attempts_when_failed
ASSERT attempts_of(harness, 1) == attempts_when_failed + 2
ASSERT harness.clients.length == 2
```

---

## RCP10b - A due reconnect takes no action if the client is no longer failed

**Test ID**: `channel_pool/unit/RCP10b/reconnect-skipped-1`

**Spec requirement:** RCP10b — when a scheduled reconnect is due and the client's connection is no longer
`FAILED`, the pool takes no action.

The client fails, reconnects, and is then `DISCONNECTED` when the reconnect falls due. `connect()` on a
`DISCONNECTED` client makes an immediate attempt (RTN11c), so a pool that called it without checking the state
would add an attempt. A client left `CONNECTED` would not tell the two apart, since `connect()` is a no-op there
(RTN11e).

### Setup
```pseudo
enable_fake_timers()
harness = setup_pool(size: 1, failedRetryTimeout: 1000)
AWAIT harness.pool.open()
fail_client(harness, 0)
reconnect_client(harness, 0)
disconnect_client(harness, 0)
process_pending_events()
attempts = attempts_of(harness, 0)
ASSERT pending_reconnects(harness) == 1   # the reconnect scheduled when the client failed is still to come
```

### Test Steps
```pseudo
ADVANCE_TIME(1000)
process_pending_events()
```

### Assertions
```pseudo
ASSERT attempts_of(harness, 0) == attempts
ASSERT harness.clients[0].connection.state == ConnectionState.disconnected
```

`ADVANCE_TIME(1000)` stays well inside the client's own `disconnectedRetryTimeout`, so the client makes no
attempt of its own in that time.
