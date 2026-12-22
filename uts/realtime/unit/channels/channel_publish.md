# RealtimeChannel Publish Tests

Spec points: `RTL6`, `RTL6a`, `RTL6c`, `RTL6c1`, `RTL6c2`, `RTL6c4`, `RTL6c5`, `RTL6i`, `RTL6i1`, `RTL6i2`, `RTL6i3`, `RTL6j`, `RTN7d`, `RTN7e`, `RTN19a`, `RTN19a2`, `RTN19b`

## Test Type
Unit test with mocked WebSocket

## Mock WebSocket Infrastructure

See `uts/realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification.

---

## RTL6i1 - Publish single message by name and data

**Test ID**: `realtime/unit/RTL6i1/publish-name-and-data-0`

**Spec requirement:** When `name` and `data` (or a `Message`) is provided, a single `ProtocolMessage` containing one `Message` is published to Ably.

Tests that publishing with name and data sends a single MESSAGE ProtocolMessage with one message entry.

### Setup
```pseudo
channel_name = "test-RTL6i1-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

channel.publish(name: "greeting", data: "hello")
```

### Assertions
```pseudo
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].action == MESSAGE
ASSERT captured_messages[0].channel == channel_name
ASSERT length(captured_messages[0].messages) == 1
ASSERT captured_messages[0].messages[0].name == "greeting"
ASSERT captured_messages[0].messages[0].data == "hello"
CLOSE_CLIENT(client)
```

---

## RTL6i2 - Publish array of Message objects

**Test ID**: `realtime/unit/RTL6i2/publish-message-array-0`

**Spec requirement:** When an array of `Message` objects is provided, a single `ProtocolMessage` is used to publish all `Message` objects in the array.

Tests that publishing an array of messages sends them in a single ProtocolMessage.

### Setup
```pseudo
channel_name = "test-RTL6i2-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

channel.publish(messages: [
  Message(name: "event1", data: "data1"),
  Message(name: "event2", data: "data2"),
  Message(name: "event3", data: "data3")
])
```

### Assertions
```pseudo
ASSERT length(captured_messages) == 1  # Single ProtocolMessage
ASSERT length(captured_messages[0].messages) == 3
ASSERT captured_messages[0].messages[0].name == "event1"
ASSERT captured_messages[0].messages[1].name == "event2"
ASSERT captured_messages[0].messages[2].name == "event3"
CLOSE_CLIENT(client)
```

---

## RTL6i3 - Null fields omitted from JSON wire encoding

**Test ID**: `realtime/unit/RTL6i3/null-fields-json-0`

**Spec requirement:** Allows `name` and or `data` to be `null`. If any of the values are `null`, then key is not sent to Ably i.e. a payload with a `null` value for `data` would be sent as follows `{ "name": "click" }`.

Tests that when using the JSON protocol, null `name` or `data` fields are omitted from the encoded JSON representation on the wire (not sent as `"name": null`).

### Setup
```pseudo
channel_name = "test-RTL6i3-json-${random_id()}"
captured_frames = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  },
  onTextDataFrame: (text) => {
    decoded = JSON_DECODE(text)
    IF decoded["action"] == MESSAGE_ACTION_INT:
      captured_frames.append(decoded)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  useBinaryProtocol: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish with name only (null data)
channel.publish(name: "click", data: null)

# Publish with data only (null name)
channel.publish(name: null, data: "payload")

# Publish with both null
channel.publish(name: null, data: null)
```

### Assertions
```pseudo
ASSERT length(captured_frames) == 3

# First message: name present, data key absent
msg0 = captured_frames[0]["messages"][0]
ASSERT msg0["name"] == "click"
ASSERT "data" NOT IN msg0

# Second message: data present, name key absent
msg1 = captured_frames[1]["messages"][0]
ASSERT "name" NOT IN msg1
ASSERT msg1["data"] == "payload"

# Third message: both keys absent
msg2 = captured_frames[2]["messages"][0]
ASSERT "name" NOT IN msg2
ASSERT "data" NOT IN msg2
CLOSE_CLIENT(client)
```

---

## RTL6i3 - Null fields omitted from msgpack wire encoding

**Test ID**: `realtime/unit/RTL6i3/null-fields-msgpack-1`

**Spec requirement:** Allows `name` and or `data` to be `null`. If any of the values are `null`, then key is not sent to Ably.

Tests that when using the msgpack protocol, null `name` or `data` fields are omitted from the encoded msgpack representation on the wire.

### Setup
```pseudo
channel_name = "test-RTL6i3-msgpack-${random_id()}"
captured_frames = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
  },
  onBinaryDataFrame: (bytes) => {
    decoded = MSGPACK_DECODE(bytes)
    IF decoded["action"] == MESSAGE_ACTION_INT:
      captured_frames.append(decoded)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  useBinaryProtocol: true
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish with name only (null data)
channel.publish(name: "click", data: null)

# Publish with data only (null name)
channel.publish(name: null, data: "payload")

# Publish with both null
channel.publish(name: null, data: null)
```

### Assertions
```pseudo
ASSERT length(captured_frames) == 3

# First message: name present, data key absent
msg0 = captured_frames[0]["messages"][0]
ASSERT msg0["name"] == "click"
ASSERT "data" NOT IN msg0

# Second message: data present, name key absent
msg1 = captured_frames[1]["messages"][0]
ASSERT "name" NOT IN msg1
ASSERT msg1["data"] == "payload"

# Third message: both keys absent
msg2 = captured_frames[2]["messages"][0]
ASSERT "name" NOT IN msg2
ASSERT "data" NOT IN msg2
CLOSE_CLIENT(client)
```

---

## RTL6c1 - Publish immediately when CONNECTED and channel ATTACHED

**Test ID**: `realtime/unit/RTL6c1/publish-when-attached-0`

| Spec | Requirement |
|------|-------------|
| RTL6c1 | If the connection is `CONNECTED` and the channel is neither `SUSPENDED` nor `FAILED` then the messages are published immediately |

Tests that messages are sent immediately to the server when the connection is CONNECTED and the channel is ATTACHED.

### Setup
```pseudo
channel_name = "test-RTL6c1-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

ASSERT client.connection.state == ConnectionState.connected
ASSERT channel.state == ChannelState.attached

channel.publish(name: "test", data: "immediate")
```

### Assertions
```pseudo
# Message should have been sent immediately (synchronously captured by mock)
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].messages[0].name == "test"
ASSERT captured_messages[0].messages[0].data == "immediate"
CLOSE_CLIENT(client)
```

---

## RTL6c1 - Publish immediately when CONNECTED and channel ATTACHING

**Test ID**: `realtime/unit/RTL6c1/publish-when-attaching-1`

**Spec requirement:** If the connection is `CONNECTED` and the channel is neither `SUSPENDED` nor `FAILED` then the messages are published immediately.

Tests that messages are sent immediately even when the channel is in the ATTACHING state (which is neither SUSPENDED nor FAILED).

### Setup
```pseudo
channel_name = "test-RTL6c1-attaching-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # Don't respond — leave channel in ATTACHING
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Start attach but don't complete it — channel stays ATTACHING
attach_future = channel.attach()
AWAIT_STATE channel.state == ChannelState.attaching

