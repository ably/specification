# Worker Activities Tests

Spec points: `TMPW2a`, `TMPW2b`, `TMPW2c`, `TMPW3`, `TMPB2c`, `TMPB4a`, `TMPB4b`, `TMPG1a`, `TMPG1b`, `TMPG1c`, `TMPG3`, `TMPA6`

## Test Type

Unit test with mocked HTTP: the Ably activities run in an activity context with a REST client whose HTTP is mocked.

## Activity Harness

See `temporal/helpers/activity_harness.md` and `rest/unit/helpers/mock_http.md`.

```pseudo
as_array(body) => body IS Array ? body : [body]
```

---

## TMPW2a - publish performs the REST publish with the messages unchanged

**Test ID**: `temporal/unit/TMPW2a/publish-unchanged-0`

| Spec | Requirement |
|------|-------------|
| TMPW2a | The activity performs the REST operation with the arguments from its input, and returns its result |
| TMPB2c | Base64 `data` and its `encoding` are passed to the REST client unchanged |

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(201, { "serials": ["s0", "s1"] }))
activities = createActivities(client)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activities["ably.channel.publish"], {
  "channel": "chat:1",
  "messages": [
    { "id": "base:0", "name": "status", "data": { "status": "thinking" } },
    { "id": "base:1", "name": "bin", "data": "AQID", "encoding": "base64" }
  ],
  "options": { "quickAck": "true" }
})
```

### Assertions
```pseudo
ASSERT result == { "serials": ["s0", "s1"] }
ASSERT requests.length == 1
ASSERT requests[0].method == "POST"
ASSERT requests[0].url.path == "/channels/" + encode_uri_component("chat:1") + "/messages"
ASSERT requests[0].url.query_params["quickAck"] == "true"
body = as_array(parse_json(requests[0].body))
ASSERT body.map(m => m.id) == ["base:0", "base:1"]
ASSERT body[1].data == "AQID"
ASSERT body[1].encoding == "base64"
```

---

## TMPW2a - Update sends the message, operation and params

**Test ID**: `temporal/unit/TMPW2a/update-message-1`

**Spec requirement:** The message operations send the message, the `MessageOperation`, and the params, including an `idempotencyKey`, per RSL15.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, { "versionSerial": "v1" }))
activities = createActivities(client)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activities["ably.channel.updateMessage"], {
  "channel": "chat",
  "message": { "serial": "serial-1", "data": "edited" },
  "operation": { "description": "edit" },
  "options": { "idempotencyKey": "key-1" }
})
```

### Assertions
```pseudo
ASSERT result == { "versionSerial": "v1" }
ASSERT requests[0].method == "PATCH"
ASSERT requests[0].url.path == "/channels/chat/messages/serial-1"
ASSERT requests[0].url.query_params["idempotencyKey"] == "key-1"
body = parse_json(requests[0].body)
ASSERT body.action == 1           # MESSAGE_UPDATE
ASSERT body.data == "edited"
ASSERT body.version == { "description": "edit" }
```

---

## TMPG1 - Paginated activities return a wire page

**Test ID**: `temporal/unit/TMPG1b/wire-page-links-0`

| Spec | Requirement |
|------|-------------|
| TMPG1a | `items` is the page's items |
| TMPG1b | `links` has the query parameters of each `first`, `current` and `next` link |
| TMPB4a | Decoded message data is returned as decoded; `encoding` null |

### Setup
```pseudo
LINK = '<./messages?limit=2&direction=backwards>; rel="first", ' +
       '<./messages?limit=2&direction=backwards>; rel="current", ' +
       '<./messages?limit=2&direction=backwards&cursor=abc%3A1>; rel="next"'
{ client, requests } = mock_ably(req => req.respond_with(200,
  [{ "id": "m1", "name": "e", "data": "{\"a\":1}", "encoding": "json", "timestamp": 1 }],
  { "Link": LINK }))
activities = createActivities(client)
```

### Test Steps
```pseudo
page = AWAIT run_activity(activities["ably.channel.history"],
  { "channel": "chat", "params": { "limit": 2, "direction": "backwards" } })
```

### Assertions
```pseudo
ASSERT page.items.length == 1
ASSERT page.items[0].id == "m1"
ASSERT page.items[0].data == { "a": 1 }
ASSERT page.items[0].encoding == null
ASSERT page.links == {
  "first": { "limit": "2", "direction": "backwards" },
  "current": { "limit": "2", "direction": "backwards" },
  "next": { "limit": "2", "direction": "backwards", "cursor": "abc:1" }
}
```

