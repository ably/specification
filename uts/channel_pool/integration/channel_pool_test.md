# Realtime Channel Pool Integration Tests

Spec points: `RCP5f`, `RCP8b`, `RCP8f`, `RCP9a`

## Test Type
Integration test against Ably sandbox

## Protocol Variants
json, msgpack

Each test that publishes runs once per protocol variant. The `PROTOCOL` variable is set to `"json"` or
`"msgpack"` for the current run. Client options set `useBinaryProtocol: PROTOCOL == "msgpack"`.

## Purpose

The pool is client-side logic over `RealtimeClient` and `RealtimeChannel`, and the unit tests in
`channel_pool/unit/` cover it against the mock WebSocket. These tests add confidence in the two places where
the pool depends on the service:

- A handle never attaches, so every publish is transient (RTL6c5). The service must accept, deliver, and store
  operations on a channel the publishing connection has not attached, from several handles on one name.
- `open()` surfaces the error the service gives a pool client whose connection fails.

They use the public factory, `createRealtimeChannelPool`.

## Corresponding Unit Tests
- `channel_pool/unit/publisher_channel.md` — RCP8b, RCP8f
- `channel_pool/unit/client_resolution.md` — RCP9a
- `channel_pool/unit/pool_lifecycle.md` — RCP5f

## Sandbox Setup

Tests run against the Ably Sandbox at `https://sandbox.realtime.ably-nonprod.net`.

### App Provisioning

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str
  app_id = app_config.app_id

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

### Notes
- All clients use `endpoint: "nonprod:sandbox"`
- Channel names use the `mutable:` namespace prefix where the test mutates or reads back a message: the test
  app setup configures the `mutable` namespace with `mutableMessages: true`

---

## RCP9a, RCP8f - Handles on one name publish in order without attaching

**Test ID**: `channel_pool/integration/RCP9a/ordered-transient-publish-0`

| Spec | Requirement |
|------|-------------|
| RCP8b1 | `publish` calls `RealtimeChannel#publish` on the resolved client |
| RCP8f | The pool never attaches the channel |
| RCP9a | Every handle on a name publishes through the one connected client it is bound to |

Two handles on one channel name publish alternately, without awaiting each publish. A subscriber on a separate
client must receive every message, in the order the publishes were made.

### Setup
```pseudo
channel_name = "pool-order-" + random_id()

pool = createRealtimeChannelPool(
  ClientOptions(key: api_key, endpoint: "nonprod:sandbox", useBinaryProtocol: PROTOCOL == "msgpack"),
  RealtimeChannelPoolOptions(size: 2)
)
AWAIT pool.open()

subscriber = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: PROTOCOL == "msgpack"
))
sub_channel = subscriber.channels.get(channel_name)
received = []
AWAIT sub_channel.subscribe((msg) => received.append(msg.data))
```

### Test Steps
```pseudo
first = pool.get(channel_name)
second = pool.get(channel_name)

published = []
FOR i IN 0..9:
  handle = (i % 2 == 0) ? first : second
  published.append(handle.publish(name: "chunk", data: "m" + i))
AWAIT ALL published

poll_until(() => received.length == 10, timeout: 10s)

first.release()
second.release()
AWAIT pool.close()
subscriber.close()
```

### Assertions
```pseudo
ASSERT received == ["m0", "m1", "m2", "m3", "m4", "m5", "m6", "m7", "m8", "m9"]
```

---

## RCP8b - A handle mutates and reads back a message

**Test ID**: `channel_pool/integration/RCP8b/mutate-and-read-back-0`

| Spec | Requirement |
|------|-------------|
| RCP8b1 | `publish` returns the publish result |
| RCP8b2 | `appendMessage` and `updateMessage` are passed to the channel |
| RCP8b3 | `getMessage` reads the message back over REST |

### Setup
```pseudo
channel_name = "mutable:pool-mutate-" + random_id()

pool = createRealtimeChannelPool(
  ClientOptions(key: api_key, endpoint: "nonprod:sandbox", useBinaryProtocol: PROTOCOL == "msgpack"),
  RealtimeChannelPoolOptions(size: 2)
)
AWAIT pool.open()
channel = pool.get(channel_name)
```

### Test Steps
```pseudo
result = AWAIT channel.publish(name: "reply", data: "Hel")
serial = result.serials[0]
AWAIT channel.appendMessage(Message(serial: serial, data: "lo"))
update = AWAIT channel.updateMessage(Message(serial: serial, data: "Hello world"))

message = poll_until_success(
  condition: FUNCTION() =>
    m = AWAIT channel.getMessage(serial)
    IF m.version.serial == update.versionSerial:
      RETURN m
    RETURN null
)

channel.release()
AWAIT pool.close()
```

### Assertions
```pseudo
ASSERT serial IS NOT null
ASSERT message.serial == serial
ASSERT message.data == "Hello world"
ASSERT message.action == MessageAction.MESSAGE_UPDATE
```

---

## RCP5f - open fails with the service's error for invalid credentials

**Test ID**: `channel_pool/integration/RCP5f/invalid-key-0`

**Spec requirement:** RCP5f — if a pool client's connection fails during `open`, the pool closes itself and
`open` fails with that client's `errorReason`.

### Setup
```pseudo
key_name = api_key.split(":")[0]
pool = createRealtimeChannelPool(
  ClientOptions(key: key_name + ":invalid-secret", endpoint: "nonprod:sandbox"),
  RealtimeChannelPoolOptions(size: 2)
)
```

### Test Steps
```pseudo
AWAIT pool.open() FAILS WITH error
AWAIT pool.get("pool-invalid-" + random_id()).publish(name: "e", data: "d") FAILS WITH publish_error
```

### Assertions
```pseudo
ASSERT error.statusCode == 401
ASSERT error.code >= 40100 AND error.code < 40200
ASSERT publish_error.code == 80017
```
