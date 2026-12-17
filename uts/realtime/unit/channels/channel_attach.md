# RealtimeChannel Attach Tests

Spec points: `RTL4`, `RTL4a`, `RTL4b`, `RTL4c`, `RTL4c1`, `RTL4f`, `RTL4g`, `RTL4h`, `RTL4i`, `RTL4j`, `RTL4k`, `RTL4l`, `RTL4m`, `RTL4m1`

## Test Type
Unit test with mocked WebSocket

## Mock WebSocket Infrastructure

See `uts/realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification.

---

## RTL4a - Attach when already attached is no-op

**Test ID**: `realtime/unit/RTL4a/already-attached-noop-0`

**Spec requirement:** If already ATTACHED nothing is done.

Tests that calling attach on an already-attached channel returns immediately.

### Setup
```pseudo
channel_name = "test-RTL4a-${random_id()}"
attach_message_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      attach_message_count++
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# First attach
AWAIT channel.attach()
ASSERT channel.state == ChannelState.attached
ASSERT attach_message_count == 1

# Second attach - should be no-op
AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
ASSERT attach_message_count == 1  # No additional ATTACH message sent
CLOSE_CLIENT(client)
```

---

## RTL4h - Attach while attaching waits for completion

**Test ID**: `realtime/unit/RTL4h/attach-while-attaching-0`

**Spec requirement:** If the channel is in a pending state ATTACHING, do the attach operation after the completion of the pending request.

Tests that calling attach while already attaching waits for the first attach to complete.

### Setup
```pseudo
channel_name = "test-RTL4h-${random_id()}"
attach_message_count = 0
attach_responses_sent = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      attach_message_count++
      # Delay response to allow second attach call
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Start first attach (don't await)
attach_future_1 = channel.attach()

# Wait for channel to enter attaching state
AWAIT_STATE channel.state == ChannelState.attaching

# Start second attach while first is pending
attach_future_2 = channel.attach()

# Now send the ATTACHED response
mock_ws.send_to_client(ProtocolMessage(
  action: ATTACHED,
  channel: channel_name
))

# Both should complete
AWAIT attach_future_1
AWAIT attach_future_2
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
ASSERT attach_message_count == 1  # Only one ATTACH message sent
CLOSE_CLIENT(client)
```

---

## RTL4h - Attach while detaching waits then attaches

**Test ID**: `realtime/unit/RTL4h/attach-while-detaching-1`

**Spec requirement:** If the channel is in a pending state DETACHING, do the attach operation after the completion of the pending request.

Tests that calling attach while detaching waits for detach to complete, then attaches.

> **Implementation note:** When attach is called while the channel is DETACHING,
> the detach future/promise may be settled as superseded in some implementations
> (since the intent has changed to attach). Other implementations resolve it when
> DETACHED arrives, before proceeding to attach. Both behaviors are acceptable;
> use `SETTLE(detach_future)` in place of `AWAIT detach_future`. The channel must
> still end ATTACHED.

> **Rationale for the no-ATTACH-while-detaching assertion:** If the ATTACH were
> sent while the DETACH is still pending, the server's DETACHED reply to the
> detach would arrive while the channel is ATTACHING and be mistaken for a
> server-initiated detach (RTL13b), moving the channel to SUSPENDED.

### Setup
```pseudo
channel_name = "test-RTL4h-detaching-${random_id()}"
messages_from_client = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    messages_from_client.append(msg)
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == DETACH:
      # Delay DETACHED response
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)

state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Attach first
AWAIT channel.attach()
ASSERT channel.state == ChannelState.attached

# Start detach (don't await)
detach_future = channel.detach()
AWAIT_STATE channel.state == ChannelState.detaching

# Start attach while detaching
attach_future = channel.attach()
# Let the client process pending events: any (incorrect) ATTACH would be sent by now
process_pending_events()

