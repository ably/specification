# Realtime Channel Pool Logging Tests

Spec points: `RCP12a`, `RCP12c`

## Test Type
Unit test with mocked WebSocket

## Mock WebSocket Infrastructure

See `realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification.

## Shared Helpers

See `channel_pool/helpers/pool_harness.md` for `setup_pool`, `fail_client` and `reconnect_client`.

## Purpose

The text and levels of the pool's log lines are SDK-specific (RCP12g), so this file tests only what holds in
every SDK: the pool logs through the client options' log handler, and never logs a credential. RCP12b and
RCP12d–RCP12f are recommendations about content, and have no UTS test.

---

## RCP12a, RCP12c - The pool logs through the log handler, without credentials

**Test ID**: `channel_pool/unit/RCP12c/no-credentials-in-logs-0`

| Spec | Requirement |
|------|-------------|
| RCP12a | The pool logs through the log level and handler of the client options |
| RCP12c | No line the pool logs contains an API key, a token, or a connection key |

The test drives the pool through the events it logs about: opening, binding a name, a client failing, a
scheduled reconnect, recovery, and closing. It then checks every captured line, including the pool clients'
own lines, since the harness cannot tell the pool's lines from its clients' portably. The secrets are the key
the clients use and the connection keys the mock assigns.

### Setup
```pseudo
enable_fake_timers()
lines = []
harness = setup_pool(
  size: 2,
  failedRetryTimeout: 1000,
  logLevel: <the SDK's most verbose level>,
  logHandler: (message, level) => lines.append(message)
)
```

### Test Steps
```pseudo
AWAIT harness.pool.open()
channel = harness.pool.get("chat")
AWAIT channel.publish(name: "e", data: "1")
fail_client(harness, 0)
fail_client(harness, 1)
harness.reject.clear()
ADVANCE_TIME(1000)
AWAIT_STATE harness.clients[0].connection.state == ConnectionState.connected
AWAIT_STATE harness.clients[1].connection.state == ConnectionState.connected
AWAIT channel.publish(name: "e", data: "2")
channel.release()
AWAIT harness.pool.close()
```

### Assertions
```pseudo
ASSERT lines.length > 0
FOR line IN lines:
  ASSERT line NOT CONTAINS "keySecret"
  ASSERT line NOT CONTAINS "appId.keyId:keySecret"
  ASSERT line NOT CONTAINS "connection-key-0"
  ASSERT line NOT CONTAINS "connection-key-1"
```

An SDK whose `RealtimeClient` itself logs a connection key at its most verbose level fails this test for a
reason outside the pool. It may restrict the assertions to the lines the pool logs, if it can identify them,
and should record the client's own leak as a deviation of that client.
