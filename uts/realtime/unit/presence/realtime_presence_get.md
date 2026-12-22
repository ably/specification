# RealtimePresence Get Tests

Spec points: `RTP11`, `RTP11a`, `RTP11b`, `RTP11c`, `RTP11c1`, `RTP11c2`, `RTP11c3`, `RTP11d`, `RTP11g`, `RTP11g1`, `RTP11g2`

## Test Type
Unit test — mock WebSocket required.

## Purpose

Tests the `RealtimePresence#get` function which returns the list of current members
on the channel from the local PresenceMap. By default it waits for the SYNC to complete
before returning. It supports filtering by clientId and connectionId, and has specific
error behaviour for SUSPENDED channels.

---

## RTP11a - get returns current members (single-message sync)

**Test ID**: `realtime/unit/RTP11a/get-returns-members-single-sync-0`

**Spec requirement:** Returns the list of current members on the channel. By default,
will wait for the SYNC to be completed.

This test uses a single-message sync: the ATTACHED has HAS_PRESENCE, but the SYNC
message is not sent immediately. The get() call must wait until the sync arrives
and completes.

### Setup
```pseudo
channel_name = "test-RTP11a-single-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(
    ProtocolMessage(action: CONNECTED, connectionId: "conn-1")
  ),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # Send ATTACHED with HAS_PRESENCE but do NOT send SYNC yet
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Start get() — sync has not arrived yet, so this must wait
get_future = channel.presence.get()

# Verify the get has not resolved yet (sync still pending)
ASSERT get_future IS NOT complete

# Now send a single-message SYNC (channelSerial with empty cursor = complete)
mock_ws.send_to_client(ProtocolMessage(
  action: SYNC,
  channel: channel_name,
  channelSerial: "seq1:",
  presence: [
    PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100, data: "a"),
    PresenceMessage(action: PRESENT, clientId: "bob", connectionId: "c2", id: "c2:0:0", timestamp: 100, data: "b")
  ]
))

members = AWAIT get_future
```

### Assertions
```pseudo
ASSERT members.length == 2
client_ids = members.map(m => m.clientId).sort()
ASSERT client_ids == ["alice", "bob"]

CLOSE_CLIENT(client)
```

---

## RTP11a, RTP11c1 - get waits for multi-message sync

**Test ID**: `realtime/unit/RTP11a/get-waits-for-multi-sync-1`

**Spec requirement:** When waitForSync is true (default), the method will wait until
SYNC is complete before returning a list of members. A multi-message sync has a
non-empty cursor in the first message and an empty cursor in the final message.

### Setup
```pseudo
channel_name = "test-RTP11c1-multi-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(
    ProtocolMessage(action: CONNECTED, connectionId: "conn-1")
  ),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # Send ATTACHED with HAS_PRESENCE but do NOT send SYNC yet
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Start get() — sync has not arrived yet
get_future = channel.presence.get()

# Verify the get has not resolved yet
ASSERT get_future IS NOT complete

# Send first SYNC message (non-empty cursor = more to come)
mock_ws.send_to_client(ProtocolMessage(
  action: SYNC,
  channel: channel_name,
  channelSerial: "seq1:cursor1",
  presence: [
    PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100)
  ]
))

# get() should still be waiting — sync not complete
ASSERT get_future IS NOT complete

# Send final SYNC message (empty cursor = sync complete)
mock_ws.send_to_client(ProtocolMessage(
  action: SYNC,
  channel: channel_name,
  channelSerial: "seq1:",
  presence: [
    PresenceMessage(action: PRESENT, clientId: "bob", connectionId: "c2", id: "c2:0:0", timestamp: 100)
  ]
))

members = AWAIT get_future
```

### Assertions
```pseudo
# Both alice (from first SYNC message) and bob (from second) are present
ASSERT members.length == 2
client_ids = members.map(m => m.clientId).sort()
ASSERT client_ids == ["alice", "bob"]

CLOSE_CLIENT(client)
```

---

## RTP11c1 - get with waitForSync=false returns immediately

**Test ID**: `realtime/unit/RTP11c1/get-no-wait-returns-immediately-0`

**Spec requirement:** When waitForSync is false, the known set of presence members is
returned immediately, which may be incomplete if the SYNC is not finished.

### Setup
```pseudo
channel_name = "test-RTP11c1-nowait-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(
    ProtocolMessage(action: CONNECTED, connectionId: "conn-1")
  ),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      # Start SYNC but don't complete it (cursor is non-empty)
      mock_ws.send_to_client(ProtocolMessage(
        action: SYNC,
        channel: channel_name,
        channelSerial: "seq1:cursor1",
        presence: [
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100)
        ]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Sync is in progress but we don't wait
members = AWAIT channel.presence.get(waitForSync: false)
```

### Assertions
```pseudo
# Returns what's available so far (may be incomplete)
ASSERT members.length == 1
ASSERT members[0].clientId == "alice"

CLOSE_CLIENT(client)
```

