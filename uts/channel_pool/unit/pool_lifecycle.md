# Realtime Channel Pool Lifecycle Tests

Spec points: `RCP3`, `RCP4a`, `RCP5`, `RCP6`, `RCP13`

## Test Type
Unit test with mocked WebSocket

## Mock WebSocket Infrastructure

See `realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification.

## Shared Helpers

See `channel_pool/helpers/pool_harness.md` for `setup_pool` and the harness functions. Tests that exercise the
public factory construct the pool with `createRealtimeChannelPool` and say so.

## Purpose

Tests creating a pool, validating its options, opening it, and closing it: when the pool creates its clients,
when `open()` succeeds or fails, and how `close()` waits for operations in flight.

---

## RCP13a - Default size is 4

**Test ID**: `channel_pool/unit/RCP13a/default-size-0`

**Spec requirement:** RCP13a — `size` defaults to 4.

Tests that a pool created without `size` creates 4 clients when opened.

### Setup
```pseudo
harness = setup_pool()
```

### Test Steps
```pseudo
AWAIT harness.pool.open()
```

### Assertions
```pseudo
ASSERT harness.clients.length == 4
```

---

## RCP13a1, RCP13b1 - Invalid options are rejected at construction

**Test ID**: `channel_pool/unit/RCP13a1/invalid-options-0`

| Spec | Requirement |
|------|-------------|
| RCP3c | Options are validated before the factory returns |
| RCP13a1 | `size` that is not a whole number of 1 or more raises 40003 / 400 |
| RCP13b1 | `failedRetryTimeout` that is not a finite number of 0 or more raises 40003 / 400 |

Tests that each invalid option value raises error 40003 when the pool is created.

### Test Steps and Assertions
```pseudo
cases = [
  RealtimeChannelPoolOptions(size: 0),
  RealtimeChannelPoolOptions(size: -1),
  RealtimeChannelPoolOptions(size: 1.5),
  RealtimeChannelPoolOptions(failedRetryTimeout: -1),
  RealtimeChannelPoolOptions(failedRetryTimeout: NaN),
  RealtimeChannelPoolOptions(failedRetryTimeout: Infinity)
]

FOR options IN cases:
  createRealtimeChannelPool(ClientOptions(key: "appId.keyId:keySecret"), options) FAILS WITH error
  ASSERT error.code == 40003
  ASSERT error.statusCode == 400