---

## TMPG1b - Absent links are omitted

**Test ID**: `temporal/unit/TMPG1b/no-links-1`

**Spec requirement:** `links` has a field only for each link the response has.

### Setup
```pseudo
{ client } = mock_ably(req => req.respond_with(200, []))
activities = createActivities(client)
```

### Test Steps
```pseudo
page = AWAIT run_activity(activities["ably.channel.presence.get"], { "channel": "chat" })
```

### Assertions
```pseudo
ASSERT page == { "items": [], "links": {} }
```

---

## TMPG1c - A link's params request the same page as next()

**Test ID**: `temporal/unit/TMPG1c/link-same-as-next-0`

**Spec requirement:** Running the activity with a link's params requests the same page as `PaginatedResult#next` would.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, [{ "id": "m1" }], { "Link": LINK }))
activities = createActivities(client)
```

### Test Steps
```pseudo
direct = AWAIT client.channels.get("chat").history({ limit: 2, direction: "backwards" })
AWAIT direct.next()
via_next = requests[1]

page = AWAIT run_activity(activities["ably.channel.history"],
  { "channel": "chat", "params": { "limit": 2, "direction": "backwards" } })
AWAIT run_activity(activities["ably.channel.history"], { "channel": "chat", "params": page.links.next })
via_activity = requests[3]
```

### Assertions
```pseudo
ASSERT via_activity.method == via_next.method
ASSERT via_activity.url.path == via_next.url.path
ASSERT via_activity.url.query_params == via_next.url.query_params
```

---

## TMPB4a - Binary message data in results

**Test ID**: `temporal/unit/TMPB4a/result-data-base64-0`

**Spec requirement:** The binary `data` of each message in a result is returned as base64, with `base64` appended to its `encoding`.

### Setup
```pseudo
{ client } = mock_ably(req => req.respond_with(200, [
  { "id": "m1", "data": "CQgH", "encoding": "base64" },
  { "id": "m2", "data": "plain" }
]))
activities = createActivities(client)
```

### Test Steps
```pseudo
page = AWAIT run_activity(activities["ably.channel.history"], { "channel": "chat" })
```

### Assertions
```pseudo
ASSERT page.items[0].data == "CQgH"
ASSERT page.items[0].encoding == "base64"
ASSERT page.items[1].data == "plain"
ASSERT page.items[1].encoding == null
```

---

## TMPB4b - Other binary values in results

**Test ID**: `temporal/unit/TMPB4b/other-binary-base64-0`

**Spec requirement:** Any other binary value in a result is returned as a base64 string, without an `encoding`.

### Setup
```pseudo
# MessagePack, so that the response can carry binary values.
{ client } = mock_ably(req => req.respond_with(200, msgpack({ "blob": bytes([7, 8]) }), { "Content-Type": "application/x-msgpack" }),
                       { useBinaryProtocol: true, plugins: { LiveObjects } })
activities = createActivities(client)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activities["ably.channel.object.get"], { "channel": "chat" })
```

### Assertions
```pseudo
ASSERT result == { "blob": "Bwg=" }
```

---

## TMPW2c - object.publish decodes bytes

**Test ID**: `temporal/unit/TMPW2c/object-bytes-decoded-0`

**Spec requirement:** The activity decodes the base64 `bytes` of each value before passing the operations to the REST client, so that they are sent as binary.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, msgpack({ "messageId": "m1", "channel": "chat", "objectIds": [] })),
                                 { useBinaryProtocol: true, plugins: { LiveObjects } })
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.channel.object.publish"], {
  "channel": "chat",
  "operations": [{ "id": "b:0", "objectId": "map:1", "mapSet": { "key": "k", "value": { "bytes": "Bwg=" } } }]
})
```

### Assertions
```pseudo
body = msgpack_decode(requests[0].body)
ASSERT body[0].mapSet.value.bytes IS Bytes
ASSERT body[0].mapSet.value.bytes == bytes([7, 8])
ASSERT body[0].id == "b:0"
```

---

## TMPG3 - request returns the response, including an error response

**Test ID**: `temporal/unit/TMPG3/request-error-response-0`

**Spec requirement:** The result of `ably.request` has the response's fields, and an error response from Ably resolves with `success` false rather than failing.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(404,
  { "error": { "code": 40400, "statusCode": 404, "message": "Not found" } },
  { "X-Ably-Errorcode": "40400", "X-Ably-Errormessage": "Not found" }))