---

## RTP11c2 - get filtered by clientId

**Test ID**: `realtime/unit/RTP11c2/get-filtered-by-clientid-0`

**Spec requirement:** clientId param filters members by the provided clientId.

### Setup
```pseudo
channel_name = "test-RTP11c2-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      mock_ws.send_to_client(ProtocolMessage(
        action: SYNC,
        channel: channel_name,
        channelSerial: "seq1:",
        presence: [
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100),
          PresenceMessage(action: PRESENT, clientId: "bob", connectionId: "c2", id: "c2:0:0", timestamp: 100),
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c3", id: "c3:0:0", timestamp: 100)
        ]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

members = AWAIT channel.presence.get(clientId: "alice")
```

### Assertions
```pseudo
# Only alice entries returned (from two different connections)
ASSERT members.length == 2
ASSERT members.every(m => m.clientId == "alice")

CLOSE_CLIENT(client)
```

---

## RTP11c3 - get filtered by connectionId

**Test ID**: `realtime/unit/RTP11c3/get-filtered-by-connectionid-0`

**Spec requirement:** connectionId param filters members by the provided connectionId.

### Setup
```pseudo
channel_name = "test-RTP11c3-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      mock_ws.send_to_client(ProtocolMessage(
        action: SYNC,
        channel: channel_name,
        channelSerial: "seq1:",
        presence: [
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100),
          PresenceMessage(action: PRESENT, clientId: "bob", connectionId: "c2", id: "c2:0:0", timestamp: 100),
          PresenceMessage(action: PRESENT, clientId: "carol", connectionId: "c1", id: "c1:0:1", timestamp: 100)
        ]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

members = AWAIT channel.presence.get(connectionId: "c1")
```

### Assertions
```pseudo
# Only members from connection c1 (alice and carol)
ASSERT members.length == 2
ASSERT members.every(m => m.connectionId == "c1")

CLOSE_CLIENT(client)
```

---

## RTP11b - get implicitly attaches channel

**Test ID**: `realtime/unit/RTP11b/get-implicitly-attaches-0`

**Spec requirement:** Implicitly attaches the RealtimeChannel if the channel is in the
INITIALIZED state. If the channel enters DETACHED or FAILED before the operation
succeeds, error.

### Setup
```pseudo
channel_name = "test-RTP11b-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

ASSERT channel.state == ChannelState.initialized

members = AWAIT channel.presence.get(waitForSync: false)
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
ASSERT members IS NOT null

CLOSE_CLIENT(client)
```

---

## RTP11d - get on SUSPENDED channel errors by default

**Test ID**: `realtime/unit/RTP11d/get-suspended-errors-default-0`

> **Reaching SUSPENDED state:** To transition a channel to SUSPENDED, the connection
> must first reach SUSPENDED state (by exhausting all reconnection attempts within
> `connectionStateTtl`). RTL3c then transitions ATTACHED channels to SUSPENDED.
> This requires:
> 1. The mock connectionDetails must include explicit `connectionStateTtl` (e.g., 5000ms)
> 2. ClientOptions should set `disconnectedRetryTimeout` to a small value (e.g., 500ms)
> 3. After disconnecting, refuse all reconnection attempts
> 4. Advance fake timers past `connectionStateTtl` to trigger SUSPENDED
> 5. Some SDKs perform a connectivity check (RTN17j) that may need an HTTP mock

**Spec requirement:** If the RealtimeChannel is SUSPENDED, get will by default (or if
waitForSync is true) result in an error with code 91005. If waitForSync is false,
it returns the members currently stored in the PresenceMap.

### Setup
```pseudo
channel_name = "test-RTP11d-${random_id()}"

enable_fake_timers()

connection_attempt_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_attempt_count++
    IF connection_attempt_count == 1:
      conn.respond_with_success(
        ProtocolMessage(action: CONNECTED, connectionId: "conn-1",
          connectionDetails: ConnectionDetails(connectionStateTtl: 5000))
      )
    ELSE:
      # Refuse all reconnection attempts so the connection enters SUSPENDED
      conn.respond_with_refused()
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      # Deliver a member via SYNC
      mock_ws.send_to_client(ProtocolMessage(
        action: SYNC,
        channel: channel_name,
        channelSerial: "seq1:",
        presence: [
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100)
        ]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "fake.key:secret",
  autoConnect: false,
  disconnectedRetryTimeout: 500
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Simulate channel becoming SUSPENDED. The transport drop leaves the connection
# DISCONNECTED; the channel becomes SUSPENDED once the connection does (RTL3c),
# after connectionStateTtl (RTN14e)
mock_ws.active_connection.simulate_disconnect()

LOOP up to 15 times:
  ADVANCE_TIME(2000)
  IF client.connection.state == ConnectionState.suspended:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.suspended
AWAIT_STATE channel.state == ChannelState.suspended

# Default get (waitForSync=true) should error
AWAIT channel.presence.get() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code == 91005

CLOSE_CLIENT(client)
```