channel.publish(name: "while-attaching", data: "data")
```

### Assertions
```pseudo
# Message should have been sent immediately (ATTACHING is neither SUSPENDED nor FAILED)
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].messages[0].name == "while-attaching"
CLOSE_CLIENT(client)
```

---

## RTL6c1 - Publish immediately when CONNECTED and channel INITIALIZED

**Test ID**: `realtime/unit/RTL6c1/publish-when-initialized-2`

**Spec requirement:** If the connection is `CONNECTED` and the channel is neither `SUSPENDED` nor `FAILED` then the messages are published immediately.

Tests that messages are sent immediately when the channel is in the INITIALIZED state (which is neither SUSPENDED nor FAILED).

### Setup
```pseudo
channel_name = "test-RTL6c1-init-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

ASSERT channel.state == ChannelState.initialized

channel.publish(name: "before-attach", data: "data")
```

### Assertions
```pseudo
# Message should have been sent immediately
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].messages[0].name == "before-attach"
CLOSE_CLIENT(client)
```

---

## RTL6c2 - Publish queued when connection is CONNECTING

**Test ID**: `realtime/unit/RTL6c2/queued-when-connecting-0`

| Spec | Requirement |
|------|-------------|
| RTL6c2 | If the connection is `INITIALIZED`, `CONNECTING` or `DISCONNECTED`; and the channel is neither `SUSPENDED` nor `FAILED`; and `ClientOptions#queueMessages` is `true`; then the message will be placed in a connection-wide message queue |

Tests that messages published while the connection is CONNECTING are queued and sent once the connection becomes CONNECTED.

### Setup
```pseudo
channel_name = "test-RTL6c2-connecting-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    # Don't respond yet — leave connection in CONNECTING
  },
  onMessageFromClient: (msg) => {
    IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connecting

# Publish while CONNECTING — should be queued
channel.publish(name: "queued", data: "waiting")

# Message should NOT have been sent yet
ASSERT length(captured_messages) == 0

# Complete the connection
pending_conn = AWAIT mock_ws.await_connection_attempt()
pending_conn.respond_with_success(CONNECTED_MESSAGE)
AWAIT_STATE client.connection.state == ConnectionState.connected
```

### Assertions
```pseudo
# Queued message should now have been sent
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].messages[0].name == "queued"
ASSERT captured_messages[0].messages[0].data == "waiting"
CLOSE_CLIENT(client)
```

---

## RTL6c2 - Publish queued when connection is DISCONNECTED

**Test ID**: `realtime/unit/RTL6c2/queued-when-disconnected-1`

**Spec requirement:** Messages are queued when connection is `DISCONNECTED` and `queueMessages` is true.

Tests that messages published while the connection is DISCONNECTED are queued and sent once the connection reconnects.

### Setup
```pseudo
channel_name = "test-RTL6c2-disconnected-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Simulate disconnect
mock_ws.active_connection.simulate_disconnect()

# Record state changes to verify DISCONNECTED was reached
state_changes = []
client.connection.on((change) => {
  state_changes.append(change.current)
})

AWAIT_STATE client.connection.state == ConnectionState.disconnected

# Publish while DISCONNECTED — should be queued
channel.publish(name: "during-disconnect", data: "queued")

# Message should NOT have been sent yet (no active connection)
message_count_before = length(captured_messages)
```

### Assertions
```pseudo
# After reconnection, the queued message should be sent
AWAIT_STATE client.connection.state == ConnectionState.connected

ASSERT length(captured_messages) > message_count_before
# Find the queued message in captured messages
queued = filter(captured_messages, (m) => m.messages[0].name == "during-disconnect")
ASSERT length(queued) == 1
CLOSE_CLIENT(client)
```

---

## RTL6c2 - Publish queued when connection is INITIALIZED

**Test ID**: `realtime/unit/RTL6c2/queued-when-initialized-2`

**Spec requirement:** Messages are queued when connection is `INITIALIZED` and `queueMessages` is true.

Tests that messages published before `connect()` is called are queued and sent once the connection becomes CONNECTED.

### Setup
```pseudo
channel_name = "test-RTL6c2-init-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
ASSERT client.connection.state == ConnectionState.initialized

# Publish before connecting — should be queued
channel.publish(name: "pre-connect", data: "early")

# Message should NOT have been sent
ASSERT length(captured_messages) == 0

# Now connect
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
```

### Assertions
```pseudo
# Queued message should now have been sent
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].messages[0].name == "pre-connect"
CLOSE_CLIENT(client)
```

---

## RTL6c4 - Publish fails when connection is SUSPENDED

**Test ID**: `realtime/unit/RTL6c4/fails-conn-suspended-0`

**Spec requirement:** In any other case the operation should result in an error.

