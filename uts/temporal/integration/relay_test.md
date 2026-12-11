# Relay Integration Test

Spec points: `TMPR6`, `TMPR8f`, `TMPRA4c`, `TMPRD4a`, `TMPRW5b`

## Test Type

Integration test against the Ably sandbox, with a Temporal test environment and the language SDK's Workflow Streams. The worker registers `AblyRelayPlugin` with a realtime channel pool connected to the sandbox, the relay workflow, and a source workflow defined by the test. Sandbox provisioning is as in `temporal_http_test.md`.

```pseudo
pool = RealtimeChannelPool(clientOptions: { key: api_key, endpoint: "nonprod:sandbox" })
worker plugins: [AblyRelayPlugin(pool: pool, adapters: { "events": publishPerEvent() })]
rest = Rest(options: ClientOptions(key: api_key, endpoint: "nonprod:sandbox"))
```

The pool is closed after the test.

---

## TMPR8f - Relay a stream to a channel end to end

**Test ID**: `temporal/integration/TMPR8f/relay-end-to-end-0`

| Spec | Requirement |
|------|-------------|
| TMPR6 | `startAblyRelay` starts the relay |
| TMPRA4c, TMPRD4a | Each event on a route topic is published as a message named after the topic, in stream order |
| TMPRW5b, TMPR8f | `complete()` resolves `succeeded` once every event before it has been relayed |

### Setup
```pseudo
channel_name = "temporal-relay-" + random_id()

source_workflow(channel_name):
  stream = WorkflowStream()
  relay = AWAIT startAblyRelay(stream, { routes: [{ topics: ["agent"], adapter: "events", channel: channel_name }] })
  FOR i IN 0..2:
    stream.topic("agent").publish({ "n": i })
  stream.topic("other").publish("not routed")
  RETURN AWAIT relay.complete()
```

### Test Steps
```pseudo
result = AWAIT env.execute(source_workflow, channel_name)
history = poll_until(() => AWAIT rest.channels.get(channel_name).history(direction: "forwards"),
                     page => page.items.length >= 3, timeout: 10 seconds)
```

### Assertions
```pseudo
ASSERT result.status == "succeeded"
ASSERT result.routes == [{ channel: channel_name, topics: ["agent"], status: "completed", skipped: 0 }]
ASSERT history.items.map(m => m.name) == ["agent", "agent", "agent"]
ASSERT history.items.map(m => m.data) == [{ "n": 0 }, { "n": 1 }, { "n": 2 }]
```

Note: `complete()` resolves once the adapter has closed, which waits for the publishes to be acknowledged. The poll covers the delay before history shows them. The relay workflow completes by itself once its activity finds that the source has closed (TMPRA7c).