activities = createActivities(client)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activities["ably.request"],
  { "method": "get", "path": "/missing", "version": 3, "params": { "a": "1" } })
```

### Assertions
```pseudo
ASSERT requests[0].method == "GET"
ASSERT requests[0].url.path == "/missing"
ASSERT requests[0].url.query_params["a"] == "1"
ASSERT result.statusCode == 404
ASSERT result.success == false
ASSERT result.errorCode == 40400
ASSERT result.errorMessage == "Not found"
ASSERT result.links == {}
ASSERT result.headers IS Object
```

Note: `items` holds the error response's body, as the REST client returns it, so the test does not assert it.

---

## TMPW2b - Push list activities pass empty params when there are none

**Test ID**: `temporal/unit/TMPW2b/push-list-empty-params-0`

**Spec requirement:** The push admin list activities pass empty params when the input has none.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, []))
activities = createActivities(client)
```

### Test Steps
```pseudo
page = AWAIT run_activity(activities["ably.push.admin.channelSubscriptions.listChannels"], {})
```

### Assertions
```pseudo
ASSERT page == { "items": [], "links": {} }
ASSERT requests[0].method == "GET"
ASSERT requests[0].url.path == "/push/channels"
```

---

## TMPW2a - Push admin activities

**Test ID**: `temporal/unit/TMPW2a/push-admin-2`

**Spec requirement:** Each push admin activity performs its REST operation with its argument.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, { "id": "d1", "platform": "ios" }))
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.push.admin.publish"],
  { "recipient": { "clientId": "c1" }, "payload": { "notification": { "title": "Hi" } } })
got = AWAIT run_activity(activities["ably.push.admin.deviceRegistrations.get"], { "argument": "d1" })
AWAIT run_activity(activities["ably.push.admin.channelSubscriptions.removeWhere"], { "argument": { "channel": "news" } })
```

### Assertions
```pseudo
ASSERT requests[0].method == "POST"
ASSERT requests[0].url.path == "/push/publish"
ASSERT parse_json(requests[0].body).recipient == { "clientId": "c1" }
ASSERT requests[1].method == "GET"
ASSERT requests[1].url.path == "/push/deviceRegistrations/d1"
ASSERT got.id == "d1"
ASSERT requests[2].method == "DELETE"
ASSERT requests[2].url.path == "/push/channelSubscriptions"
ASSERT requests[2].url.query_params["channel"] == "news"
```

---

## TMPW3 - Channels are released once no activity uses them

**Test ID**: `temporal/unit/TMPW3/channel-released-0`

**Spec requirement:** The activities release each channel from the client once no activity is using it, including after a failure, and keep it while another activity uses it.

### Setup
```pseudo
held = []
{ client } = mock_ably(req => req.url.path == "/channels/chat"
                               ? held.append(req)                   # status: held until the test responds
                               : req.respond_with(500, { "error": { "code": 50000, "statusCode": 500, "message": "x" } }))
activities = createActivities(client)
```

### Test Steps
```pseudo
first = run_activity(activities["ably.channel.status"], { "channel": "chat" })
second = run_activity(activities["ably.channel.status"], { "channel": "chat" })
poll_until(() => held.length == 2)
held[0].respond_with(200, { "channelId": "chat" })
AWAIT first
while_second_running = client.channels.exists("chat")
held[1].respond_with(200, { "channelId": "chat" })
AWAIT second
after_both = client.channels.exists("chat")
AWAIT run_activity(activities["ably.channel.history"], { "channel": "other" }) FAILS WITH failure
after_failure = client.channels.exists("other")
```

### Assertions
```pseudo
ASSERT while_second_running == true
ASSERT after_both == false
ASSERT after_failure == false
```

Note: `Channels#exists` is RSN2. An SDK that exposes the channel map differently uses its equivalent.

---

## TMPA6 - time

**Test ID**: `temporal/unit/TMPA6/time-0`

**Spec requirement:** `ably.time` returns the result of `time()`.

### Setup
```pseudo
{ client, requests } = mock_ably(req => req.respond_with(200, [1700000000000]))
activities = createActivities(client)
```

### Test Steps
```pseudo
result = AWAIT run_activity(activities["ably.time"], null)
```

### Assertions
```pseudo
ASSERT result == 1700000000000
ASSERT requests[0].url.path == "/time"
```