Tests that publishing fails immediately when the connection is SUSPENDED.

Every connection attempt is refused, so no CONNECTED message, and no `connectionDetails`, ever reaches the client. The `connectionStateTtl` in force is therefore the DF1a default of 120 s (RTN14e). It is not a `ClientOptions` field, so the test advances fake time past it rather than setting it.

### Setup
```pseudo
channel_name = "test-RTL6c4-suspended-${random_id()}"

enable_fake_timers()

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_refused()
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  disconnectedRetryTimeout: 1000
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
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

# Publish should fail
channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTL6c4 - Publish fails when connection is CLOSED

**Test ID**: `realtime/unit/RTL6c4/fails-conn-closed-1`

**Spec requirement:** In any other case the operation should result in an error.

Tests that publishing fails when the connection is CLOSED.

### Setup
```pseudo
channel_name = "test-RTL6c4-closed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE)
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

AWAIT client.close()
ASSERT client.connection.state == ConnectionState.closed

channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTL6c4 - Publish fails when connection is FAILED

**Test ID**: `realtime/unit/RTL6c4/fails-conn-failed-2`

**Spec requirement:** In any other case the operation should result in an error.

Tests that publishing fails when the connection is FAILED.

### Setup
```pseudo
channel_name = "test-RTL6c4-failed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    conn.respond_with_error(
      ProtocolMessage(
        action: ERROR,
        error: ErrorInfo(code: 80000, message: "Fatal error")
      ),
      thenClose: true
    )
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.failed

channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTL6c4 - Publish fails when channel is SUSPENDED

**Test ID**: `realtime/unit/RTL6c4/fails-channel-suspended-3`

**Spec requirement:** If the channel is SUSPENDED, publish results in an error regardless of connection state.

Tests that publishing fails when the channel is in SUSPENDED state even though the connection is CONNECTED.

### Setup
```pseudo
channel_name = "test-RTL6c4-ch-suspended-${random_id()}"
captured_messages = []

enable_fake_timers()

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      # Don't respond on second attach — will timeout to SUSPENDED
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  realtimeRequestTimeout: 100
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Start attach — will timeout and channel enters SUSPENDED
attach_future = channel.attach()
ADVANCE_TIME(150)
AWAIT attach_future FAILS WITH attach_error

AWAIT_STATE channel.state == ChannelState.suspended

# Publish should fail because channel is SUSPENDED
channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT length(captured_messages) == 0  # No MESSAGE sent to server
CLOSE_CLIENT(client)
```

---

## RTL6c4 - Publish fails when channel is FAILED

**Test ID**: `realtime/unit/RTL6c4/fails-channel-failed-4`

**Spec requirement:** Publishing to a FAILED channel results in an error (RTL6c3/RTL6c4).

Tests that publishing fails when the channel is in FAILED state.

### Setup
```pseudo
channel_name = "test-RTL6c4-ch-failed-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ERROR,
        channel: channel_name,
        error: ErrorInfo(code: 40160, statusCode: 401, message: "Not permitted")
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Attach fails → channel enters FAILED
AWAIT channel.attach() FAILS WITH attach_error
ASSERT channel.state == ChannelState.failed

# Publish should fail because channel is FAILED
channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT length(captured_messages) == 0  # No MESSAGE sent to server
CLOSE_CLIENT(client)
```

---

## RTL6c2 - Publish fails when queueMessages is false and connection not CONNECTED

**Test ID**: `realtime/unit/RTL6c2/fails-no-queue-messages-3`

**Spec requirement:** Messages are queued only when `queueMessages` is true. When false and connection is not CONNECTED, publish should fail.

Tests that publishing fails immediately when queueMessages is false and the connection is not CONNECTED.

### Setup
```pseudo
channel_name = "test-RTL6c2-noqueue-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    # Don't respond — leave connection in CONNECTING
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  queueMessages: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connecting

channel.publish(name: "fail", data: "should-error") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTL6c5 - Publish does not trigger implicit attach

**Test ID**: `realtime/unit/RTL6c5/no-implicit-attach-0`

**Spec requirement:** A publish should not trigger an implicit attach (in contrast to earlier version of this spec).

Tests that publishing on an INITIALIZED channel does not cause the channel to begin attaching.

### Setup
```pseudo
channel_name = "test-RTL6c5-${random_id()}"
attach_message_count = 0
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      attach_message_count++
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

ASSERT channel.state == ChannelState.initialized

channel.publish(name: "no-attach", data: "test")
```

### Assertions
```pseudo
# Publish should have been sent (RTL6c1 — CONNECTED, channel not SUSPENDED/FAILED)
ASSERT length(captured_messages) == 1

# Channel should remain INITIALIZED — no implicit attach
ASSERT channel.state == ChannelState.initialized
ASSERT attach_message_count == 0
CLOSE_CLIENT(client)
```

---

## RTL6c2 - Multiple queued messages sent in order after connection

**Test ID**: `realtime/unit/RTL6c2/queued-messages-order-4`

**Spec requirement:** Messages queued while not connected are delivered once the connection becomes CONNECTED.

Tests that multiple messages queued before connection are all sent in the correct order once connected.

### Setup
```pseudo
channel_name = "test-RTL6c2-order-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    # Don't respond yet — leave in CONNECTING
  },
  onMessageFromClient: (msg) => {
    IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connecting

# Queue multiple messages
channel.publish(name: "first", data: "1")
channel.publish(name: "second", data: "2")
channel.publish(name: "third", data: "3")

ASSERT length(captured_messages) == 0

# Complete the connection
pending_conn = AWAIT mock_ws.await_connection_attempt()
pending_conn.respond_with_success(CONNECTED_MESSAGE)
AWAIT_STATE client.connection.state == ConnectionState.connected
```

### Assertions
```pseudo
# All messages should have been sent in order
ASSERT length(captured_messages) == 3
ASSERT captured_messages[0].messages[0].name == "first"
ASSERT captured_messages[1].messages[0].name == "second"
ASSERT captured_messages[2].messages[0].name == "third"
CLOSE_CLIENT(client)
```

