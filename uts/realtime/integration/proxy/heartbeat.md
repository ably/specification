# Realtime Heartbeat — Proxy Integration Tests

Spec points: `RTN23a`

## Test Type

Proxy integration test against Ably Sandbox endpoint

## Proxy Infrastructure

See `uts/docs/proxy.md` for the full proxy infrastructure specification.

## Related Unit Tests

See `uts/realtime/unit/connection/heartbeat_test.md` for the corresponding unit tests that verify the same spec points with mocked WebSocket and fake timers.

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

## RTN23a — Heartbeat starvation causes disconnect and reconnect

**Test ID**: `realtime/proxy/RTN23a/heartbeat-starvation-reconnect-0`

| Spec | Requirement |
|------|-------------|
| RTN23a | If no activity is received for `maxIdleInterval + realtimeRequestTimeout`, the transport should be disconnected |
| RTN15b1 | The reconnection's `resume` param is the `connectionKey` from the most recent `CONNECTED` |
| RTN15c6 | A `CONNECTED` with the same `connectionId` means the resume succeeded |

The proxy suppresses every `HEARTBEAT` the server sends to the client and passes everything else through. With no channels attached, the server sends the client nothing else, so after `CONNECTED` the client hears nothing at all. Its idle timer runs out `maxIdleInterval + realtimeRequestTimeout` after the `CONNECTED` frame, and the client drops the transport itself. It then reconnects at once (RTN15a) and resumes the same connection.

The test takes about 20 seconds by design, because it waits out a real idle timer against the real server. See *Timing Considerations* below.

### Setup

```pseudo
# RTN23a's window is maxIdleInterval + realtimeRequestTimeout. Set realtimeRequestTimeout
# below its TO3l11 default of 10000 to shorten the wait. It also bounds each connection
# attempt (RTN14c), and 5 seconds is plenty to reach the sandbox through the proxy.
realtime_request_timeout = 5000

# Withhold every HEARTBEAT the server sends to the client. Leave `times` unset: the rule
# then also covers the resumed connection, but the test finishes long before that
# connection could go idle.
#
# Don't use `suppress_onwards` here. uts-proxy v0.3.0 applies it to the whole session
# rather than one connection, and keeps it on whatever the rule's `times` says, so the
# reconnection would never receive its CONNECTED (ably/uts-proxy#5).
#
# `timeoutMs` is the session's auto-cleanup timeout. uts-proxy v0.3.0 counts it from
# session creation, and the default is 30000. It has to outlast the connect, the idle
# window (about 20 s against the sandbox), the reconnection and the final get_log().
session = create_proxy_session(
  endpoint: "nonprod:sandbox",
  timeoutMs: 60000,

  rules: [{
    "match": { "type": "ws_frame_to_client", "action": "HEARTBEAT" },
    "action": { "type": "suppress" },
    "comment": "RTN23a: withhold server HEARTBEATs so the client's idle timer expires"
  }]
)

keyName = api_key.split(":")[0]
keySecret = api_key.split(":")[1]

client = Realtime(options: ClientOptions(
  authCallback: (_params, cb) => {
    cb(null, generateJWT({ keyName, keySecret }))
  },
  endpoint: "localhost",
  port: session.proxy_port,
  tls: false,
  useBinaryProtocol: false,
  autoConnect: false,
  realtimeRequestTimeout: realtime_request_timeout
))
```

### Test Steps

```pseudo
# Record state changes for sequence verification
state_changes = []
client.connection.on((change) => {
  state_changes.append(change.current)
})

# Start connection
client.connect()

AWAIT_STATE client.connection.state == ConnectionState.connected
  WITH timeout: 15 seconds

# Capture connection details from the first connection
first_connection_id = client.connection.id
first_connection_key = client.connection.key
ASSERT first_connection_id IS NOT null
ASSERT first_connection_key IS NOT null

# The client is CONNECTED now, so the next `connected` event can only come from the
# reconnection. Register for it straight away, before anything else can await.
reconnected = client.connection.once(ConnectionEvent.connected)

# RTN23a: the idle window is the maxIdleInterval from the connectionDetails of the
# CONNECTED received on this transport, plus realtimeRequestTimeout. Read maxIdleInterval
# from the CONNECTED frame in the proxy log rather than assuming a value. The sandbox
# currently advertises 15000, which makes the window 15000 + 5000 = 20000 ms.
log = session.get_log()
connected_frame = log.find(e =>
  e.type == "ws_frame" AND
  e.direction == "server_to_client" AND
  e.message.action == 4  # CONNECTED
)
max_idle_interval = connected_frame.message.connectionDetails.maxIdleInterval
# CD2h: 0 would mean the server allows unlimited inactivity, and nothing would time out
ASSERT max_idle_interval > 0
idle_window = max_idle_interval + realtime_request_timeout

# Nothing reaches the client after CONNECTED, so the client drops the transport
# idle_window later and reconnects at once (RTN15a). DISCONNECTED is transient, so don't
# AWAIT_STATE it: wait for the reconnection, and check the recorded sequence afterwards.
AWAIT reconnected
  WITH timeout: idle_window + 15 seconds
```