```

A row whose value cannot be expressed in the SDK's type for that option (for example `1.5` for an integer
`size`, or `NaN` where the duration type has no such value) is not applicable to that SDK.

---

## RCP3d - Creating the pool opens no connection

**Test ID**: `channel_pool/unit/RCP3d/no-connection-before-open-0`

**Spec requirement:** RCP3d — creating the pool must not create a pool client or open a connection.

Tests that no client is created, and no connection attempted, until `open()` is called.

### Setup
```pseudo
harness = setup_pool(size: 2)
```

### Test Steps
```pseudo
process_pending_events()
```

### Assertions
```pseudo
ASSERT harness.clients.length == 0
ASSERT harness.attempts.length == 0
```

---

## RCP5c, RCP5g - open creates and connects every client

**Test ID**: `channel_pool/unit/RCP5c/open-connects-every-client-0`

| Spec | Requirement |
|------|-------------|
| RCP5c | `open` creates `size` clients and connects each |
| RCP5d | `open` waits for each client's first attempt to have an outcome |
| RCP5g | `open` succeeds when no client failed |

Tests that `open()` creates `size` clients, with indexes 0 to `size - 1`, and resolves once they are connected.

### Setup
```pseudo
harness = setup_pool(size: 3)
```

### Test Steps
```pseudo
AWAIT harness.pool.open()
```

### Assertions
```pseudo
ASSERT harness.clients.length == 3
ASSERT harness.clients.map(c => c.connection.state) == [connected, connected, connected]
ASSERT sorted(harness.attempts) == [0, 1, 2]
```

---

## RCP5a - A second open returns the outcome of the first

**Test ID**: `channel_pool/unit/RCP5a/open-idempotent-0`

**Spec requirement:** RCP5a — a second call to `open` returns the outcome of the first, the same promise or
future where the SDK returns one, and takes no other action.

### Setup
```pseudo
harness = setup_pool(size: 2)
```

### Test Steps
```pseudo
first = harness.pool.open()
second = harness.pool.open()
AWAIT first
AWAIT second
```

### Assertions
```pseudo
ASSERT second IS SAME AS first   # where open returns a promise or future
ASSERT harness.clients.length == 2
ASSERT harness.attempts.length == 2
```

---

## RCP5g - open succeeds while a client cannot connect yet

**Test ID**: `channel_pool/unit/RCP5g/open-with-disconnected-client-0`

**Spec requirement:** RCP5g — a client whose opening outcome is `DISCONNECTED` or `SUSPENDED` does not
prevent `open` from succeeding, and keeps retrying by itself.

### Setup
```pseudo
harness = setup_pool(size: 2)
harness.refuse.add(1)
```

### Test Steps
```pseudo
AWAIT harness.pool.open()
```

### Assertions
```pseudo
ASSERT harness.clients[0].connection.state == ConnectionState.connected
ASSERT harness.clients[1].connection.state == ConnectionState.disconnected
```

---

## RCP5f - open fails with a failed client's errorReason and closes the pool

**Test ID**: `channel_pool/unit/RCP5f/open-fails-on-failed-client-0`

| Spec | Requirement |
|------|-------------|
| RCP5f | If any client's opening outcome is `FAILED`, the pool closes itself, then `open` fails with that client's `errorReason` |
| RCP8c3 | An operation on a closed pool fails with 80017 |

### Setup
```pseudo
harness = setup_pool(size: 2)
harness.reject.add(1)
```

### Test Steps
```pseudo
AWAIT harness.pool.open() FAILS WITH error
AWAIT harness.pool.get("chat").publish(name: "e", data: "d") FAILS WITH publish_error
```

### Assertions
```pseudo
ASSERT error.code == 40101
ASSERT error.statusCode == 401
ASSERT harness.clients[0].connection.state == ConnectionState.closed
ASSERT publish_error.code == 80017
```

---

## RCP5f - open fails with the errorReason of the lowest-indexed failed client

**Test ID**: `channel_pool/unit/RCP5f/lowest-index-error-1`

**Spec requirement:** RCP5f — when several clients' opening outcome is `FAILED`, `open` fails with the
`Connection#errorReason` of the lowest-indexed one.

Tests that the error comes from client 1, not client 2, whatever order the failures arrive in.

### Setup
```pseudo
harness = setup_pool(size: 3)
harness.hold.add(1)
harness.hold.add(2)
```

### Test Steps
```pseudo
opening = harness.pool.open()
poll_until(() => 1 IN harness.held AND 2 IN harness.held)

# Client 2 fails first, with a different code from client 1.
harness.held[2].respond_with_error(ProtocolMessage(action: ERROR,
  error: ErrorInfo(code: 40102, statusCode: 401, message: "Incompatible credentials")))
harness.held[1].respond_with_error(ProtocolMessage(action: ERROR, error: FATAL_ERROR))

AWAIT opening FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40101
```

---

## RCP5e - close while opening makes open fail with 80017

**Test ID**: `channel_pool/unit/RCP5e/close-while-opening-0`

| Spec | Requirement |
|------|-------------|
| RCP5e | If `close` was called while the pool was `OPENING`, `open` fails with 80017 / 400 |
| RCP6g | `close` may be called while the pool is `OPENING` |

### Setup
```pseudo
harness = setup_pool(size: 1)
harness.hold.add(0)
```

### Test Steps
```pseudo
opening = harness.pool.open()
poll_until(() => 0 IN harness.held)

AWAIT harness.pool.close()
AWAIT opening FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 80017
ASSERT error.statusCode == 400
ASSERT harness.clients[0].connection.state == ConnectionState.closed
```

---

## RCP5b, RCP6g - A closed pool cannot be reopened

**Test ID**: `channel_pool/unit/RCP5b/no-reopen-0`