# No ATTACH is sent while the detach is pending: the only ATTACH so far
# is the initial one, and the channel is still detaching
attach_messages = filter(messages_from_client, (m) => m.action == ATTACH)
ASSERT length(attach_messages) == 1
ASSERT channel.state == ChannelState.detaching

# Send DETACHED response
mock_ws.send_to_client(ProtocolMessage(
  action: DETACHED,
  channel: channel_name
))

# Wait for detach to complete (it may be settled as superseded, see the
# implementation note above)
detach_error = SETTLE(detach_future)

# Now ATTACH should be sent and we wait for it
AWAIT attach_future
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
# Should have: ATTACH, DETACH, ATTACH
attach_messages = filter(messages_from_client, (m) => m.action == ATTACH)
ASSERT length(attach_messages) == 2
ASSERT map(state_changes, (c) => c.current) == [
  ChannelState.attaching, ChannelState.attached,
  ChannelState.detaching, ChannelState.detached,
  ChannelState.attaching, ChannelState.attached
]
ASSERT ChannelState.suspended NOT IN map(state_changes, (c) => c.current)
CLOSE_CLIENT(client)
```

---

## RTL4g - Attach from failed state proceeds with attach

**Test ID**: `realtime/unit/RTL4g/attach-from-failed-0`

**Spec requirement:** If the channel is in the FAILED state, the attach request proceeds with a channel attach described in RTL4b, RTL4i and RTL4c.

Tests that a channel in the FAILED state can be re-attached. errorReason clearing is verified as part of the RTL4c behavior (successful attach clears errorReason).

### Setup
```pseudo
channel_name = "test-RTL4g-${random_id()}"
attach_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      attach_count++
      IF attach_count == 1:
        # First attach fails
        mock_ws.send_to_client(ProtocolMessage(
          action: ERROR,
          channel: channel_name,
          error: ErrorInfo(code: 40160, message: "Denied")
        ))
      ELSE:
        # Second attach succeeds
        mock_ws.send_to_client(ProtocolMessage(
          action: ATTACHED,
          channel: channel_name
        ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# First attach fails
AWAIT channel.attach() FAILS WITH error
ASSERT channel.state == ChannelState.failed
ASSERT channel.errorReason IS NOT null

# Second attach from failed state
AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
# RTL4c: successful attach clears errorReason
ASSERT channel.errorReason IS null
CLOSE_CLIENT(client)
```

---

## RTL4c - Successful attach clears errorReason

**Test ID**: `realtime/unit/RTL4c/clears-error-reason-0`

**Spec requirement:** When the confirmation ATTACHED ProtocolMessage is received, the channel's errorReason is set to null.

Tests that errorReason is cleared on any successful attach, not just from the FAILED state. This test uses a SUSPENDED channel (which has errorReason set from a previous error) to verify the clearing applies to all successful attaches.

### Setup
```pseudo
channel_name = "test-RTL4c-error-clear-${random_id()}"

enable_fake_timers()

late mock_ws
mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: msg.channel
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  fallbackHosts: [],
  suspendedRetryTimeout: 2000
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

AWAIT channel.attach()
ASSERT channel.state == ChannelState.attached

# Simulate disconnect — push connection through to SUSPENDED
mock_ws.onConnectionAttempt = (conn) => conn.respond_with_refused()
mock_ws.active_connection.simulate_disconnect()

LOOP up to 30 times:
  ADVANCE_TIME(5000)
  IF client.connection.state == ConnectionState.suspended:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.suspended
ASSERT channel.state == ChannelState.suspended

# Channel should have errorReason set from the connection failure
ASSERT channel.errorReason IS NOT null

# Allow reconnection to succeed
mock_ws.onConnectionAttempt = (conn) => conn.respond_with_success(CONNECTED_MESSAGE)

LOOP up to 10 times:
  ADVANCE_TIME(2500)
  IF client.connection.state == ConnectionState.connected:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT_STATE channel.state == ChannelState.attached
```

### Assertions
```pseudo
# errorReason cleared by the successful attach (RTL4c)
ASSERT channel.state == ChannelState.attached
ASSERT channel.errorReason IS null
CLOSE_CLIENT(client)
```

---

## RTL4b - Attach fails when connection is closed

**Test ID**: `realtime/unit/RTL4b/fails-connection-closed-0`

**Spec requirement:** If the connection state is CLOSED, CLOSING, SUSPENDED or FAILED, the attach request results in an error.

Tests that attach fails when connection is in closed state.

### Setup
```pseudo
channel_name = "test-RTL4b-closed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE)
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Close the connection
AWAIT client.close()
ASSERT client.connection.state == ConnectionState.closed

# Try to attach
AWAIT channel.attach() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code IS NOT null
ASSERT channel.state != ChannelState.attached
CLOSE_CLIENT(client)
```

---

## RTL4b - Attach fails when connection is failed

**Test ID**: `realtime/unit/RTL4b/fails-connection-failed-1`

**Spec requirement:** If the connection state is FAILED, the attach request results in an error.

Tests that attach fails when connection is in failed state.

### Setup
```pseudo
channel_name = "test-RTL4b-failed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    conn.respond_with_success(CONNECTED_MESSAGE)
    # Server sends fatal error
    mock_ws.send_to_client_and_close(ProtocolMessage(
      action: ERROR,
      error: ErrorInfo(code: 80000, message: "Fatal error")
    ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.failed

# Try to attach
AWAIT channel.attach() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT channel.state != ChannelState.attached
CLOSE_CLIENT(client)
```

---

## RTL4b - Attach fails when connection is suspended

**Test ID**: `realtime/unit/RTL4b/fails-connection-suspended-2`

**Spec requirement:** If the connection state is SUSPENDED, the attach request results in an error.

Tests that attach fails when connection is in suspended state.

The connection becomes SUSPENDED once it has been DISCONNECTED for `connectionStateTtl` (RTN14e). Every connection attempt is refused, so no CONNECTED message, and no `connectionDetails`, ever reaches the client, and the TTL in force is the DF1a default of 120 s. The test advances fake time past it. (`channelRetryTimeout` governs the retry of a SUSPENDED channel, per RTL13b, and has no effect on the connection.)

### Setup
```pseudo
channel_name = "test-RTL4b-suspended-${random_id()}"

enable_fake_timers()

# Mock that refuses all connections to trigger suspended state
mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_refused()
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  disconnectedRetryTimeout: 1000
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()

# Advance time past the default connectionStateTtl (DF1a: 120 s)
# until the connection enters SUSPENDED
LOOP up to 15 times:
  ADVANCE_TIME(10000)
  IF client.connection.state == ConnectionState.suspended:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.suspended

# Try to attach
AWAIT channel.attach() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT channel.state != ChannelState.attached
CLOSE_CLIENT(client)
```

---

## RTL4i - Attach queued when connection is connecting

**Test ID**: `realtime/unit/RTL4i/queued-while-connecting-0`

**Spec requirement:** If the connection state is INITIALIZED, CONNECTING or DISCONNECTED, the channel should be put into the ATTACHING state.

Tests that attach transitions channel to attaching when connection is connecting.

### Setup
```pseudo
channel_name = "test-RTL4i-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    # Delay connection response
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Start connecting but don't complete
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connecting

# Start attach while connection is still connecting
attach_future = channel.attach()

# Channel should immediately enter attaching
AWAIT_STATE channel.state == ChannelState.attaching
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attaching
# Attach message not yet sent (connection not ready)
CLOSE_CLIENT(client)
```

---

## RTL4i - Attach completes when connection becomes connected

**Test ID**: `realtime/unit/RTL4i/completes-on-connected-1`

**Spec requirement:** Attach message will be sent once the connection becomes CONNECTED.

Tests that queued attach completes when connection is established.

### Setup
```pseudo
channel_name = "test-RTL4i-connected-${random_id()}"
attach_message_received = false

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    # Delay connection response
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      attach_message_received = true
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Start connecting
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connecting

# Start attach while connecting
attach_future = channel.attach()
AWAIT_STATE channel.state == ChannelState.attaching
ASSERT attach_message_received == false

# Complete connection
pending_conn = AWAIT mock_ws.await_connection_attempt()
pending_conn.respond_with_success(CONNECTED_MESSAGE)

# Wait for attach to complete
AWAIT attach_future
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached
ASSERT attach_message_received == true
CLOSE_CLIENT(client)
```

---

## RTL4c - Attach sends ATTACH message and transitions to attaching

**Test ID**: `realtime/unit/RTL4c/sends-attach-message-1`

**Spec requirement:** An ATTACH ProtocolMessage is sent to the server, the state transitions to ATTACHING.

Tests the normal attach flow.

### Setup
```pseudo
channel_name = "test-RTL4c-${random_id()}"
captured_attach_message = null

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_message = msg
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

state_during_attach = null
channel.on(ChannelEvent.attaching).listen((change) => {
  state_during_attach = channel.state
})

AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT state_during_attach == ChannelState.attaching
ASSERT channel.state == ChannelState.attached
ASSERT captured_attach_message IS NOT null
ASSERT captured_attach_message.action == ATTACH
ASSERT captured_attach_message.channel == channel_name
CLOSE_CLIENT(client)
```

---

## RTL4c1 - ATTACH message includes channelSerial when available

**Test ID**: `realtime/unit/RTL4c1/includes-channel-serial-0`

**Spec requirement:** The ATTACH ProtocolMessage channelSerial field must be set to the RTL15b channelSerial. If the RTL15b channelSerial is not set, the field may be set to null or omitted.

Tests that channelSerial is included in ATTACH message when available. Uses setOptions (RTL16a) to trigger a reattach without going through DETACHED state, since RTL15b2 clears channelSerial on DETACHED.

### Setup
```pseudo
channel_name = "test-RTL4c1-${random_id()}"
captured_attach_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_messages.append(msg)
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        channelSerial: "serial-from-server-1"
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# First attach - no channelSerial yet
AWAIT channel.attach()

# Trigger reattach via setOptions (RTL16a) — does NOT go through DETACHED,
# so channelSerial is preserved (RTL15b2 only clears on DETACHED/FAILED)
AWAIT channel.setOptions(ChannelOptions(modes: [subscribe]))
```

### Assertions
```pseudo
ASSERT length(captured_attach_messages) == 2
# First attach has no channelSerial (or null)
ASSERT captured_attach_messages[0].channelSerial IS null OR captured_attach_messages[0].channelSerial IS NOT SET
# Second attach (reattach via setOptions) includes channelSerial
ASSERT captured_attach_messages[1].channelSerial == "serial-from-server-1"
CLOSE_CLIENT(client)
```

---

## RTL4f - Attach times out and transitions to suspended

**Test ID**: `realtime/unit/RTL4f/timeout-to-suspended-0`

**Spec requirement:** If an ATTACHED ProtocolMessage is not received within realtimeRequestTimeout, the attach request should be treated as though it has failed and the channel should transition to the SUSPENDED state.

Tests attach timeout behavior.

### Setup
```pseudo
channel_name = "test-RTL4f-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # Don't respond - simulate timeout
  }
)
install_mock(mock_ws)

# Use short timeout for testing
client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  realtimeRequestTimeout: 100  # 100ms timeout for testing
))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
enable_fake_timers()

