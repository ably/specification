# Realtime Connection Failures Integration Tests

Spec points: `RTN14a`, `RTN14g`

## Test Type
Integration test against Ably sandbox

## Purpose

End-to-end verification that the server rejects invalid credentials with the
correct error codes and the SDK transitions to the expected state. Complements
the unit tests which verify client-side state machine behavior with mocked
transports.

## Sandbox Setup

No app is provisioned for the whole file. RTN14a connects with credentials for an
application that does not exist, and RTN14g provisions and deletes its own app.

---

## RTN14a - Invalid API key causes FAILED

**Test ID**: `realtime/integration/RTN14a/invalid-key-failed-0`

| Spec | Requirement |
|------|-------------|
| RTN14a | If an API key is invalid, the connection transitions to FAILED |

**Spec requirement:** When connecting with an invalid API key, the server sends
an ERROR ProtocolMessage and the connection transitions to the FAILED state with
the error set on Connection#errorReason.

### Setup
```pseudo
client = Realtime(options: ClientOptions(
  key: "invalid.key:secret",
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == FAILED
  WITH timeout: 15s
```

### Assertions
```pseudo
ASSERT client.connection.state == FAILED
ASSERT client.connection.errorReason IS NOT NULL
ASSERT client.connection.errorReason.code == 40005 OR client.connection.errorReason.code == 40101
ASSERT client.connection.errorReason.statusCode == 401 OR client.connection.errorReason.statusCode == 404

CLOSE_CLIENT(client)
```

---

## RTN14g - Key of a deleted app causes FAILED

**Test ID**: `realtime/integration/RTN14g/revoked-key-failed-0`

| Spec | Requirement |
|------|-------------|
| RTN14g | An ERROR ProtocolMessage with an empty channel for reasons other than token error causes FAILED |

**Spec requirement:** When connecting with a key that belongs to a deleted app, the
server sends a non-token ERROR and the connection transitions to FAILED.

The key is one the server issued: the test provisions an app, captures its key and
deletes the app before connecting. The sandbox has no endpoint for revoking a key,
so this covers the deleted-app half of the requirement only.

Note: the server answers a deleted app's key with either `40300` / `403`
("Application ... disabled") or `40400` / `404` ("No application found"), and a
test cannot choose which. Each server instance caches the apps it has served. An
instance that has the app cached marks it deleted and returns `40300`. An instance
that does not have it looks the app up, finds nothing and returns `40400`. Which
instance answers a connection attempt is up to the load balancer, so the
assertions accept either pair. Both are non-token errors, so RTN14g applies to
both.

### Setup
```pseudo
doomed = parse_json(POST https://sandbox.realtime.ably-nonprod.net/apps
  WITH body from ably-common/test-resources/test-app-setup.json)
doomed_key = doomed.keys[0].key_str

response = DELETE https://sandbox.realtime.ably-nonprod.net/apps/{doomed.app_id}
  WITH Authorization: Basic {doomed_key}
ASSERT response.status == 204

client = Realtime(options: ClientOptions(
  key: doomed_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))
```

### Test Steps
```pseudo
client.connect()
AWAIT_STATE client.connection.state == FAILED
  WITH timeout: 15s
```

### Assertions
```pseudo
ASSERT client.connection.state == FAILED
ASSERT client.connection.errorReason IS NOT NULL
ASSERT (client.connection.errorReason.code == 40300 AND client.connection.errorReason.statusCode == 403)
    OR (client.connection.errorReason.code == 40400 AND client.connection.errorReason.statusCode == 404)

CLOSE_CLIENT(client)
```
