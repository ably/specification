# Channel Pool Test Harness

Shared setup for the realtime channel pool unit tests in `uts/channel_pool/unit/`. The feature spec is
[`specifications/channel-pool-features.md`](../../../specifications/channel-pool-features.md) (spec prefix `RCP`).

## Mock WebSocket Infrastructure

See `realtime/unit/helpers/mock_websocket.md` for the full Mock WebSocket Infrastructure specification,
and `rest/unit/helpers/mock_http.md` for the Mock HTTP client used by the `getMessage` tests.

One mock is installed for the whole test, and every pool client connects through it. The harness tells
the pool clients apart by the connection each message arrives on, so it relies on two capabilities of the
mock that `mock_websocket.md` does not yet name:

- **`onMessageFromClient: (msg, conn)`**: the handler receives the `PendingConnection` the message was sent
  on, as well as the message.
- **Per-connection injection**: `conn.send_to_client(...)`, `conn.send_to_client_and_close(...)` and
  `conn.simulate_disconnect()` act on that one connection, rather than on `mock_ws.active_connection`,
  which is ambiguous when several clients are connected.

## Constructing the pool

The unit tests are white-box in one respect: they construct the pool through an SDK-internal seam that takes
the function the pool calls to create pool client `i` ([RCP5c](../../../specifications/channel-pool-features.md#RCP5c)).
The harness's factory creates an ordinary `Realtime` client whose `transportParams` ([RTC1f](../../../specifications/features.md#RTC1f))
tag every connection attempt with the client's index, so that the mock can attribute each attempt and each
message to a pool client. The factory also records each client it creates, so that tests can inspect a pool
client's connection and channels.

How the seam is exposed is SDK-specific: an internal constructor, a test-only export, or dependency injection.
Tests of the public factory itself ([RCP3](../../../specifications/channel-pool-features.md#RCP3),
[RCP5c1](../../../specifications/channel-pool-features.md#RCP5c1)) use `createRealtimeChannelPool` instead, and say so.

## Standard harness

```pseudo
FATAL_ERROR = ErrorInfo(code: 40101, statusCode: 401, message: "Invalid credentials")

FUNCTION client_index(conn):
  RETURN int(conn.url.query["poolClient"])

FUNCTION setup_pool(size?, failedRetryTimeout?, queueMessages?: true, logLevel?, logHandler?):
  harness = {
    pool: null,
    clients: [],          # pool clients, in index order, as the factory created them
    connections: {},      # index -> latest PendingConnection of that client
    attempts: [],         # client index of every connection attempt, in order
    sent: [],             # { client, msg } for every ProtocolMessage a client sent
    refuse: Set(),        # clients whose connection attempts are refused
    reject: Set(),        # clients whose connection attempts get a fatal ERROR
    hold: Set(),          # clients whose connection attempts get no response until released
    held: {},             # index -> PendingConnection being held
    hold_acks: false,     # while true, ACKs are queued until release_acks()
    pending_acks: []
  }

  mock_ws = MockWebSocket(
    onConnectionAttempt: (conn) => {
      i = client_index(conn)
      harness.attempts.append(i)
      harness.connections[i] = conn
      IF i IN harness.reject:
        conn.respond_with_error(ProtocolMessage(action: ERROR, error: FATAL_ERROR))
      ELSE IF i IN harness.refuse:
        conn.respond_with_refused()
      ELSE IF i IN harness.hold:
        harness.held[i] = conn
      ELSE:
        conn.respond_with_success(ProtocolMessage(
          action: CONNECTED,
          connectionId: "connection-" + i,
          connectionDetails: ConnectionDetails(connectionKey: "connection-key-" + i)
        ))
    },
    onMessageFromClient: (msg, conn) => {
      i = client_index(conn)
      harness.sent.append({ client: i, msg: msg })
      IF msg.action == MESSAGE OR msg.action == ANNOTATION:
        items = msg.messages ?? msg.annotations
        ack = () => conn.send_to_client(ProtocolMessage(
          action: ACK,
          msgSerial: msg.msgSerial,
          count: 1,
          res: [{ serials: items.map((_, n) => "serial-" + i + "-" + n) }]
        ))
        IF harness.hold_acks:
          harness.pending_acks.append(ack)
        ELSE:
          ack()
    }
  )
  install_mock(mock_ws)

  harness.pool = create_pool_with_client_factory(
    create_client: (index) => {
      client = Realtime(options: ClientOptions(
        key: "appId.keyId:keySecret",
        useBinaryProtocol: false,
        queueMessages: queueMessages,
        logLevel: logLevel,
        logHandler: logHandler,
        transportParams: { "poolClient": index }
      ))
      harness.clients.append(client)
      RETURN client
    },
    poolOptions: RealtimeChannelPoolOptions(size: size, failedRetryTimeout: failedRetryTimeout)
  )
  RETURN harness
```

`size` and `failedRetryTimeout` are passed only when the test gives them, so that the pool's defaults apply
otherwise.

### Harness functions

```pseudo
# Release every held ACK, in the order the messages were sent.
FUNCTION release_acks(harness):
  acks = harness.pending_acks
  harness.pending_acks = []
  FOR ack IN acks: ack()

# Answer a held connection attempt with CONNECTED.
FUNCTION release_held(harness, i):
  harness.hold.remove(i)
  harness.held[i].respond_with_success(ProtocolMessage(
    action: CONNECTED,
    connectionId: "connection-" + i,
    connectionDetails: ConnectionDetails(connectionKey: "connection-key-" + i)
  ))

# The indexes of the clients that sent each MESSAGE on a channel, in the order they were sent.
FUNCTION clients_for(harness, channel_name):
  RETURN harness.sent
    .filter(s => s.msg.action == MESSAGE AND s.msg.channel == channel_name)
    .map(s => s.client)

# The number of connection attempts a client has made.
FUNCTION attempts_of(harness, i):
  RETURN harness.attempts.filter(a => a == i).length

# Drop a connected client's connection, refusing its reconnection attempts.
FUNCTION disconnect_client(harness, i):
  harness.refuse.add(i)
  harness.connections[i].simulate_disconnect()
  AWAIT_STATE harness.clients[i].connection.state == ConnectionState.disconnected

# Fail a client's connection with a fatal ERROR, rejecting its later attempts too.
FUNCTION fail_client(harness, i):
  harness.reject.add(i)
  harness.connections[i].send_to_client_and_close(ProtocolMessage(action: ERROR, error: FATAL_ERROR))
  AWAIT_STATE harness.clients[i].connection.state == ConnectionState.failed

# Let a client connect again, after disconnect_client or fail_client.
FUNCTION reconnect_client(harness, i):
  harness.refuse.remove(i)
  harness.reject.remove(i)
  harness.clients[i].connection.connect()
  AWAIT_STATE harness.clients[i].connection.state == ConnectionState.connected

# The number of reconnects the pool has scheduled (RCP10a) and neither run nor cancelled.
FUNCTION pending_reconnects(harness):
  RETURN <the pool's scheduled reconnects; see below>
```

The pool's timers are internal to it, so `pending_reconnects` reads them by whatever means the SDK's test
infrastructure allows: the fake timer facility's pending timers, where the pool schedules through one that
nothing else in the test uses, or the pool's internal record of its scheduled reconnects. It is the only way
to observe [RCP6c](../../../specifications/channel-pool-features.md#RCP6c), since a reconnect left scheduled
after `close` takes no action when it falls due ([RCP10b](../../../specifications/channel-pool-features.md#RCP10b)).

`disconnect_client` awaits the `DISCONNECTED` state directly rather than recording state changes: a client
whose reconnection attempts are refused stays `DISCONNECTED` until its `disconnectedRetryTimeout`, so the state
is not transient here. A test that runs long enough for the retry to fire must use fake timers.

### Channel objects on a pool client

Tests check that the pool released a name's channel object from a client ([RCP9f](../../../specifications/channel-pool-features.md#RCP9f),
[RCP11b](../../../specifications/channel-pool-features.md#RCP11b)) through the client's channel collection:

```pseudo
FUNCTION has_channel(client, channel_name):
  RETURN channel_name IN client.channels   # RTS2: whether the collection holds a channel of that name
```

`has_channel` must not create the channel, so it cannot be rendered as `client.channels.get(name)`.

## Timers

The failed-client reconnect ([RCP10](../../../specifications/channel-pool-features.md#RCP10)) is a timer of the
pool's own. The tests use `enable_fake_timers()` and `ADVANCE_TIME(failedRetryTimeout)`. An SDK whose pool
timer cannot be faked may render this with a short `failedRetryTimeout` and `poll_until`, as the third approach
of *Timer Mocking* in `docs/writing-test-specs.md` allows; it should say so in the derived test file.