---

## RTL6i1 - Publish Message object

**Test ID**: `realtime/unit/RTL6i1/publish-message-object-1`

**Spec requirement:** When a `Message` is provided, a single `ProtocolMessage` containing one `Message` is published to Ably.

Tests that publishing a Message object directly sends it correctly.

### Setup
```pseudo
channel_name = "test-RTL6i1-obj-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  useBinaryProtocol: false  # pins JSON: the assertions read the wire encoding (RSL4d3)
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

channel.publish(message: Message(name: "custom", data: {"key": "value"}))
```

### Assertions
```pseudo
ASSERT length(captured_messages) == 1
ASSERT length(captured_messages[0].messages) == 1
ASSERT captured_messages[0].messages[0].name == "custom"
# RSL4d3 (via RTL6a): a JSON payload goes on the wire stringified, with encoding "json"
ASSERT captured_messages[0].messages[0].data IS String
ASSERT parse_json(captured_messages[0].messages[0].data) == {"key": "value"}
ASSERT captured_messages[0].messages[0].encoding == "json"
CLOSE_CLIENT(client)
```

---

## RTL6j - Publish returns PublishResult with serials from ACK

**Test ID**: `realtime/unit/RTL6j/publish-result-serials-0`

| Spec | Requirement |
|------|-------------|
| RTL6j | On success, returns a `PublishResult` object containing the serials of the published messages. The serials are obtained from the `ACK` `ProtocolMessage` response (see TR4s). |
| PBR1 | Contains the result of a publish operation |
| PBR2a | `serials` array of `String?` — an array of message serials corresponding 1:1 to the messages that were published |
| TR4s | `res` Array of `PublishResult` objects — present in `ACK` `ProtocolMessages`, contains one `PublishResult` per acknowledged `ProtocolMessage` in order |
| TR4g | `count` integer — number of `ProtocolMessages` being acknowledged |
| RTN7b | Every `ProtocolMessage` that expects an ACK must contain a unique serially incrementing `msgSerial` integer value starting at zero |

Tests that `publish()` returns a `PublishResult` whose `serials` array contains the message serials from the ACK response.

### Setup
```pseudo
channel_name = "test-RTL6j-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
      # Respond with ACK containing PublishResult with serials
      mock_ws.send_to_client(ProtocolMessage(
        action: ACK,
        msgSerial: msg.msgSerial,
        count: 1,
        res: [PublishResult(serials: ["abc123"])]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

result = AWAIT channel.publish(name: "greeting", data: "hello")
```

### Assertions
```pseudo
# Publish should have been sent with msgSerial
ASSERT length(captured_messages) == 1
ASSERT captured_messages[0].msgSerial == 0

# Result should be a PublishResult with serials from the ACK
ASSERT result IS PublishResult
ASSERT length(result.serials) == 1
ASSERT result.serials[0] == "abc123"
CLOSE_CLIENT(client)
```

---

## RTL6j - Publish returns PublishResult with multiple serials for batch publish

**Test ID**: `realtime/unit/RTL6j/batch-publish-serials-1`

**Spec requirement:** When an array of messages is published, the `PublishResult` `serials` array contains one serial per message, corresponding 1:1 to the published messages (PBR2a). A serial may be null if the message was discarded due to a configured conflation rule.

Tests that a batch publish of multiple messages returns a `PublishResult` with a serial for each message.

### Setup
```pseudo
channel_name = "test-RTL6j-batch-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
      # Respond with ACK containing serials for each message
      mock_ws.send_to_client(ProtocolMessage(
        action: ACK,
        msgSerial: msg.msgSerial,
        count: 1,
        res: [PublishResult(serials: ["serial-1", null, "serial-3"])]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

result = AWAIT channel.publish(messages: [
  Message(name: "event1", data: "data1"),
  Message(name: "event2", data: "data2"),
  Message(name: "event3", data: "data3")
])
```

### Assertions
```pseudo
# Single ProtocolMessage with 3 messages
ASSERT length(captured_messages) == 1
ASSERT length(captured_messages[0].messages) == 3

# Result should contain serials 1:1 with published messages
ASSERT result IS PublishResult
ASSERT length(result.serials) == 3
ASSERT result.serials[0] == "serial-1"
ASSERT result.serials[1] == null  # Conflated message
ASSERT result.serials[2] == "serial-3"
CLOSE_CLIENT(client)
```

---

## RTL6j - Sequential publishes get incrementing msgSerial

**Test ID**: `realtime/unit/RTL6j/incrementing-msg-serial-2`

**Spec requirement:** Every ProtocolMessage that expects an ACK must contain a unique serially incrementing `msgSerial` integer value starting at zero (RTN7b).

Tests that successive publish calls assign incrementing `msgSerial` values to the outgoing ProtocolMessages, and that each publish resolves with the correct `PublishResult` from its corresponding ACK.

### Setup
```pseudo
channel_name = "test-RTL6j-serial-${random_id()}"
captured_messages = []

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
      # Respond with ACK, using msgSerial to generate distinct serials
      mock_ws.send_to_client(ProtocolMessage(
        action: ACK,
        msgSerial: msg.msgSerial,
        count: 1,
        res: [PublishResult(serials: ["serial-${msg.msgSerial}"])]
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

result1 = AWAIT channel.publish(name: "first", data: "1")
result2 = AWAIT channel.publish(name: "second", data: "2")
result3 = AWAIT channel.publish(name: "third", data: "3")
```

### Assertions
```pseudo
# Each outgoing MESSAGE should have incrementing msgSerial
ASSERT length(captured_messages) == 3
ASSERT captured_messages[0].msgSerial == 0
ASSERT captured_messages[1].msgSerial == 1
ASSERT captured_messages[2].msgSerial == 2

# Each publish should resolve with the correct PublishResult
ASSERT result1.serials[0] == "serial-0"
ASSERT result2.serials[0] == "serial-1"
ASSERT result3.serials[0] == "serial-2"
CLOSE_CLIENT(client)
```

