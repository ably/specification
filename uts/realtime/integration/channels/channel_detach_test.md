# Realtime Channel Detach Integration Tests

Spec points: `RTL5`, `RTL5d`, `RTL5i`, `RTL4h`

## Test Type
Integration test against Ably sandbox

## Purpose

End-to-end verification that detach requests are accepted by the server and
produce the correct state transitions, including detach requests made while an
attach is pending (RTL5i) and attach and detach requests interleaved in quick
succession (RTL4h, RTL5i). A DETACHED reply to a client-requested detach must
never be mistaken for a server-initiated detach (RTL13), which would move the
channel to SUSPENDED. The attach-side counterparts of the interleaving tests
are in `channel_attach_test.md`.

> **Implementation note:** The specification says that a request made while
> another is pending is performed after the pending request completes (RTL4h,
> RTL5i), but not what the earlier, overtaken calls settle with, nor whether
> several queued requests of the same kind are coalesced. Some implementations
> resolve every call, others reject a call that a later call made redundant (for
> example with a "superseded" error), and an implementation that queues every
> call literally sends one protocol message per call and passes through extra
> channel states. The tests below assert only what holds for all of these: the
> final channel state, that the channel never enters SUSPENDED or FAILED, and
> that the last call made resolves, plus, where RTL4h/RTL5i mandate it, the
> state sequence. Tests use `SETTLE(future)` (see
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

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

---

## RTL5d - Detach succeeds

**Test ID**: `realtime/integration/RTL5d/detach-succeeds-0`

| Spec | Requirement |
|------|-------------|
| RTL5d | A DETACH ProtocolMessage is sent, state transitions to DETACHING, then DETACHED on confirmation |

**Spec requirement:** When detach() is called on an attached channel, the SDK
sends a DETACH protocol message. The server responds with DETACHED and the
channel transitions to the DETACHED state.

### Setup
```pseudo
channel_name = "detach-RTL5d-" + random_id()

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
```

### Test Steps
```pseudo
AWAIT channel.detach()
```

### Assertions
```pseudo
ASSERT channel.state == DETACHED

CLOSE_CLIENT(client)
```

---

## RTL5d - Detach passes through DETACHING to DETACHED without error

**Test ID**: `realtime/integration/RTL5d/detach-no-error-1`

| Spec | Requirement |
|------|-------------|
| RTL5d | A DETACH ProtocolMessage is sent, state transitions to DETACHING, then DETACHED on confirmation |

**Spec requirement:** A detach of an attached channel resolves, and the channel
passes through DETACHING to DETACHED, without entering SUSPENDED or FAILED.

> **Implementation note:** The server's DETACHED carries no error. Some
> implementations record a default reason (for example "Channel detached") in
> `channel.errorReason` or in the DETACHED state change, others leave it null.
> This is implementation-dependent and is not asserted.

### Setup
```pseudo
channel_name = "detach-RTL5d-clean-" + random_id()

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
AWAIT channel.detach()
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

ASSERT channel.state == DETACHED
ASSERT states == [DETACHING, DETACHED]
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL5i - Detach while attaching waits for the attach

**Test ID**: `realtime/integration/RTL5i/detach-while-attaching-0`

| Spec | Requirement |
|------|-------------|
| RTL5i | If the channel is in a pending state ATTACHING, the detach is performed after the pending attach completes |

**Spec requirement:** If detach() is called while the channel is ATTACHING, the
detach is performed after the pending attach completes. The DETACH is therefore
sent only once the channel is ATTACHED, so that the server never answers a
detach while the attach is still outstanding.

### Setup
```pseudo
channel_name = "detach-while-attaching-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
ASSERT channel.state == INITIALIZED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
# Do not await the attach before calling detach
attach_future = channel.attach()
detach_future = channel.detach()

detach_error = SETTLE(detach_future)
attach_error = SETTLE(attach_future)
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

ASSERT detach_error IS NULL
# attach_error is implementation-dependent (see the implementation note at the top of this file)
ASSERT channel.state == DETACHED
# The channel attached first, and only then detached
ASSERT states == [ATTACHING, ATTACHED, DETACHING, DETACHED]
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL5i - Several detaches while attaching

**Test ID**: `realtime/integration/RTL5i/detaches-while-attaching-1`

| Spec | Requirement |
|------|-------------|
| RTL5i | If the channel is in a pending state ATTACHING, the detach is performed after the pending attach completes |

**Spec requirement:** Several detach() calls made while the channel is ATTACHING
are performed after the pending attach completes: the last call completes, and
the channel ends in the state the calls asked for (DETACHED).

> **Implementation note:** The state sequence below is the same whether the
> implementation coalesces the detaches or queues each one: once the first
> detach has completed the channel is DETACHED, and a detach on a DETACHED
> channel does nothing (RTL5a).

### Setup
```pseudo
channel_name = "detaches-while-attaching-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
ASSERT channel.state == INITIALIZED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
attach_future = channel.attach()
detach_futures = [channel.detach(), channel.detach(), channel.detach()]

detach_errors = map(detach_futures, (f) => SETTLE(f))
attach_error = SETTLE(attach_future)
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

# detach_errors[0..1] and attach_error are implementation-dependent (see the
# implementation notes at the top of this file and below)
ASSERT detach_errors[2] IS NULL
ASSERT channel.state == DETACHED
ASSERT states == [ATTACHING, ATTACHED, DETACHING, DETACHED]
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL4h, RTL5i - Detach, attach, detach, attach from attached

**Test ID**: `realtime/integration/RTL4h/detach-attach-detach-attach-3`

| Spec | Requirement |
|------|-------------|
| RTL4h, RTL5i | Attach and detach requests made while a request is pending are performed after it completes |

**Spec requirement:** Interleaved attach() and detach() calls made in quick
succession on an attached channel leave the channel in the state the last call
asked for (ATTACHED). A DETACHED reply to one of the client-requested detaches
must not be treated as a server-initiated detach (RTL13) of a later attach, so
the channel never enters SUSPENDED.

> **Implementation note:** An implementation may skip the intermediate
> requests (the state changes are then DETACHING, DETACHED, ATTACHING,
> ATTACHED), or queue every call literally (the state changes then repeat).
> Both are acceptable; the exact state sequence is not asserted.

### Setup
```pseudo
channel_name = "detach-attach-detach-attach-" + random_id()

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
# Do not await any call before making the next
futures = [channel.detach(), channel.attach(), channel.detach(), channel.attach()]

errors = map(futures, (f) => SETTLE(f))
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

# errors[0..2] are implementation-dependent (see the implementation note at the top of this file)
ASSERT errors[3] IS NULL
ASSERT channel.state == ATTACHED
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```

---

## RTL4h, RTL5i - Attach, detach, attach, detach from initialized

**Test ID**: `realtime/integration/RTL5i/attach-detach-attach-detach-2`

| Spec | Requirement |
|------|-------------|
| RTL4h, RTL5i | Attach and detach requests made while a request is pending are performed after it completes |

**Spec requirement:** Interleaved attach() and detach() calls made in quick
succession on a new channel leave the channel in the state the last call asked
for (DETACHED), without entering SUSPENDED.

> **Implementation note:** The first attach is always performed, so the
> channel passes through ATTACHING and ATTACHED before the detach (ATTACHING,
> ATTACHED, DETACHING, DETACHED). An implementation that queues every call
> literally passes through further states; the exact sequence is not asserted.

### Setup
```pseudo
channel_name = "attach-detach-attach-detach-" + random_id()

client = Realtime(options: ClientOptions(
  key: api_key,
  endpoint: "nonprod:sandbox",
  autoConnect: false,
  useBinaryProtocol: false
))

client.connect()
AWAIT_STATE client.connection.state == CONNECTED

channel = client.channels.get(channel_name)
ASSERT channel.state == INITIALIZED

# Record every channel state change from now on
state_changes = []
channel.on().listen((change) => state_changes.append(change))
```

### Test Steps
```pseudo
futures = [channel.attach(), channel.detach(), channel.attach(), channel.detach()]

errors = map(futures, (f) => SETTLE(f))
```

### Assertions
```pseudo
states = map(state_changes, (c) => c.current)

# errors[0..2] are implementation-dependent (see the implementation note at the top of this file)
ASSERT errors[3] IS NULL
ASSERT channel.state == DETACHED
ASSERT SUSPENDED NOT IN states
ASSERT FAILED NOT IN states
CLOSE_CLIENT(client)
```
