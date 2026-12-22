# Workflow Objects and Push Tests

Spec points: `TMPO2`, `TMPO3b`, `TMPO3d`, `TMPH1`, `TMPH2a`, `TMPH2b`, `TMPH2c`, `TMPH3a`–`TMPH3d`, `TMPH4`, `TMPH5`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`. Clients are created with `idempotentPublishing: false`.

---

## TMPO2 - object.get() input

**Test ID**: `temporal/unit/TMPO2/object-get-input-0`

**Spec requirement:** `object.get(params?)` runs `ably.channel.object.get` with `params`.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient().channels.get("chat").object
  RETURN [ AWAIT object.get(), AWAIT object.get({ objectId: "map:1", path: "a.b" }) ]
})
```

### Assertions
```pseudo
ASSERT run.calls[0].name == "ably.channel.object.get"
ASSERT run.calls[0].input == { "channel": "chat" }
ASSERT run.calls[1].input == { "channel": "chat", "params": { "objectId": "map:1", "path": "a.b" } }
ASSERT run.result == [{}, {}]
```

---

## TMPO3d - object.publish() keeps the form of op

**Test ID**: `temporal/unit/TMPO3d/single-or-array-0`

**Spec requirement:** A single operation is sent as a single operation, and an array as an array.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient(idempotentPublishing: false).channels.get("chat").object
  r = AWAIT object.publish({ objectId: "counter:1", counterInc: { number: 1 } })
  AWAIT object.publish([{ objectId: "counter:1", counterInc: { number: 1 } }])
  RETURN r
})
```

### Assertions
```pseudo
ASSERT run.calls[0].input == { "channel": "chat", "operations": { "objectId": "counter:1", "counterInc": { "number": 1 } } }
ASSERT run.calls[1].input.operations == [{ "objectId": "counter:1", "counterInc": { "number": 1 } }]
ASSERT run.result == { "messageId": "m1", "channel": "chat", "objectIds": [] }
```

---

## TMPO3b - object.publish() with an invalid operation

**Test ID**: `temporal/unit/TMPO3b/invalid-operation-0`

**Spec requirement:** An operation that is not an object raises an invalid-argument failure that names it.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  object = TemporalAblyHttpClient().channels.get("chat").object
  RETURN [
    capture_error(() => object.publish(null)),
    capture_error(() => object.publish([{ objectId: "counter:1", counterInc: { number: 1 } }, "x"]))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.result[1].details.message CONTAINS "operations[1]"
ASSERT run.calls.length == 0
```

---

## TMPH1 - Push admin activities and inputs

**Test ID**: `temporal/unit/TMPH1/push-admin-inputs-0`

