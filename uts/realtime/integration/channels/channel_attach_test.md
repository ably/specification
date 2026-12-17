# Realtime Channel Attach Integration Tests

Spec points: `RTL4`, `RTL4c`, `RTL4h`, `RTL14`

## Test Type
Integration test against Ably sandbox

## Purpose

End-to-end verification that channel attach protocol messages are accepted by
the server and produce the correct state transitions, including attach requests
made while a detach is pending (RTL4h). Also verifies that attaching to a
channel with insufficient capability produces the correct error. The detach
tests (RTL5d, RTL5i) are in `channel_detach_test.md`.

> **Implementation note:** The specification says that a request made while
> another is pending is performed after the pending request completes (RTL4h),
> but not what the earlier, overtaken calls settle with, nor whether several
> queued requests of the same kind are coalesced. Some implementations resolve
> every call, others reject a call that a later call made redundant (for example
> with a "superseded" error), and an implementation that queues every call
> literally sends one protocol message per call and passes through extra channel
> states. The RTL4h tests below assert only what holds for all of these, plus,
> where RTL4h mandates it, the state sequence. Tests use `SETTLE(future)` (see
> `docs/writing-test-specs.md`) to wait for a call without failing if it is
> rejected.

## Sandbox Setup

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str
  app_id = app_config.app_id

  # Key at index 1 is restricted to the "cansubscribe:*", "canpublish:*",
  # "canpublish:andpresence", "pushenabled:*" and "pushenabled:admin:*"
  # channels; it grants nothing on any other channel
  restricted_key = app_config.keys[1].key_str

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

---

## RTL4c - Attach succeeds

**Test ID**: `realtime/integration/RTL4c/attach-succeeds-0`

| Spec | Requirement |
|------|-------------|
| RTL4c | An ATTACH ProtocolMessage is sent, state transitions to ATTACHING, then ATTACHED on confirmation |

**Spec requirement:** When attach() is called on a channel, the SDK sends an
ATTACH protocol message. The server responds with ATTACHED and the channel
transitions to the ATTACHED state.

### Setup
```pseudo
channel_name = "attach-RTL4c-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED
```

### Test Steps
```pseudo
channel = client.channels.get(channel_name)
ASSERT channel.state == INITIALIZED

AWAIT channel.attach()
```

### Assertions
```pseudo
ASSERT channel.state == ATTACHED
ASSERT channel.errorReason IS NULL

CLOSE_CLIENT(client)
```

---

## RTL14 - Insufficient capability causes channel FAILED

**Test ID**: `realtime/integration/RTL14/insufficient-capability-failed-0`

| Spec | Requirement |
|------|-------------|
| RTL14 | A channel-scoped ERROR transitions the channel to FAILED |

**Spec requirement:** When a client with restricted capabilities attempts to
attach to a channel for which it lacks permission, the server responds with a
channel-scoped ERROR and the channel transitions to FAILED with the appropriate
error code.

The channel name is outside every channel the restricted key's capability
names, so the key grants no operation on it at all, attach included. (A key
that can attach but lacks `publish` is a different case: the attach succeeds
and the publish is refused with a NACK; see
`realtime/integration/RTN7a/publish-without-capability-nacked-0` in
`channel_publish_test.md`.)

### Setup
```pseudo
# Outside every channel the restricted key's capability names
channel_name = "attach-RTL14-" + random_id()

client = Realtime(options: ClientOptions(
  key: restricted_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED
```

### Test Steps
```pseudo
channel = client.channels.get(channel_name)

# The server answers the ATTACH with a channel-scoped ERROR
AWAIT channel.attach() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40160
ASSERT error.statusCode == 401

# The channel transitioned to FAILED with errorReason set
ASSERT channel.state == FAILED
ASSERT channel.errorReason IS NOT NULL
ASSERT channel.errorReason.code == 40160
ASSERT channel.errorReason.statusCode == 401

# Connection should remain connected (channel-scoped error)
ASSERT client.connection.state == CONNECTED

CLOSE_CLIENT(client)
```

---

## RTL4h - Attach while detaching waits for the detach

**Test ID**: `realtime/integration/RTL4h/attach-while-detaching-0`