---

## RTL6j - Publish NACK results in error

**Test ID**: `realtime/unit/RTL6j/nack-results-error-3`

| Spec | Requirement |
|------|-------------|
| RTN7a | All MESSAGE ProtocolMessages sent to Ably expect either an ACK or NACK to confirm success or failure |

Tests that when the server responds with a NACK instead of an ACK, the publish future completes with an error.

### Setup
```pseudo
channel_name = "test-RTL6j-nack-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Respond with NACK
      mock_ws.send_to_client(ProtocolMessage(
        action: NACK,
        msgSerial: msg.msgSerial,
        count: 1,
        error: ErrorInfo(code: 40160, statusCode: 401, message: "Publish rejected")
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

AWAIT channel.publish(name: "rejected", data: "data") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code == 40160
ASSERT error.message == "Publish rejected"
CLOSE_CLIENT(client)
```

---

## RTN7e - Pending publishes fail when connection enters SUSPENDED

**Test ID**: `realtime/unit/RTN7e/pending-fail-suspended-0`

| Spec | Requirement |
|------|-------------|
| RTN7e | If a connection enters the SUSPENDED, CLOSED or FAILED state, and an ACK or NACK has not yet been received for a message submitted to the connection, the client should consider the delivery of those messages as failed, meaning their callback should be called with an error representing the reason for the state change, and they should be removed from any RTN19a retry queue. |

Tests that messages awaiting ACK/NACK are failed with the state change reason when the connection enters SUSPENDED.

`connectionStateTtl` is not a `ClientOptions` field; the client takes it from the `connectionDetails` of the CONNECTED message (DF1a, RTN21). The mock accepts the first connection attempt with a CONNECTED message carrying a 5 s `connectionStateTtl`, and refuses every later attempt, so once the transport drops the connection stays DISCONNECTED until that TTL expires and it becomes SUSPENDED (RTN14e).

### Setup
```pseudo
channel_name = "test-RTN7e-suspended-${random_id()}"

enable_fake_timers()

connection_attempt_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_attempt_count++
    IF connection_attempt_count == 1:
      conn.respond_with_success(ProtocolMessage(
        action: CONNECTED,
        connectionId: "connection-id",
        connectionDetails: ConnectionDetails(
          connectionKey: "connection-key",
          maxIdleInterval: 15000,
          connectionStateTtl: 5000
        )
      ))
    ELSE:
      # Refuse all reconnection attempts so the connection enters SUSPENDED
      conn.respond_with_refused()
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave message pending
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  disconnectedRetryTimeout: 1000
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish but don't ACK — message stays pending
publish_future = channel.publish(name: "pending", data: "data")

# Drop the transport; the mock refuses every reconnection attempt
mock_ws.active_connection.simulate_disconnect()

# Advance time until connection enters SUSPENDED
LOOP up to 15 times:
  ADVANCE_TIME(2000)
  IF client.connection.state == ConnectionState.suspended:
    BREAK

AWAIT_STATE client.connection.state == ConnectionState.suspended

# The pending publish should now fail
AWAIT publish_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTN7e - Pending publishes fail when connection enters CLOSED

**Test ID**: `realtime/unit/RTN7e/pending-fail-closed-1`

**Spec requirement:** If a connection enters the CLOSED state, pending messages are failed with an error representing the reason for the state change.

Tests that messages awaiting ACK/NACK are failed when the connection is explicitly closed.

### Setup
```pseudo
channel_name = "test-RTN7e-closed-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave message pending
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish but don't ACK — message stays pending
publish_future = channel.publish(name: "pending", data: "data")

# Close the connection
AWAIT client.close()
ASSERT client.connection.state == ConnectionState.closed

# The pending publish should now fail
AWAIT publish_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTN7e - Pending publishes fail when connection enters FAILED

**Test ID**: `realtime/unit/RTN7e/pending-fail-failed-2`

**Spec requirement:** If a connection enters the FAILED state, pending messages are failed with an error representing the reason for the state change.

Tests that messages awaiting ACK/NACK are failed when the connection enters FAILED.

### Setup
```pseudo
channel_name = "test-RTN7e-failed-${random_id()}"
connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    IF connection_count == 1:
      conn.respond_with_success(CONNECTED_MESSAGE)
    ELSE:
      # Fatal error on reconnection attempt
      conn.respond_with_success()
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave message pending
      # Send a fatal error to force FAILED state
      mock_ws.active_connection.send_to_client_and_close(ProtocolMessage(
        action: ERROR,
        error: ErrorInfo(code: 80000, message: "Fatal error")
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish — server responds with fatal ERROR instead of ACK
publish_future = channel.publish(name: "pending", data: "data")

AWAIT_STATE client.connection.state == ConnectionState.failed

# The pending publish should now fail
AWAIT publish_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTN7e - Multiple pending publishes all fail on state change

**Test ID**: `realtime/unit/RTN7e/multiple-pending-fail-3`

**Spec requirement:** All messages awaiting ACK/NACK are failed when the connection enters a terminal state.

Tests that when multiple publishes are pending and the connection enters CLOSED, all of them fail.

### Setup
```pseudo
channel_name = "test-RTN7e-multi-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave all messages pending
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish multiple messages, none will be ACK'd
future1 = channel.publish(name: "msg1", data: "data1")
future2 = channel.publish(name: "msg2", data: "data2")
future3 = channel.publish(name: "msg3", data: "data3")

# Close the connection
AWAIT client.close()

