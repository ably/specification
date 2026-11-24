# Message Patch Decoding — Proxy Integration Tests

Spec points: `MPD4`, `TM2v`

## Test Type

Proxy integration test against Ably Sandbox endpoint

## Proxy Infrastructure

See `uts/docs/proxy.md` for the full proxy infrastructure specification.

## Corresponding Unit Tests

- `uts/rest/unit/types/message_patch_types.md` -- MPD4 (operations are left as received)
- `uts/rest/unit/types/message_apply_patch.md` -- TM9f1 (an operation with an unknown `op` cannot be applied)

## Purpose

Ably may add operations to `MessagePatches` that a given SDK version does not know. No spec
point covers this case on its own: the spec is open to extension, so an SDK must accept a
received value that a later version of the spec may define, rather than fail on it. The unit
tests check that `Message.applyPatch` rejects such an operation (TM9f1), but not that receiving
one is harmless. This test injects a `MESSAGE_PATCH` whose operations include one with an
unknown `op` into a real connection, and checks that the SDK delivers it to subscribers with
the operation kept, without failing the channel or the connection.

## Sandbox Setup

Tests run against the Ably Sandbox via a programmable proxy.

### App Provisioning

```pseudo
BEFORE ALL TESTS:
  # Provision test app
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str
  app_id = app_config.app_id

AFTER ALL TESTS:
  # Clean up test app
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

### Common Cleanup

```pseudo
AFTER EACH TEST:
  IF client IS NOT null AND client.connection.state IN [connected, connecting, disconnected]:
    client.connection.close()
    AWAIT_STATE client.connection.state == ConnectionState.closed
      WITH timeout: 10 seconds
  IF session IS NOT null:
    session.close()
```

---

## MPD4 — Received patch operation with an unknown op is kept

**Test ID**: `realtime/proxy/MPD4/unknown-operation-kept-0`

| Spec | Requirement |
|------|-------------|
| MPD4 | When decoding a received `Message`, the SDK must leave the `data` and `encoding` of each `MessagePatchDataOperation` of its `patches` as they were received |
| TM2v | `patches` is decoded on receipt per MPD4 |

**Corresponding unit tests:** `message_patch_types.md` MPD4, `message_apply_patch.md` TM9f1

This test covers no dedicated spec point: it checks the general rule that the spec is open to
extension. The proxy injects a `MESSAGE_PATCH` into an attached channel. Its data operations
are a known `append` and an operation whose `op` is `move`, which the spec does not define
(MPD2a). The SDK must deliver the patch to the subscriber with both operations, keeping the
`op` and `path` of the unknown one, and the channel and connection must carry on working.

### Setup

```pseudo
channel_name = "message-patch-unknown-op-" + random_id()

# A clean passthrough session: the patch is injected imperatively once attached
session = create_proxy_session(
  endpoint: "nonprod:sandbox",
  rules: []
)

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "localhost",
  port: session.proxy_port,
  tls: false,
  useBinaryProtocol: false,
  autoConnect: false
))
```

### Test Steps

```pseudo
client.connect()
AWAIT_STATE client.connection.state == ConnectionState.connected
  WITH timeout: 15 seconds

channel = client.channels.get(channel_name)
received = []
channel.subscribe((msg) => received.append(msg))
AWAIT channel.attach()

channel_state_changes = []
channel.on((change) => channel_state_changes.append(change))

# Inject a MESSAGE_PATCH with an operation whose op is unknown
session.trigger_action({
  type: "inject_to_client",
  message: {
    "action": 15,
    "channel": channel_name,
    "id": "injected:0",
    "timestamp": 1700000000000,
    "messages": [{
      "action": 6,
      "serial": "msg-serial-1",
      "version": { "serial": "version-serial-2", "timestamp": 1700000000000 },
      "patches": {
        "data": [
          { "op": "append", "path": "/text", "data": "lo" },
          { "op": "move", "path": "/a" }
        ]
      }
    }]
  }
})

poll_until(
  condition: () => received.length >= 1,
  timeout: 10 seconds
)

# A real message published afterwards still arrives, so the channel is still working
AWAIT channel.publish(name: "after", data: "still-working")

poll_until(
  condition: () => received.length >= 2,
  timeout: 10 seconds
)
```

### Assertions

```pseudo
# The patch was delivered with both of its operations, in order
patch = received[0]
ASSERT patch.action == MessageAction.MESSAGE_PATCH
ASSERT patch.serial == "msg-serial-1"
ASSERT patch.version.serial == "version-serial-2"

ops = patch.patches.data
ASSERT ops.length == 2
ASSERT ops[0].op == "append"
ASSERT ops[0].path == "/text"
ASSERT ops[0].data == "lo"

# The unknown operation is kept as received
ASSERT ops[1].op == "move"
ASSERT ops[1].path == "/a"
ASSERT ops[1].data IS null
ASSERT ops[1].encoding IS null

# The message published afterwards arrived
ASSERT received[1].name == "after"
ASSERT received[1].data == "still-working"

# Neither the channel nor the connection changed state or failed
ASSERT channel_state_changes.length == 0
ASSERT channel.state == ChannelState.attached
ASSERT channel.errorReason IS null
ASSERT client.connection.state == ConnectionState.connected
```

---

## Integration Test Notes

### Why a Proxy Test

Ably does not send operations that the spec does not define, so a direct sandbox test cannot
produce one. The proxy injects it into a real connection, so the SDK decodes it through the
same path as any other received `MESSAGE`, and the test checks that the connection and channel
carry on working after it, which a unit test with a mocked transport checks less directly.

### Representing an Unknown op

An SDK that models `op` as an enum must still keep the received string of an `op` it does not
know, for example as an "unknown" case holding the raw value. How it does so is up to the SDK;
the test checks only that the `op` it exposes compares equal to `"move"`. The test does not
require that unknown attributes of an operation are kept, since an SDK with typed operations
may drop them.