### Assertions

```pseudo
# RTN15c6: the resume succeeded, so the client is connected to the same connection
ASSERT client.connection.state == ConnectionState.connected
ASSERT client.connection.id == first_connection_id
ASSERT client.connection.key IS NOT null

# State sequence shows: connected -> disconnected -> reconnecting -> connected
ASSERT state_changes CONTAINS_IN_ORDER [
  ConnectionState.connecting,
  ConnectionState.connected,
  ConnectionState.disconnected,
  ConnectionState.connecting,
  ConnectionState.connected
]

# Proxy event log confirms two WebSocket connections
log = session.get_log()
ws_connects = log.filter(e => e.type == "ws_connect")
ASSERT ws_connects.length >= 2

# RTN15b1: the second connection resumes the first, using its connection key
ASSERT ws_connects[1].queryParams["resume"] == first_connection_key

# RTN23a: the client dropped the first transport itself. Neither the proxy nor the
# server closed it.
first_disconnect = log.find(e => e.type == "ws_disconnect")
ASSERT first_disconnect.initiator == "client"
ASSERT first_disconnect.timestamp < ws_connects[1].timestamp

# The proxy relayed no server frame between CONNECTED and the drop, so CONNECTED was the
# last activity the client saw and the idle window runs from it
relayed_after_connected = log.filter(e =>
  e.type == "ws_frame" AND
  e.direction == "server_to_client" AND
  e.timestamp > connected_frame.timestamp AND
  e.timestamp < first_disconnect.timestamp AND
  e.ruleMatched IS null
)
ASSERT relayed_after_connected.length == 0

# The drop came no sooner than the idle window. Both timestamps come from the proxy,
# which logs CONNECTED before relaying it and logs the disconnect after the client has
# closed, so the client's own idle interval lies inside this one.
drop_after_ms = milliseconds between connected_frame.timestamp and first_disconnect.timestamp
ASSERT drop_after_ms >= idle_window
```

---

## Integration Test Notes

### Timing Considerations

The RTN23a test takes about 20 seconds by design. RTN23a disconnects only after `maxIdleInterval + realtimeRequestTimeout` without activity. `maxIdleInterval` comes from the server: the sandbox advertises 15000 in `connectionDetails`. The test sets `realtimeRequestTimeout` to 5000, so the window is 20 seconds from the `CONNECTED` frame. Against the sandbox the client drops the transport about 20.1 seconds after `CONNECTED`, then resumes with the same `connectionId`. The test computes the window from the `maxIdleInterval` in the proxy log rather than hard-coding it, so it stays correct if the sandbox's value changes. The session `timeoutMs` (60000) and the outer test timeout must still leave room for it.

The unit tests in `heartbeat_test.md` use fake timers and short intervals for fast, deterministic testing of the same logic.

### Why suppressing `HEARTBEAT` starves every client

What the server sends an idle connection depends on the `heartbeats` param the client sent (RTN23b):

- **`heartbeats=true`, or the param omitted**: the server sends a `HEARTBEAT` `ProtocolMessage` every `maxIdleInterval` while the connection is otherwise idle. These are the frames the rule withholds. They appear in the proxy log with `ruleMatched` set but never reach the client.
- **`heartbeats=false`**: the server uses WebSocket ping frames instead. uts-proxy answers ping frames from the server itself and doesn't relay control frames to the client, so a client that sends `heartbeats=false` is starved through the proxy whether or not the rule is there.

In both cases the client receives nothing after `CONNECTED`, and RTN23a's idle timer is what ends the connection.

The test does not use the `delay_after_ws_connect` + `suppress_onwards` recipe from uts-proxy's API reference. In uts-proxy v0.3.0 the suppression it sets is session-wide and never cleared, despite the reference saying it applies to one connection, so the reconnection never receives `CONNECTED` and the client never recovers (ably/uts-proxy#5).

### Why Proxy Tests vs Unit Tests

These tests complement the unit tests in `heartbeat_test.md`:

1. **Real idle timeout**: the SDK's idle timer runs against the `maxIdleInterval` the real server advertises, and it is the timer, not a close frame or a dropped socket, that ends the transport
2. **Real reconnection**: the SDK reconnects through a real WebSocket to a real server and resumes the same connection
