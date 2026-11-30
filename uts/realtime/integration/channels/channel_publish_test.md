# Realtime Channel Publish Integration Tests

Spec points: `RTL6`, `RTL6f`, `RSL4`, `RSL6`, `RSL6a2`, `RTN7a`

## Test Type
Integration test against Ably sandbox

## Protocol Variants
json, msgpack

Each test in this file runs once per protocol variant. The `PROTOCOL` variable
is set to `"json"` or `"msgpack"` for the current run. Client options should set
`useBinaryProtocol: PROTOCOL == "msgpack"`.

## Purpose

End-to-end verification that messages published on one realtime connection are
received by a subscriber on a different connection with data integrity preserved.
Covers string, JSON object, and binary payloads to exercise the full encoding
pipeline (RSL4/RSL6), and verifies message metadata (RTL6f). Also verifies that
a publish the server refuses fails with the error from the server's NACK (RTN7a).

## Sandbox Setup

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str
  app_id = app_config.app_id

  # Key at index 3 has subscribe-only capability: {"*":["subscribe"]}
  subscribe_only_key = app_config.keys[3].key_str

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

---

## RTL6, RSL4d2 - String data round-trip

**Test ID**: `realtime/integration/RTL6/string-data-roundtrip-0`

| Spec | Requirement |
|------|-------------|
| RTL6 | RealtimeChannel#publish sends messages to Ably |
| RSL4d2 | A string message payload is represented as a JSON string |

**Spec requirement:** A string published on one connection is received with
identical data on a subscriber connection.

### Setup
```pseudo
channel_name = "publish-string-" + random_id()

publisher = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

publisher.connect()
subscriber.connect()
AWAIT_STATE publisher.connection.state == CONNECTED
AWAIT_STATE subscriber.connection.state == CONNECTED

pub_channel = publisher.channels.get(channel_name)
sub_channel = subscriber.channels.get(channel_name)
```

### Test Steps
```pseudo
# Subscribe first, then publish
received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg))
AWAIT pub_channel.attach()

AWAIT pub_channel.publish(name: "string-event", data: "hello world")

poll_until(
  condition: FUNCTION() => received.length >= 1,
  interval: 200ms,
  timeout: 10s
)
```

### Assertions
```pseudo
ASSERT received.length == 1
ASSERT received[0].name == "string-event"
ASSERT received[0].data == "hello world"
ASSERT received[0].data IS String

CLOSE_CLIENT(publisher)
CLOSE_CLIENT(subscriber)
```

---

## RTL6, RSL4d3 - JSON object data round-trip

**Test ID**: `realtime/integration/RTL6/json-data-roundtrip-1`

| Spec | Requirement |
|------|-------------|
| RTL6 | RealtimeChannel#publish sends messages to Ably |
| RSL4d3 | A JSON message payload is stringified as a JSON Object or Array |

**Spec requirement:** A JSON object published on one connection is received as
an equivalent object on a subscriber connection.

### Setup
```pseudo
channel_name = "publish-json-" + random_id()

publisher = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

publisher.connect()
subscriber.connect()
AWAIT_STATE publisher.connection.state == CONNECTED
AWAIT_STATE subscriber.connection.state == CONNECTED

pub_channel = publisher.channels.get(channel_name)
sub_channel = subscriber.channels.get(channel_name)
```

### Test Steps
```pseudo
json_data = {"key": "value", "nested": {"count": 42}, "list": [1, 2, 3]}

received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg))
AWAIT pub_channel.attach()

AWAIT pub_channel.publish(name: "json-event", data: json_data)

poll_until(
  condition: FUNCTION() => received.length >= 1,
  interval: 200ms,
  timeout: 10s
)
```

### Assertions
```pseudo
ASSERT received.length == 1
ASSERT received[0].name == "json-event"
ASSERT received[0].data["key"] == "value"
ASSERT received[0].data["nested"]["count"] == 42
ASSERT received[0].data["list"] == [1, 2, 3]

CLOSE_CLIENT(publisher)
CLOSE_CLIENT(subscriber)
```

---

## RTL6, RSL4d1 - Binary data round-trip

**Test ID**: `realtime/integration/RTL6/binary-data-roundtrip-2`

| Spec | Requirement |
|------|-------------|
| RTL6 | RealtimeChannel#publish sends messages to Ably |
| RSL4d1 | A binary message payload is encoded as Base64 |
| RSL6a | Received messages are decoded automatically based on encoding field |

**Spec requirement:** A binary payload published on one connection is received as
an equivalent binary payload on a subscriber connection, with the encoding layer
handling Base64 encoding/decoding transparently.

### Setup
```pseudo
channel_name = "publish-binary-" + random_id()

publisher = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

publisher.connect()
subscriber.connect()
AWAIT_STATE publisher.connection.state == CONNECTED
AWAIT_STATE subscriber.connection.state == CONNECTED

pub_channel = publisher.channels.get(channel_name)
sub_channel = subscriber.channels.get(channel_name)
```