| Spec | Requirement |
|------|-------------|
| TMPH1 | Each method runs the push admin activity of the same path |
| TMPH3a | A device ID string is sent as it is |
| TMPH3b | A `DeviceDetails` with an `id` is sent as the `id` |
| TMPH3c | A `DeviceDetails` without an `id` is sent as it is |
| TMPH4 | List methods resolve with paginated results |
| TMPH5 | Other methods resolve with the result, or no value |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  admin = TemporalAblyHttpClient().push.admin
  AWAIT admin.publish({ clientId: "c1" }, { notification: { title: "Hi" } })
  saved = AWAIT admin.deviceRegistrations.save({ id: "d1", platform: "ios" })
  AWAIT admin.deviceRegistrations.get("d1")
  AWAIT admin.deviceRegistrations.get({ id: "d1", platform: "ios" })
  AWAIT admin.deviceRegistrations.remove({ platform: "ios" })
  devices = AWAIT admin.deviceRegistrations.list({ clientId: "c1" })
  AWAIT admin.deviceRegistrations.removeWhere({ clientId: "c1" })
  AWAIT admin.channelSubscriptions.save({ channel: "news", clientId: "c1" })
  AWAIT admin.channelSubscriptions.list({ channel: "news" })
  AWAIT admin.channelSubscriptions.listChannels({})
  AWAIT admin.channelSubscriptions.remove({ channel: "news", clientId: "c1" })
  AWAIT admin.channelSubscriptions.removeWhere({ channel: "news" })
  RETURN { saved, devices: devices.items }
})
```

### Assertions
```pseudo
ASSERT run.calls.map(c => [c.name, c.input]) == [
  ["ably.push.admin.publish", { "recipient": { "clientId": "c1" }, "payload": { "notification": { "title": "Hi" } } }],
  ["ably.push.admin.deviceRegistrations.save", { "argument": { "id": "d1", "platform": "ios" } }],
  ["ably.push.admin.deviceRegistrations.get", { "argument": "d1" }],
  ["ably.push.admin.deviceRegistrations.get", { "argument": "d1" }],
  ["ably.push.admin.deviceRegistrations.remove", { "argument": { "platform": "ios" } }],
  ["ably.push.admin.deviceRegistrations.list", { "params": { "clientId": "c1" } }],
  ["ably.push.admin.deviceRegistrations.removeWhere", { "argument": { "clientId": "c1" } }],
  ["ably.push.admin.channelSubscriptions.save", { "argument": { "channel": "news", "clientId": "c1" } }],
  ["ably.push.admin.channelSubscriptions.list", { "params": { "channel": "news" } }],
  ["ably.push.admin.channelSubscriptions.listChannels", { "params": {} }],
  ["ably.push.admin.channelSubscriptions.remove", { "argument": { "channel": "news", "clientId": "c1" } }],
  ["ably.push.admin.channelSubscriptions.removeWhere", { "argument": { "channel": "news" } }]
]
ASSERT run.result == { saved: { "id": "d1", "platform": "ios" }, devices: [] }
```

---

## TMPH1 - Live Activities

**Test ID**: `temporal/unit/TMPH1/live-activity-inputs-1`

**Spec requirement:** Where the REST client has them, `createApnsBroadcast` and `liveActivity` run their activities with the argument.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  admin = TemporalAblyHttpClient().push.admin
  broadcast = AWAIT admin.createApnsBroadcast({ messageStoragePolicy: 1 })
  AWAIT admin.liveActivity.start({ recipient: { channels: ["a"] }, id: "b1", apns: {} })
  AWAIT admin.liveActivity.update({ id: "b1", apns: {} })
  AWAIT admin.liveActivity.end({ id: "b1", apns: {} })
  RETURN broadcast
})
```

### Assertions
```pseudo
ASSERT run.calls.map(c => c.name) == [
  "ably.push.admin.createApnsBroadcast", "ably.push.admin.liveActivity.start",
  "ably.push.admin.liveActivity.update", "ably.push.admin.liveActivity.end"
]
ASSERT run.calls[1].input == { "argument": { "recipient": { "channels": ["a"] }, "id": "b1", "apns": {} } }
ASSERT run.result == { "messageStoragePolicy": 1 }
```

Note: not applicable to an implementation whose REST client lacks these operations.

---

## TMPH2 - Push arguments that must be objects

**Test ID**: `temporal/unit/TMPH2a/invalid-push-arguments-0`

| Spec | Requirement |
|------|-------------|
| TMPH2a | `publish()` requires `recipient` and `payload` to be objects |
| TMPH2b | `liveActivity.start()` requires `params.recipient` to be an object |
| TMPH2c | `save`, `remove` and `removeWhere` arguments must be objects |
| TMPH3d | `get()` and `remove()` require a string or an object |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  admin = TemporalAblyHttpClient().push.admin
  RETURN [
    capture_error(() => admin.publish(null, { notification: {} })),
    capture_error(() => admin.publish({ clientId: "c1" }, "payload")),
    capture_error(() => admin.liveActivity.start({ id: "b1", apns: {} })),
    capture_error(() => admin.deviceRegistrations.save([])),
    capture_error(() => admin.channelSubscriptions.removeWhere(null)),
    capture_error(() => admin.deviceRegistrations.get(null))
  ]
})
```

### Assertions
```pseudo
ASSERT run.result.every(e => e.is_application_failure AND e.type == "AblyError" AND e.details.code == 40003)
ASSERT run.result[0].details.message CONTAINS "recipient"
ASSERT run.result[1].details.message CONTAINS "payload"
ASSERT run.result[2].details.message CONTAINS "params.recipient"
ASSERT run.calls.length == 0
```
