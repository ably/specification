# Worker Retry Warning Tests

Spec points: `TMPW7a`, `TMPW7b`, `TMPW7c`, `TMPW7d`, `TMPW7e`, `TMPW8`

## Test Type

Unit test with mocked HTTP, in an activity context whose logger records each line.

## Activity Harness

See `temporal/helpers/activity_harness.md`. Every request succeeds:

```pseudo
{ client } = mock_ably(req => req.respond_with(200, {}))
activities = createActivities(client)

# The warnings the activity logged through the activity context's logger.
warnings(observations) => observations.log.filter(line => line.level == "WARN")
```

---

## TMPW7a - Calls that Ably does not deduplicate

**Test ID**: `temporal/unit/TMPW7a/not-idempotent-warning-0`

**Spec requirement:** On an attempt after the first, the non-idempotent activities log a warning with `reason` `operation is not idempotent`. The first attempt logs nothing.

### Test Steps
```pseudo
cases = [
  ["ably.channel.appendMessage", { "channel": "chat", "message": { "serial": "s1", "data": "x" } }],
  ["ably.channel.patchMessage", { "channel": "chat", "message": { "serial": "s1" } }],
  ["ably.push.admin.publish", { "recipient": { "clientId": "c" }, "payload": { "notification": {} } }]
]
FOR [name, input] IN cases:
  AWAIT run_activity(activities[name], input, ActivityInfo(attempt: 1))
  ASSERT warnings(observations) == []
  AWAIT run_activity(activities[name], input, ActivityInfo(attempt: 2))
  ASSERT warnings(observations).length == 1
  ASSERT warnings(observations)[0].attributes.reason == "operation is not idempotent"
  ASSERT warnings(observations)[0].message STARTS WITH "Ably: "
```

---

## TMPW7b - Retries without IDs

**Test ID**: `temporal/unit/TMPW7b/no-ids-warning-0`

**Spec requirement:** A retried publish, batch publish, annotation or LiveObjects publish in which an item lacks a non-empty `id` logs a warning with `reason` `no message IDs or idempotencyKey`.

### Test Steps
```pseudo
cases = [
  ["ably.channel.publish", { "channel": "chat", "messages": [{ "id": "b:0" }, { "name": "no-id" }] }],
  ["ably.batchPublish", { "specs": [{ "channels": ["a"], "messages": [{ "id": "" }] }] }],
  ["ably.channel.annotations.publish", { "channel": "chat", "messageOrSerial": "s1", "annotation": { "type": "t" } }]
]
FOR [name, input] IN cases:
  AWAIT run_activity(activities[name], input, ActivityInfo(attempt: 2))
  ASSERT warnings(observations).length == 1
  ASSERT warnings(observations)[0].attributes.reason == "no message IDs or idempotencyKey"
```

---

## TMPW7c - Update or delete without an idempotency key

**Test ID**: `temporal/unit/TMPW7c/no-key-warning-0`

**Spec requirement:** A retried update or delete without a non-empty `idempotencyKey` warns. One with a key does not, while within the window.

### Test Steps
```pseudo
message = { "serial": "s1", "data": "x" }
AWAIT run_activity(activities["ably.channel.deleteMessage"], { "channel": "chat", "message": message },
                   ActivityInfo(attempt: 2))
without_key = warnings(observations)
AWAIT run_activity(activities["ably.channel.updateMessage"],
                   { "channel": "chat", "message": message, "options": { "idempotencyKey": "k" } },
                   ActivityInfo(attempt: 2, scheduledTimestampMs: now() - 1000))
with_key = warnings(observations)
```

### Assertions
```pseudo
ASSERT without_key.length == 1
ASSERT without_key[0].attributes.reason == "no message IDs or idempotencyKey"
ASSERT with_key == []
```

---

## TMPW7d - A deduplicated retry after the window

**Test ID**: `temporal/unit/TMPW7d/window-passed-warning-0`

**Spec requirement:** A retry of a call with every ID, more than 120000 ms after the activity was first scheduled, warns with `elapsedMs`.

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.channel.publish"],
  { "channel": "chat", "messages": [{ "id": "b:0" }] },
  ActivityInfo(attempt: 3, scheduledTimestampMs: now() - 180000))
```

### Assertions
```pseudo
ASSERT warnings(observations).length == 1
ASSERT warnings(observations)[0].attributes.elapsedMs >= 180000
```

---

## TMPW7e - Other activities do not warn

**Test ID**: `temporal/unit/TMPW7e/no-warning-0`

**Spec requirement:** Reads, `request`, and calls whose retry has the same effect as one attempt do not warn on a retry.

### Setup
```pseudo
# The device save is answered with the device, since a REST client may parse its response as one. The
# other requests are answered as in the shared setup, with an empty list for a read.
{ client } = mock_ably(req => req.method == "PUT" ? req.respond_with(200, { "id": "d1" })
                            : req.respond_with(200, req.method == "GET" ? [] : {}))
activities = createActivities(client)
```

### Test Steps
```pseudo
cases = [
  ["ably.channel.history", { "channel": "chat" }],
  ["ably.request", { "method": "post", "path": "/x", "version": 3, "body": {} }],
  ["ably.push.admin.deviceRegistrations.save", { "argument": { "id": "d1" } }],
  ["ably.channel.object.publish", { "channel": "chat", "operations": [{ "id": "b:0", "objectId": "counter:1", "counterInc": { "number": 1 } }] }]
]
FOR [name, input] IN cases:
  AWAIT run_activity(activities[name], input, ActivityInfo(attempt: 5, scheduledTimestampMs: now() - 1000))
```

### Assertions
```pseudo
ASSERT warnings(observations) == []
```

Note: `ably.channel.object.publish` needs a client with the LiveObjects plugin.

---

## TMPW8 - Log lines do not carry sensitive values

**Test ID**: `temporal/unit/TMPW8/no-sensitive-values-0`

**Spec requirement:** Each message starts with `Ably: `, and lines do not include channel names, message IDs, idempotency keys or data.

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.channel.publish"],
  { "channel": "secret-channel", "messages": [{ "name": "n", "data": "secret-data" }] },
  ActivityInfo(attempt: 2))
AWAIT run_activity(activities["ably.channel.updateMessage"],
  { "channel": "secret-channel", "message": { "serial": "s1", "data": "secret-data" }, "options": { "idempotencyKey": "secret-key" } },
  ActivityInfo(attempt: 2, scheduledTimestampMs: now() - 300000))
```

### Assertions
```pseudo
lines = observations.log
ASSERT lines.length == 2
FOR line IN lines:
  ASSERT line.message STARTS WITH "Ably: "
  text = line.message + toJson(line.attributes)
  ASSERT text DOES NOT CONTAIN "secret-channel"
  ASSERT text DOES NOT CONTAIN "secret-data"
  ASSERT text DOES NOT CONTAIN "secret-key"
```