| Spec | Requirement |
|------|-------------|
| RTL4h | If the channel is in a pending state DETACHING, the attach is performed after the pending detach completes |

**Spec requirement:** If attach() is called while the channel is DETACHING, the
attach is performed after the pending detach completes. The server's DETACHED
reply to the first detach must not be mistaken for a server-initiated detach
(RTL13) of the new attach, so the channel never enters SUSPENDED.

> **Implementation note:** The detach future may legitimately be rejected as
> superseded in some implementations (since the intent has changed to attach),
> while others resolve it. Both outcomes are acceptable, so the test uses
> `SETTLE(detach_future)`. The channel must still end ATTACHED.

### Setup
```pseudo
channel_name = "attach-while-detaching-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
AWAIT channel.attach()
ASSERT channel.state == ATTACHED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
# Do not await the detach before calling attach
detach_future = channel.detach()
attach_future = channel.attach()

detach_error = SETTLE(detach_future)
AWAIT attach_future
```

### Assertions
```pseudo
# detach_error is implementation-dependent (see the implementation note above)
states = map(state_changes, (c) => c.current)

ASSERT channel.state == ATTACHED
ASSERT states == [DETACHING, DETACHED, ATTACHING, ATTACHED]
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL4h - Several attaches while detaching

**Test ID**: `realtime/integration/RTL4h/attaches-while-detaching-1`

| Spec | Requirement |
|------|-------------|
| RTL4h | If the channel is in a pending state DETACHING, the attach is performed after the pending detach completes |

**Spec requirement:** Several attach() calls made while the channel is DETACHING
are performed after the detach completes: the last call completes, and the
channel ends in the state the calls asked for (ATTACHED).

> **Implementation note:** The queued attaches are performed one after another
> once the detach completes; an attach that finds the channel already ATTACHED
> does nothing (RTL4a), so the state sequence is the same whether the
> implementation coalesces the attaches or queues each one. If an
> implementation rejects the detach future, handle it as in the previous test.

### Setup
```pseudo
channel_name = "attaches-while-detaching-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
AWAIT channel.attach()
ASSERT channel.state == ATTACHED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
detach_future = channel.detach()
attach_futures = [channel.attach(), channel.attach(), channel.attach()]

detach_error = SETTLE(detach_future)
attach_errors = map(attach_futures, (f) => SETTLE(f))
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

# detach_error and attach_errors[0..1] are implementation-dependent (see the
# implementation notes above and below)
ASSERT attach_errors[2] IS NULL
ASSERT channel.state == ATTACHED
ASSERT states == [DETACHING, DETACHED, ATTACHING, ATTACHED]
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL4h, RTL5i - Detach, attach, detach in quick succession

**Test ID**: `realtime/integration/RTL4h/detach-attach-detach-2`

| Spec | Requirement |
|------|-------------|
| RTL4h | If the channel is in a pending state DETACHING, the attach is performed after the pending detach completes |
| RTL5i | If the channel is in a pending state ATTACHING, the detach is performed after the pending attach completes |

**Spec requirement:** Interleaved detach(), attach() and detach() calls made in
quick succession leave the channel in the state the last call asked for
(DETACHED), without error. The attach in the middle is overtaken by the later
detach; it is not reported as a channel failure and the channel does not enter
SUSPENDED.

> **Implementation note:** The settlement of the attach in the middle is
> implementation-defined: it may be rejected as superseded by the later detach
> (it must not be rejected because the channel failed or was suspended), or it
> may resolve if the implementation performs the attach before the final
> detach. An implementation that performs it passes through ATTACHING and
> ATTACHED before the final DETACHING and DETACHED, whereas one that discards it
> does not enter ATTACHING at all. The exact state sequence is not asserted.

### Setup
```pseudo
channel_name = "detach-attach-detach-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
AWAIT channel.attach()
ASSERT channel.state == ATTACHED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
detach_1 = channel.detach()
attach_future = channel.attach()
detach_2 = channel.detach()

detach_2_error = SETTLE(detach_2)
detach_1_error = SETTLE(detach_1)
attach_error = SETTLE(attach_future)
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

ASSERT detach_2_error IS NULL
# detach_1_error and attach_error are implementation-dependent (see the implementation note above)
ASSERT channel.state == DETACHED
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```