| Spec | Requirement |
|------|-------------|
| RCP6g | `close` on an `INITIALIZED` pool succeeds, with no clients to close |
| RCP5b | `open` on a `CLOSING` or `CLOSED` pool fails with 80017 / 400 and takes no other action |

### Setup
```pseudo
harness = setup_pool(size: 1)
```

### Test Steps
```pseudo
AWAIT harness.pool.close()
AWAIT harness.pool.open() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 80017
ASSERT error.statusCode == 400
ASSERT harness.clients.length == 0
ASSERT harness.attempts.length == 0
```

---

## RCP5h - A client that fails while the pool is opening is reconnected once it opens

**Test ID**: `channel_pool/unit/RCP5h/failed-during-opening-reconnected-0`

| Spec | Requirement |
|------|-------------|
| RCP5h | On entering `OPEN`, the pool schedules a reconnect for every client that is then `FAILED` |
| RCP10b | A due reconnect calls `connect()` on a client that is still `FAILED` |

Client 0 connects, then fails while client 1's first attempt is still pending. Client 0's opening outcome is
`CONNECTED`, so `open` succeeds, and the pool must then reconnect client 0 after `failedRetryTimeout`.

### Setup
```pseudo
enable_fake_timers()
harness = setup_pool(size: 2, failedRetryTimeout: 1000)
harness.hold.add(1)
```

### Test Steps
```pseudo
opening = harness.pool.open()
AWAIT_STATE harness.clients[0].connection.state == ConnectionState.connected
poll_until(() => 1 IN harness.held)

fail_client(harness, 0)
harness.reject.remove(0)
release_held(harness, 1)
AWAIT opening

attempts_when_open = attempts_of(harness, 0)
ADVANCE_TIME(1000)
AWAIT_STATE harness.clients[0].connection.state == ConnectionState.connected
```

### Assertions
```pseudo
ASSERT attempts_of(harness, 0) == attempts_when_open + 1
```

---

## RCP6d, RCP6e, RCP6f - close waits for operations in flight, then closes every client

**Test ID**: `channel_pool/unit/RCP6d/close-waits-for-in-flight-0`

| Spec | Requirement |
|------|-------------|
| RCP6d | The pool waits for every operation in flight before closing any client |
| RCP6e | The pool then closes every client and waits for each to be `CLOSED` or `FAILED` |
| RCP6f | The pool transitions to `CLOSED` and `close` succeeds |

### Setup
```pseudo
harness = setup_pool(size: 2)
AWAIT harness.pool.open()
harness.hold_acks = true
```

### Test Steps
```pseudo
published = harness.pool.get("chat").publish(name: "e", data: "d")
poll_until(() => clients_for(harness, "chat").length == 1)

closed = false
closing = harness.pool.close().then(() => closed = true)
process_pending_events()
```

### Assertions
```pseudo
ASSERT closed == false
ASSERT harness.clients.map(c => c.connection.state) == [connected, connected]
```

### Test Steps (continued)
```pseudo
release_acks(harness)
AWAIT published
AWAIT closing
```

### Assertions (continued)
```pseudo
ASSERT harness.clients.map(c => c.connection.state) == [closed, closed]
```

---

## RCP6b - Operations called once close has been called fail with 80017

**Test ID**: `channel_pool/unit/RCP6b/operation-after-close-0`