---

## RTP11d - get on SUSPENDED channel with waitForSync=false returns members

**Test ID**: `realtime/unit/RTP11d/get-suspended-no-wait-returns-1`

**Spec requirement:** If waitForSync is false on a SUSPENDED channel, return the
members currently in the PresenceMap.

### Setup
```pseudo
channel_name = "test-RTP11d-nowait-${random_id()}"

enable_fake_timers()

connection_attempt_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_attempt_count++
    IF connection_attempt_count == 1:
      conn.respond_with_success(
        ProtocolMessage(action: CONNECTED, connectionId: "conn-1",
          connectionDetails: ConnectionDetails(connectionStateTtl: 5000))
      )
    ELSE:
      # Refuse all reconnection attempts so the connection enters SUSPENDED
      conn.respond_with_refused()
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      mock_ws.send_to_client(ProtocolMessage(
        action: SYNC,
        channel: channel_name,
        channelSerial: "seq1:",
        presence: [
          PresenceMessage(action: PRESENT, clientId: "alice", connectionId: "c1", id: "c1:0:0", timestamp: 100)
        ]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "fake.key:secret",
  autoConnect: false,
  disconnectedRetryTimeout: 500
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Simulate channel becoming SUSPENDED. The transport drop leaves the connection
# DISCONNECTED; the channel becomes SUSPENDED once the connection does (RTL3c),
# after connectionStateTtl (RTN14e)
mock_ws.active_connection.simulate_disconnect()

LOOP up to 15 times:
  ADVANCE_TIME(2000)
  IF client.connection.state == ConnectionState.suspended:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.suspended
AWAIT_STATE channel.state == ChannelState.suspended

# waitForSync=false returns what's in the PresenceMap
members = AWAIT channel.presence.get(waitForSync: false)
```

### Assertions
```pseudo
ASSERT members.length == 1
ASSERT members[0].clientId == "alice"

CLOSE_CLIENT(client)
```

---

## RTP11g2 - get fails when channel becomes FAILED before the sync wait begins

**Test ID**: `realtime/unit/RTP11g2/get-channel-failed-before-wait-0`

**Spec requirement:** While get waits for the SYNC to complete, if the channel is in, or enters,
the DETACHED or FAILED state, get must fail with code 90001. The channel state must be checked
when the wait begins, since the channel may change state after the RTP11e attach completes.

The mock delivers ATTACHED (with HAS_PRESENCE) and a channel ERROR back to back, in the same
handler, so that the channel may already be FAILED by the time the implicit attach performed by
`get` completes and `get` begins waiting for the SYNC. An implementation that only reacts to
state changes occurring after the wait begins would wait indefinitely.

### Setup
```pseudo
channel_name = "test-RTP11g2-failed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(
    ProtocolMessage(action: CONNECTED, connectionId: "conn-1")
  ),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
      # No SYNC; the channel fails straight away
      mock_ws.send_to_client(ProtocolMessage(
        action: ERROR,
        channel: channel_name,
        error: ErrorInfo(code: 40160, statusCode: 401, message: "Not permitted")
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# get() implicitly attaches (RTP11e), then waits for the SYNC (RTP11c1)
AWAIT channel.presence.get() FAILS WITH error
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.failed

# The essential requirement is that get() fails rather than waiting indefinitely.
# If the SDK processes the ERROR before the implicit attach completes, the attach
# itself fails and get() rejects with that error per RTP11e; otherwise the wait
# fails per RTP11g2.
IF error.code == 90001:
  ASSERT error.statusCode == 400
  ASSERT error.cause IS NOT null
  ASSERT error.cause.code == 40160
ELSE:
  ASSERT error.code == 40160

CLOSE_CLIENT(client)
```

---

## RTP11g2 - get fails when channel is detached while waiting for sync

**Test ID**: `realtime/unit/RTP11g2/get-channel-detached-during-wait-1`

**Spec requirement:** While get waits for the SYNC to complete, if the channel enters the
DETACHED state, get must stop waiting and fail with code 90001.

### Setup
```pseudo
channel_name = "test-RTP11g2-detached-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(
    ProtocolMessage(action: CONNECTED, connectionId: "conn-1")
  ),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # ATTACHED with HAS_PRESENCE, but the SYNC never arrives
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: HAS_PRESENCE
      ))
    ELSE IF msg.action == DETACH:
      mock_ws.send_to_client(ProtocolMessage(action: DETACHED, channel: channel_name))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "fake.key:secret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

get_future = channel.presence.get()
ASSERT get_future IS NOT complete

AWAIT channel.detach()

AWAIT get_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.detached
ASSERT error.code == 90001
ASSERT error.statusCode == 400

CLOSE_CLIENT(client)
```