client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

attach_future = channel.attach()

# Advance time past timeout
ADVANCE_TIME(150)

AWAIT attach_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.suspended
ASSERT error IS NOT null
CLOSE_CLIENT(client)
```

---

## RTL4k - ATTACH includes params from ChannelOptions

**Test ID**: `realtime/unit/RTL4k/includes-channel-params-0`

**Spec requirement:** If the user has specified a non-empty params object in the ChannelOptions, it must be included in a params field of the ATTACH ProtocolMessage.

Tests that channel params are included in ATTACH message.

### Setup
```pseudo
channel_name = "test-RTL4k-${random_id()}"
captured_attach_message = null

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_message = msg
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))

channel_options = RealtimeChannelOptions(
  params: {"rewind": "1", "delta": "vcdiff"}
)
channel = client.channels.get(channel_name, channel_options)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT captured_attach_message IS NOT null
ASSERT captured_attach_message.params IS NOT null
ASSERT captured_attach_message.params["rewind"] == "1"
ASSERT captured_attach_message.params["delta"] == "vcdiff"
CLOSE_CLIENT(client)
```

---

## RTL4l - ATTACH includes modes as flags

**Test ID**: `realtime/unit/RTL4l/modes-encoded-as-flags-0`

**Spec requirement:** If the user has specified a modes array in the ChannelOptions, it must be encoded as a bitfield and set as the flags field of the ATTACH ProtocolMessage.

Tests that channel modes are encoded in ATTACH flags.

### Setup
```pseudo
channel_name = "test-RTL4l-${random_id()}"
captured_attach_message = null

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_message = msg
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))