### Test Steps
```pseudo
# Create a binary payload with known content
binary_data = byte_array([0, 1, 2, 255, 128, 64])

received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg))
AWAIT pub_channel.attach()

AWAIT pub_channel.publish(name: "binary-event", data: binary_data)

poll_until(
  condition: FUNCTION() => received.length >= 1,
  interval: 200ms,
  timeout: 10s
)
```

### Assertions
```pseudo
ASSERT received.length == 1
ASSERT received[0].name == "binary-event"
ASSERT received[0].data IS Binary
ASSERT received[0].data == binary_data

CLOSE_CLIENT(publisher)
CLOSE_CLIENT(subscriber)
```

---

## RTL6f - connectionId matches publisher

**Test ID**: `realtime/integration/RTL6f/connectionid-matches-publisher-0`

| Spec | Requirement |
|------|-------------|
| RTL6f | Message#connectionId should match the current Connection#id for all published messages |

**Spec requirement:** The connectionId of received messages matches the
publisher's Connection#id.

### Setup
```pseudo
channel_name = "publish-connid-" + random_id()

publisher = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

publisher.connect()
subscriber.connect()
AWAIT_STATE publisher.connection.state == CONNECTED
AWAIT_STATE subscriber.connection.state == CONNECTED

pub_channel = publisher.channels.get(channel_name)
sub_channel = subscriber.channels.get(channel_name)
```

### Test Steps
```pseudo
publisher_connection_id = publisher.connection.id

received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg))
AWAIT pub_channel.attach()

AWAIT pub_channel.publish(name: "connid-test", data: "data")

poll_until(
  condition: FUNCTION() => received.length >= 1,
  interval: 200ms,
  timeout: 10s
)
```

### Assertions
```pseudo
ASSERT received[0].connectionId == publisher_connection_id
ASSERT received[0].connectionId != subscriber.connection.id

CLOSE_CLIENT(publisher)
CLOSE_CLIENT(subscriber)
```

---

## RSL6a2 - Message extras round-trip

**Test ID**: `realtime/integration/RSL6a2/message-extras-roundtrip-0`

| Spec | Requirement |
|------|-------------|
| RSL6a2 | Tests must exist to ensure interoperability for the extras field |

**Spec requirement:** A message published with an `extras` object is received
with an equivalent JSON-encodable object.

### Setup
```pseudo
channel_name = "pushenabled:publish-extras-" + random_id()

publisher = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

publisher.connect()
subscriber.connect()
AWAIT_STATE publisher.connection.state == CONNECTED
AWAIT_STATE subscriber.connection.state == CONNECTED

pub_channel = publisher.channels.get(channel_name)
sub_channel = subscriber.channels.get(channel_name)
```

### Test Steps
```pseudo
extras = {"push": {"notification": {"title": "Testing"}}}

received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg))
AWAIT pub_channel.attach()

AWAIT pub_channel.publish(Message(name: "extras-test", data: "payload", extras: extras))

poll_until(
  condition: FUNCTION() => received.length >= 1,
  interval: 200ms,
  timeout: 10s
)
```

### Assertions
```pseudo
ASSERT received[0].extras IS NOT NULL
ASSERT received[0].extras["push"]["notification"]["title"] == "Testing"

CLOSE_CLIENT(publisher)
CLOSE_CLIENT(subscriber)
```

---

## RTN7a - Publish without capability is refused with a NACK

**Test ID**: `realtime/integration/RTN7a/publish-without-capability-nacked-0`

| Spec | Requirement |
|------|-------------|
| RTN7a | A MESSAGE sent to Ably expects an ACK or NACK; a NACK reports that the message failed |

**Spec requirement:** A subscribe-only key can attach to any channel, but the
server refuses a publish on it. The refusal is a NACK for the message, not a
channel-scoped ERROR: the publish fails with the NACK's error (code 40160,
status 401), and neither the channel nor the connection changes state.

### Setup
```pseudo
channel_name = "publish-not-allowed-" + random_id()

# Use key with subscribe-only capability
client = Realtime(options: ClientOptions(
  key: subscribe_only_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: PROTOCOL == "msgpack"
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)

# Attach succeeds (subscribe-only key can attach to any channel)
AWAIT channel.attach()
ASSERT channel.state == ATTACHED
```

### Test Steps
```pseudo
# Publish should fail — key lacks publish capability
AWAIT channel.publish(name: "test", data: "data") FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40160
ASSERT error.statusCode == 401

# A NACK fails only the message: the channel stays ATTACHED
ASSERT channel.state == ATTACHED
ASSERT channel.errorReason IS NULL

# Connection should remain connected
ASSERT client.connection.state == CONNECTED

CLOSE_CLIENT(client)
```