# All pending publishes should fail
AWAIT future1 FAILS WITH error1
AWAIT future2 FAILS WITH error2
AWAIT future3 FAILS WITH error3
```

### Assertions
```pseudo
ASSERT error1 IS NOT null
ASSERT error2 IS NOT null
ASSERT error3 IS NOT null
CLOSE_CLIENT(client)
```

---

## RTN7e - Error passed to publish callback represents the reason for the state change

**Test ID**: `realtime/unit/RTN7e/error-represents-reason-4`

**Spec requirement:** The client should consider the delivery of those messages as failed, meaning their callback should be called with an error representing the reason for the state change.

Tests that the error passed to the publish callback contains the same reason that caused the connection state change (e.g. the ErrorInfo from a fatal ERROR ProtocolMessage).

### Setup
```pseudo
channel_name = "test-RTN7e-error-reason-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave message pending
      # Send a fatal error to force FAILED state with a specific reason
      mock_ws.active_connection.send_to_client_and_close(ProtocolMessage(
        action: ERROR,
        error: ErrorInfo(code: 80019, statusCode: 400, message: "Connection closed due to admin action")
      ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(key: "appId.keyId:keySecret", autoConnect: false))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish — server responds with fatal ERROR instead of ACK
publish_future = channel.publish(name: "pending", data: "data")

AWAIT_STATE client.connection.state == ConnectionState.failed

# The pending publish should fail with the same error that caused the state change
AWAIT publish_future FAILS WITH error
```

### Assertions
```pseudo
# The error should represent the reason for the state change
ASSERT error IS NOT null
ASSERT error.code == 80019
ASSERT error.statusCode == 400
ASSERT error.message == "Connection closed due to admin action"

# Verify the connection's errorReason matches
ASSERT client.connection.errorReason IS NOT null
ASSERT client.connection.errorReason.code == 80019
CLOSE_CLIENT(client)
```

---

## RTN7d - Pending publishes fail on DISCONNECTED when queueMessages is false

**Test ID**: `realtime/unit/RTN7d/fail-disconnected-no-queue-0`

| Spec | Requirement |
|------|-------------|
| RTN7d | If the `queueMessages` client option (TO3g) has been set to false, then when a connection enters the DISCONNECTED state, any messages which have not yet been ACK'd should be considered to have failed, with the same effect as in RTN7e. |

Tests that when queueMessages is false and the connection becomes DISCONNECTED, pending messages awaiting ACK/NACK are failed immediately.

### Setup
```pseudo
channel_name = "test-RTN7d-${random_id()}"

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => conn.respond_with_success(CONNECTED_MESSAGE),
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      # Do NOT send ACK — leave message pending
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false,
  queueMessages: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish but don't ACK — message stays pending
publish_future = channel.publish(name: "pending", data: "data")

# Disconnect — triggers DISCONNECTED state
mock_ws.active_connection.simulate_disconnect()

# Record state changes to verify DISCONNECTED was reached
state_changes = []
client.connection.on((change) => {
  state_changes.append(change.current)
})

AWAIT_STATE client.connection.state == ConnectionState.disconnected

# The pending publish should fail immediately on DISCONNECTED
AWAIT publish_future FAILS WITH error
```

### Assertions
```pseudo
ASSERT error IS NOT null
ASSERT error.code IS NOT null
CLOSE_CLIENT(client)
```

---

## RTN7d - Pending publishes survive DISCONNECTED when queueMessages is true (default)

**Test ID**: `realtime/unit/RTN7d/survive-disconnected-queue-1`

**Spec requirement:** The RTN7d behavior (failing on DISCONNECTED) only applies when `queueMessages` is false. With the default `queueMessages: true`, pending messages should NOT be failed on DISCONNECTED — they are retained for resending per RTN19a.

Tests that with the default queueMessages=true, pending messages are not failed when the connection enters DISCONNECTED.

### Setup
```pseudo
channel_name = "test-RTN7d-default-${random_id()}"
captured_messages = []

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    conn.respond_with_success(CONNECTED_MESSAGE)
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append(msg)
      IF connection_count >= 2:
        # ACK on reconnection
        mock_ws.send_to_client(ProtocolMessage(
          action: ACK,
          msgSerial: msg.msgSerial,
          count: 1,
          res: [PublishResult(serials: ["serial-ack"])]
        ))
      # First connection: do NOT ACK — leave pending
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish but don't ACK — message stays pending
publish_future = channel.publish(name: "pending", data: "data")

# Disconnect
mock_ws.active_connection.simulate_disconnect()

# Reconnect
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

# The publish should eventually succeed (resent on new transport, then ACK'd)
result = AWAIT publish_future
```

### Assertions
```pseudo
ASSERT result IS PublishResult
ASSERT result.serials[0] == "serial-ack"
CLOSE_CLIENT(client)
```

---

## RTN19a - Pending messages resent on new transport after disconnect

**Test ID**: `realtime/unit/RTN19a/resent-on-new-transport-0`

| Spec | Requirement |
|------|-------------|
| RTN19a | Any ProtocolMessage that is awaiting an ACK/NACK on the old transport will not receive the ACK/NACK on the new transport. The client library must therefore resend any ProtocolMessage that is awaiting an ACK/NACK to Ably in order to receive the expected ACK/NACK for that message. |

Tests that after a transport disconnect and reconnect, messages that were awaiting ACK/NACK are resent on the new transport.

### Setup
```pseudo
channel_name = "test-RTN19a-${random_id()}"
captured_messages = []

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    conn.respond_with_success(CONNECTED_MESSAGE)
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append({
        msg: msg,
        connection: connection_count
      })
      IF connection_count >= 2:
        # ACK on second connection
        mock_ws.send_to_client(ProtocolMessage(
          action: ACK,
          msgSerial: msg.msgSerial,
          count: 1,
          res: [PublishResult(serials: ["serial-resent"])]
        ))
      # First connection: do NOT ACK
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish — will be sent on first transport, no ACK received
publish_future = channel.publish(name: "resend-me", data: "data")

# Verify message was sent on first transport
first_transport_messages = filter(captured_messages, (m) => m.connection == 1 AND m.msg.action == MESSAGE)
ASSERT length(first_transport_messages) == 1

# Disconnect
mock_ws.active_connection.simulate_disconnect()

# Reconnect
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

# The publish should succeed (resent and ACK'd on new transport)
result = AWAIT publish_future
```

### Assertions
```pseudo
# Message should have been sent on both transports
second_transport_messages = filter(captured_messages, (m) => m.connection == 2 AND m.msg.action == MESSAGE)
ASSERT length(second_transport_messages) >= 1

# The resent message should have the same content
ASSERT second_transport_messages[0].msg.messages[0].name == "resend-me"

# Publish should have resolved successfully
ASSERT result IS PublishResult
ASSERT result.serials[0] == "serial-resent"
CLOSE_CLIENT(client)
```

---

## RTN19a2 - Resent messages keep same msgSerial on successful resume

**Test ID**: `realtime/unit/RTN19a2/same-serial-on-resume-0`

| Spec | Requirement |
|------|-------------|
| RTN19a2 | In the case of an RTN15c6 successful resume, the msgSerial of the reattempted ProtocolMessages should remain the same as for the original attempt. |
| RTN15c6 | A CONNECTED ProtocolMessage with the same connectionId as the current client (and no error property) indicates that the resume attempt was valid. |

Tests that when messages are resent after a successful connection resume, they retain their original msgSerial values. The messages under test carry msgSerials 2 and 3, not 0 and 1, so that this test and `new-serial-failed-resume-1` expect different values: an SDK that never resets the counter fails that test, and one that always resets it fails this one.

### Setup
```pseudo
channel_name = "test-RTN19a2-resume-${random_id()}"
captured_messages = []
original_connection_id = "connection-abc"

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    # Both connections use the same connectionId = successful resume (RTN15c6)
    conn.respond_with_success(ProtocolMessage(
      action: CONNECTED,
      connectionId: original_connection_id,
      connectionKey: "key-${connection_count}"
    ))
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE AND msg.messages[0].name == "acked":
      # The two warm-up publishes are ACK'd at once on the first transport
      mock_ws.send_to_client(ProtocolMessage(
        action: ACK,
        msgSerial: msg.msgSerial,
        count: 1,
        res: [PublishResult(serials: ["serial-acked"])]
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append({
        msg: msg,
        connection: connection_count
      })
      IF connection_count >= 2:
        mock_ws.send_to_client(ProtocolMessage(
          action: ACK,
          msgSerial: msg.msgSerial,
          count: 1,
          res: [PublishResult(serials: ["serial-resumed"])]
        ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish two messages and let them be ACK'd, so they take msgSerials 0 and 1. The
# messages under test then carry 2 and 3, which differ from the 0 and 1 that a counter
# reset (RTN15c7) would give them on resend
AWAIT channel.publish(name: "acked", data: "data-a")
AWAIT channel.publish(name: "acked", data: "data-b")

# Publish two more messages — neither will be ACK'd on the first transport
future1 = channel.publish(name: "msg1", data: "data1")
future2 = channel.publish(name: "msg2", data: "data2")

# Capture original msgSerials
first_transport_msgs = filter(captured_messages, (m) => m.connection == 1 AND m.msg.action == MESSAGE)
original_serial_1 = first_transport_msgs[0].msg.msgSerial
original_serial_2 = first_transport_msgs[1].msg.msgSerial
ASSERT original_serial_1 == 2
ASSERT original_serial_2 == 3

# Disconnect and reconnect (successful resume — same connectionId)
mock_ws.active_connection.simulate_disconnect()
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

result1 = AWAIT future1
result2 = AWAIT future2
```

### Assertions
```pseudo
# Messages resent on second transport should have the SAME msgSerials
second_transport_msgs = filter(captured_messages, (m) => m.connection == 2 AND m.msg.action == MESSAGE)
ASSERT length(second_transport_msgs) == 2
ASSERT second_transport_msgs[0].msg.msgSerial == original_serial_1
ASSERT second_transport_msgs[1].msg.msgSerial == original_serial_2
CLOSE_CLIENT(client)
```

---

## RTN19a2 - Resent messages get new msgSerial on failed resume

**Test ID**: `realtime/unit/RTN19a2/new-serial-failed-resume-1`

| Spec | Requirement |
|------|-------------|
| RTN19a2 | In the case of an RTN15c7 failed resume, the message must be assigned a new msgSerial from the SDK's internal counter. |
| RTN15c7 | CONNECTED ProtocolMessage with a new connectionId and an ErrorInfo in the error field. The internal msgSerial counter should be reset so that the first message published will contain a msgSerial of 0. |

Tests that when messages are resent after a failed connection resume, they are assigned new msgSerial values starting from 0. The messages under test were first sent with msgSerials 2 and 3, so an SDK that keeps the old counter resends them with 2 and 3 and fails.

### Setup
```pseudo
channel_name = "test-RTN19a2-failed-resume-${random_id()}"
captured_messages = []

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    IF connection_count == 1:
      conn.respond_with_success(ProtocolMessage(
        action: CONNECTED,
        connectionId: "connection-first",
        connectionKey: "key-first"
      ))
    ELSE:
      # Failed resume — different connectionId + error (RTN15c7)
      conn.respond_with_success(ProtocolMessage(
        action: CONNECTED,
        connectionId: "connection-new",
        connectionKey: "key-new",
        error: ErrorInfo(code: 80018, message: "Connection not resumable")
      ))
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: channel_name
      ))
    ELSE IF msg.action == MESSAGE AND msg.messages[0].name == "acked":
      # The two warm-up publishes are ACK'd at once on the first transport
      mock_ws.send_to_client(ProtocolMessage(
        action: ACK,
        msgSerial: msg.msgSerial,
        count: 1,
        res: [PublishResult(serials: ["serial-acked"])]
      ))
    ELSE IF msg.action == MESSAGE:
      captured_messages.append({
        msg: msg,
        connection: connection_count
      })
      IF connection_count >= 2:
        mock_ws.send_to_client(ProtocolMessage(
          action: ACK,
          msgSerial: msg.msgSerial,
          count: 1,
          res: [PublishResult(serials: ["serial-new"])]
        ))
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Publish two messages and let them be ACK'd, so they take msgSerials 0 and 1. The
# messages under test then carry 2 and 3, which differ from the 0 and 1 that a counter
# reset (RTN15c7) would give them on resend
AWAIT channel.publish(name: "acked", data: "data-a")
AWAIT channel.publish(name: "acked", data: "data-b")

# Publish two more messages, with msgSerials 2 and 3 — neither will be ACK'd on the first transport
future1 = channel.publish(name: "msg1", data: "data1")
future2 = channel.publish(name: "msg2", data: "data2")

# Verify original serials
first_transport_msgs = filter(captured_messages, (m) => m.connection == 1 AND m.msg.action == MESSAGE)
ASSERT first_transport_msgs[0].msg.msgSerial == 2
ASSERT first_transport_msgs[1].msg.msgSerial == 3

# Disconnect and reconnect (failed resume — different connectionId + error)
mock_ws.active_connection.simulate_disconnect()
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

result1 = AWAIT future1
result2 = AWAIT future2
```

### Assertions
```pseudo
# Messages resent on second transport should have NEW msgSerials starting from 0
# (RTN15c7 resets the internal msgSerial counter), not their original 2 and 3
second_transport_msgs = filter(captured_messages, (m) => m.connection == 2 AND m.msg.action == MESSAGE)
ASSERT length(second_transport_msgs) == 2
ASSERT second_transport_msgs[0].msg.msgSerial == 0
ASSERT second_transport_msgs[1].msg.msgSerial == 1
CLOSE_CLIENT(client)
```

---

## RTN19b - Pending ATTACH resent on new transport after disconnect

**Test ID**: `realtime/unit/RTN19b/attach-resent-on-reconnect-0`

| Spec | Requirement |
|------|-------------|
| RTN19b | If there are any pending channels i.e. in the ATTACHING or DETACHING state, the respective ATTACH or DETACH message should be resent to Ably. |

Tests that after a transport disconnect and reconnect, channels in the ATTACHING state have their ATTACH message resent.

### Setup
```pseudo
channel_name = "test-RTN19b-attach-${random_id()}"
captured_attach_messages = []

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    conn.respond_with_success(CONNECTED_MESSAGE)
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      captured_attach_messages.append({
        msg: msg,
        connection: connection_count
      })
      IF connection_count >= 2:
        # Respond with ATTACHED on second connection
        mock_ws.send_to_client(ProtocolMessage(
          action: ATTACHED,
          channel: msg.channel
        ))
      # First connection: don't respond — leave channel ATTACHING
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected

# Start attach but don't respond — channel stays ATTACHING
attach_future = channel.attach()
AWAIT_STATE channel.state == ChannelState.attaching

# Verify ATTACH was sent on first transport
first_transport_attaches = filter(captured_attach_messages, (m) => m.connection == 1)
ASSERT length(first_transport_attaches) == 1
ASSERT first_transport_attaches[0].msg.channel == channel_name

# Disconnect and reconnect
mock_ws.active_connection.simulate_disconnect()
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

# Attach should complete (ATTACH resent and responded to on new transport)
AWAIT attach_future
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.attached

# ATTACH should have been resent on second transport
second_transport_attaches = filter(captured_attach_messages, (m) => m.connection == 2)
ASSERT length(second_transport_attaches) >= 1
ASSERT second_transport_attaches[0].msg.channel == channel_name
CLOSE_CLIENT(client)
```

---

## RTN19b - Pending DETACH resent on new transport after disconnect

**Test ID**: `realtime/unit/RTN19b/detach-resent-on-reconnect-1`

**Spec requirement:** If there are any pending channels in the DETACHING state, the respective DETACH message should be resent to Ably.

Tests that after a transport disconnect and reconnect, channels in the DETACHING state have their DETACH message resent.

### Setup
```pseudo
channel_name = "test-RTN19b-detach-${random_id()}"
captured_detach_messages = []

enable_fake_timers()

connection_count = 0

mock_ws = MockWebSocket(
  onConnectionAttempt: (conn) => {
    connection_count++
    conn.respond_with_success(CONNECTED_MESSAGE)
  },
  onMessageFromClient: (msg) => {
    IF msg.action == ATTACH:
      mock_ws.send_to_client(ProtocolMessage(
        action: ATTACHED,
        channel: msg.channel
      ))
    ELSE IF msg.action == DETACH:
      captured_detach_messages.append({
        msg: msg,
        connection: connection_count
      })
      IF connection_count >= 2:
        # Respond with DETACHED on second connection
        mock_ws.send_to_client(ProtocolMessage(
          action: DETACHED,
          channel: msg.channel
        ))
      # First connection: don't respond — leave channel DETACHING
  }
)
install_mock(mock_ws)

client = Realtime(options: ClientOptions(
  key: "appId.keyId:keySecret",
  autoConnect: false
))
channel = client.channels.get(channel_name, RealtimeChannelOptions(attachOnSubscribe: false))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
AWAIT channel.attach()

# Start detach but don't respond — channel stays DETACHING
detach_future = channel.detach()
AWAIT_STATE channel.state == ChannelState.detaching

# Verify DETACH was sent on first transport
first_transport_detaches = filter(captured_detach_messages, (m) => m.connection == 1)
ASSERT length(first_transport_detaches) == 1

# Disconnect and reconnect
mock_ws.active_connection.simulate_disconnect()
ADVANCE_TIME(2000)
AWAIT_STATE client.connection.state == ConnectionState.connected

# Detach should complete (DETACH resent and responded to on new transport)
AWAIT detach_future
```

### Assertions
```pseudo
ASSERT channel.state == ChannelState.detached

# DETACH should have been resent on second transport
second_transport_detaches = filter(captured_detach_messages, (m) => m.connection == 2)
ASSERT length(second_transport_detaches) >= 1
ASSERT second_transport_detaches[0].msg.channel == channel_name
CLOSE_CLIENT(client)
```