channel_options = RealtimeChannelOptions(
  modes: [ChannelMode.publish, ChannelMode.subscribe]
)
channel = client.channels.get(channel_name, channel_options)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT captured_attach_message IS NOT null
ASSERT captured_attach_message.flags IS NOT null
# Flags should include PUBLISH (131072, TR3r bit 17) and SUBSCRIBE (262144, TR3s bit 18) bits
ASSERT (captured_attach_message.flags AND 131072) != 0   # PUBLISH bit set
ASSERT (captured_attach_message.flags AND 262144) != 0  # SUBSCRIBE bit set
CLOSE_CLIENT(client)
```

---

## RTL4m - Channel modes populated from ATTACHED response

**Test ID**: `realtime/unit/RTL4m/modes-from-attached-0`

**Spec requirement:** On receipt of an ATTACHED, the client library should decode the flags into an array of ChannelModes and expose it as a read-only modes field. A flag with more than one ChannelMode name is decoded as the preferred one (RTL4m1).

Tests that modes are decoded from ATTACHED flags, with the TR3s/TR3u flag decoded as `MESSAGE_SUBSCRIBE` rather than `SUBSCRIBE`.

### Setup
```pseudo
channel_name = "test-RTL4m-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name,
        flags: 393216  # PUBLISH (131072, TR3r) + MESSAGE_SUBSCRIBE (262144, TR3u)
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT channel.modes IS NOT null
ASSERT ChannelMode.publish IN channel.modes
ASSERT ChannelMode.message_subscribe IN channel.modes
CLOSE_CLIENT(client)
```

---

## RTL4j - ATTACH_RESUME flag no longer set

**Test ID**: `realtime/unit/RTL4j/attach-resume-flag-not-set-0`

**Spec requirement:** As of specification version 6.1.0, RTL4j has been deleted: the server now makes the resumability decision, so the client need not set the (deprecated) ATTACH_RESUME flag (TR3f) on any ATTACH, including reattaches of a previously-attached channel.

Tests that the ATTACH_RESUME flag is set on neither a clean attach nor a reattach while attached.

### Setup
```pseudo
channel_name = "test-RTL4j-${random_id()}"
captured_attach_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_messages.append(msg)
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# First attach - clean attach
AWAIT channel.attach()

# Reattach while still attached (via setOptions) — not a clean attach
AWAIT channel.setOptions(params: {rewind: "1"})
```

### Assertions
```pseudo
ASSERT length(captured_attach_messages) == 2
# Neither ATTACH should have the ATTACH_RESUME flag set
ASSERT (captured_attach_messages[0].flags AND 32) == 0  # ATTACH_RESUME = 32
ASSERT (captured_attach_messages[1].flags AND 32) == 0  # ATTACH_RESUME = 32
CLOSE_CLIENT(client)
```
