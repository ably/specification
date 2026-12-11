# Worker Plugin Tests

Spec points: `TMPA1d`, `TMPA2`, `TMPW1b`, `TMPW1c`, `TMPW1d`, `TMPW1e`, `TMPRA1b`, `TMPRA1d`

## Test Type

Unit test. The plugins are constructed directly, and their activities are read from the worker options they configure.

```pseudo
# The activities that `plugin` adds to a worker's options, as Temporal would apply them.
configured_activities(plugin) => plugin.configureWorker(WorkerOptions(taskQueue: "test", activities: {})).activities
```

---

## TMPA2 - Activity names

**Test ID**: `temporal/unit/TMPA2/activity-names-0`

| Spec | Requirement |
|------|-------------|
| TMPA1d | The names are exported as `ActivityNames` |
| TMPA2 | Every name starts with `ably.`; the full list |

### Assertions
```pseudo
names = values(ActivityNames)
ASSERT names.every(n => n STARTS WITH "ably.")
ASSERT set(names) == set([
  "ably.channel.publish", "ably.channel.history", "ably.channel.status", "ably.channel.getMessage",
  "ably.channel.updateMessage", "ably.channel.deleteMessage", "ably.channel.appendMessage",
  "ably.channel.patchMessage", "ably.channel.getMessageVersions", "ably.channel.presence.get",
  "ably.channel.presence.history", "ably.channel.annotations.publish", "ably.channel.annotations.delete",
  "ably.channel.annotations.get", "ably.channel.object.get", "ably.channel.object.publish",
  "ably.time", "ably.request", "ably.batchPublish", "ably.batchPresence",
  "ably.push.admin.publish", "ably.push.admin.createApnsBroadcast",
  "ably.push.admin.liveActivity.start", "ably.push.admin.liveActivity.update", "ably.push.admin.liveActivity.end",
  "ably.push.admin.deviceRegistrations.save", "ably.push.admin.deviceRegistrations.get",
  "ably.push.admin.deviceRegistrations.list", "ably.push.admin.deviceRegistrations.remove",
  "ably.push.admin.deviceRegistrations.removeWhere", "ably.push.admin.channelSubscriptions.save",
  "ably.push.admin.channelSubscriptions.list", "ably.push.admin.channelSubscriptions.listChannels",
  "ably.push.admin.channelSubscriptions.remove", "ably.push.admin.channelSubscriptions.removeWhere"
])
```

Note: an implementation whose REST client lacks `createApnsBroadcast` and `liveActivity` omits those three names.

---

## TMPW1c - The plugin registers every Ably activity

**Test ID**: `temporal/unit/TMPW1c/registers-activities-0`

| Spec | Requirement |
|------|-------------|
| TMPW1c | The plugin registers the activities of `createActivities` |
| TMPW1e | Its name is `AblyHttpPlugin` |

### Test Steps
```pseudo
plugin = AblyHttpPlugin(clientOptions: { key: "appId.keyId:keySecret" })
activities = configured_activities(plugin)
```

### Assertions
```pseudo
ASSERT set(keys(activities)) == set(values(ActivityNames))
ASSERT plugin.name == "AblyHttpPlugin"
```

---

## TMPW1b - Invalid clientOptions

**Test ID**: `temporal/unit/TMPW1b/invalid-client-options-0`

**Spec requirement:** The constructor throws the language's invalid-argument error if `clientOptions` is not an object, or is an array.

### Test Steps
```pseudo
FOR options IN [{}, { clientOptions: null }, { clientOptions: "key" }, { clientOptions: [] }]:
  AblyHttpPlugin(options) FAILS WITH error
  ASSERT error IS the language's invalid-argument error     # TypeError in JavaScript
```

---

## TMPW1d - The plugin's client abandons a request when the activity is cancelled

**Test ID**: `temporal/unit/TMPW1d/abandon-on-cancel-0`

**Spec requirement:** The client the plugin creates abandons the request in progress, and tries no further host, once Temporal cancels the activity.

### Setup
```pseudo
# An HTTP endpoint that never responds, which the plugin's client reaches. How the client is pointed
# at it is implementation-specific: for example `endpoint`, `port` and `tls: false` in clientOptions,
# with fallback hosts that point at the same endpoint.
server = hanging_http_server()
# RSA1 refuses Basic auth over a connection without TLS, so an SDK that enforces it authenticates
# with a token instead, such as `token: "a-token"`, so that the request reaches the server.
plugin = AblyHttpPlugin(clientOptions: { key: "appId.keyId:keySecret", ...options_for(server), httpRequestTimeout: 60000 })
activities = configured_activities(plugin)
```

### Test Steps
```pseudo
pending = run_activity(activities["ably.channel.publish"], { "channel": "chat", "messages": [{ "name": "e" }] })
poll_until(() => server.requests.length == 1)
observations.cancel("CANCELLED")
AWAIT pending FAILS WITH failure WITH timeout: 5 seconds
```

### Assertions
```pseudo
ASSERT failure IS the Temporal cancellation failure
ASSERT server.requests.length == 1          # no fallback host was tried
ASSERT server.open_requests == 0            # the request was abandoned
```

---

## TMPRA1b - Invalid relay plugin options

**Test ID**: `temporal/unit/TMPRA1b/invalid-relay-options-0`

| Spec | Requirement |
|------|-------------|
| TMPRA1b | The constructor throws for a `pool` without `get`, `adapters` that is not an object, or an adapter that is not a function |
| TMPRA1 | The plugin registers `ably.relay.route` |
| TMPRA1d | Its name is `AblyRelayPlugin` |

### Test Steps
```pseudo
pool = FakePool()
FOR options IN [
  { adapters: { events: publishPerEvent() } },
  { pool: OBJECT_WITHOUT_GET, adapters: { events: publishPerEvent() } },
  { pool: pool },
  { pool: pool, adapters: [] },
  { pool: pool, adapters: { events: "publishPerEvent" } }
]:
  AblyRelayPlugin(options) FAILS WITH error
  ASSERT error IS the language's invalid-argument error
```

`OBJECT_WITHOUT_GET` is an object that has no `get` method: `{}` in JavaScript, but not a Python dict or a
Java `Map`, which have one. For example `object()` in Python.

```pseudo

plugin = AblyRelayPlugin(pool: pool, adapters: { events: publishPerEvent() })
```

### Assertions
```pseudo
ASSERT keys(configured_activities(plugin)) == ["ably.relay.route"]
ASSERT plugin.name == "AblyRelayPlugin"
```