| Spec | Requirement |
|------|-------------|
| RCP6b | The pool is `CLOSING` before `close` first yields |
| RCP8c3 | An operation on a `CLOSING` or `CLOSED` pool fails with 80017 / 400 |

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
```

### Test Steps
```pseudo
closing = harness.pool.close()
AWAIT channel.publish(name: "e", data: "d") FAILS WITH error
AWAIT closing
```

### Assertions
```pseudo
ASSERT error.code == 80017
ASSERT error.statusCode == 400
ASSERT clients_for(harness, "chat") == []
```

---

## RCP6a - A second close returns the outcome of the first

**Test ID**: `channel_pool/unit/RCP6a/close-idempotent-0`

**Spec requirement:** RCP6a — a second call to `close` returns the outcome of the first, the same promise or
future where the SDK returns one, and takes no other action.

### Setup
```pseudo
harness = setup_pool(size: 1)
AWAIT harness.pool.open()
```

### Test Steps
```pseudo
first = harness.pool.close()
second = harness.pool.close()
AWAIT first
AWAIT second
```

### Assertions
```pseudo
ASSERT second IS SAME AS first   # where close returns a promise or future
ASSERT harness.clients[0].connection.state == ConnectionState.closed
```

---

## RCP6c - close cancels scheduled reconnects

**Test ID**: `channel_pool/unit/RCP6c/close-cancels-reconnect-0`

| Spec | Requirement |
|------|-------------|
| RCP6c | The pool cancels every reconnect it has scheduled, and schedules no more |
| RCP10b | A due reconnect takes no action once the pool is not `OPEN` |

A reconnect left scheduled after `close` would take no action when it fell due (RCP10b), so the attempt count
alone cannot show that it was cancelled. The test also checks the pool's scheduled reconnects directly, with
`pending_reconnects` (see `pool_harness.md`).

### Setup
```pseudo
enable_fake_timers()
harness = setup_pool(size: 1, failedRetryTimeout: 1000)
AWAIT harness.pool.open()
fail_client(harness, 0)
```

### Test Steps
```pseudo
pending_before_close = pending_reconnects(harness)
attempts = harness.attempts.length
AWAIT harness.pool.close()
pending_after_close = pending_reconnects(harness)
ADVANCE_TIME(5000)
process_pending_events()
```

### Assertions
```pseudo
ASSERT pending_before_close == 1
ASSERT pending_after_close == 0
ASSERT harness.attempts.length == attempts
```

---

## RCP4a - get, open and close are bound to the pool

**Test ID**: `channel_pool/unit/RCP4a/methods-bound-0`

**Spec requirement:** RCP4a — in languages where a method referenced without its receiver loses that
receiver, `get`, `open` and `close` are bound to the pool.

Not applicable to SDKs in languages where a method reference keeps its receiver.

### Setup
```pseudo
harness = setup_pool(size: 1)
{ get, open, close } = harness.pool   # detach the methods from the pool
```

### Test Steps
```pseudo
AWAIT open()
AWAIT get("chat").publish(name: "e", data: "d")
AWAIT close()
```

### Assertions
```pseudo
ASSERT clients_for(harness, "chat") == [0]
ASSERT harness.clients[0].connection.state == ConnectionState.closed
```

---

## RCP3, RCP5c1 - The public factory creates its clients as standalone clients

**Test ID**: `channel_pool/unit/RCP5c1/clients-as-standalone-0`

| Spec | Requirement |
|------|-------------|
| RCP3a | The factory takes the client options for every pool client |
| RCP3e | The factory does not modify the options it is passed |
| RCP5c1 | Each pool client is created from those options as a standalone `RealtimeClient` would be, so it declares the same agent |

This test uses the public factory, `createRealtimeChannelPool`, rather than the harness.

### Setup
```pseudo
urls = []
mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    urls.append(conn.url)
    conn.respond_with_success(ProtocolMessage(action: CONNECTED, connectionId: "c", connectionDetails: ConnectionDetails(connectionKey: "k")))
  }
)
install_mock(mock_ws)

options = ClientOptions(key: "appId.keyId:keySecret", useBinaryProtocol: false, autoConnect: false)
options_before = copy(options)
```

### Test Steps
```pseudo
standalone = Realtime(options: options)   # the SDK's standalone realtime client, from the same options
standalone.connect()
AWAIT_STATE standalone.connection.state == ConnectionState.connected
standalone_agent = urls[0].query["agent"]
standalone.close()

pool = createRealtimeChannelPool(options, RealtimeChannelPoolOptions(size: 2))
AWAIT pool.open()
AWAIT pool.close()
```

### Assertions
```pseudo
ASSERT urls.length == 3
ASSERT urls[1].query["agent"] == standalone_agent
ASSERT urls[2].query["agent"] == standalone_agent
ASSERT options == options_before
```

The standalone client is whatever the SDK's pool-providing package offers for creating a realtime client: the
`RealtimeClient` constructor, or a factory such as `createRealtimeClient` where the package declares a client side.
