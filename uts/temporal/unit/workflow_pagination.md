# Workflow Pagination Tests

Spec points: `TMPA5`, `TMPC4f`, `TMPG2a`, `TMPG2b`, `TMPG2c`, `TMPG2d`, `TMPG4a`, `TMPG4b`

## Test Type

Unit test in a Temporal test environment, with stub Ably activities.

## Workflow Harness

See `temporal/helpers/workflow_harness.md`.

```pseudo
# A page with links to the first, current and next pages, and the page those lead to.
paged_responder = (input) =>
  input.params == { "page": "2" }
    ? { "items": [{ "id": "item-2" }], "links": { "first": { "page": "1" }, "current": { "page": "2" } } }
    : { "items": [{ "id": "item-1" }],
        "links": { "first": { "page": "1" }, "current": { "page": "1" }, "next": { "page": "2" } } }

no_links_responder = (input) => { "items": [{ "id": "only" }], "links": {} }
```

---

## TMPG2 - Walking the pages

**Test ID**: `temporal/unit/TMPG2c/next-page-0`

| Spec | Requirement |
|------|-------------|
| TMPG2a | `items` is the page's items |
| TMPG2b | `hasNext()` and `isLast()` follow the `next` link, without an activity |
| TMPG2c | `next()` runs the activity with the link's params; with no `next` link it resolves with null, without an activity |
| TMPA5 | The rest of the input is unchanged |
| TMPC4f | The related page's summary names the relation |

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  first = AWAIT TemporalAblyHttpClient().channels.get("chat").history({ limit: 1 })
  before = { items: first.items, hasNext: first.hasNext(), isLast: first.isLast() }
  second = AWAIT first.next()
  after = { items: second.items, hasNext: second.hasNext(), isLast: second.isLast() }
  third = AWAIT second.next()
  RETURN { before, after, third }
}, { "ably.channel.history": paged_responder })
```

### Assertions
```pseudo
ASSERT run.result.before == { items: [{ "id": "item-1" }], hasNext: true, isLast: false }
ASSERT run.result.after == { items: [{ "id": "item-2" }], hasNext: false, isLast: true }
ASSERT run.result.third == null
ASSERT run.calls.length == 2
ASSERT run.calls[0].input == { "channel": "chat", "params": { "limit": 1 } }
ASSERT run.calls[1].input == { "channel": "chat", "params": { "page": "2" } }
ASSERT run.scheduled.map(a => a.summary) == ["history chat", "history chat (next page)"]
```

---

## TMPG2c - Related pages keep the rest of the input

**Test ID**: `temporal/unit/TMPG2c/related-page-input-1`

**Spec requirement:** A related page runs the same activity with the same input, except `params` (TMPA5).

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  page = AWAIT TemporalAblyHttpClient().channels.get("chat").getMessageVersions("serial-1")
  AWAIT page.next()
  devices = AWAIT TemporalAblyHttpClient().push.admin.deviceRegistrations.list({ clientId: "c" })
  AWAIT devices.next()
}, { "ably.channel.getMessageVersions": paged_responder,
     "ably.push.admin.deviceRegistrations.list": paged_responder })
```

### Assertions
```pseudo
ASSERT run.calls[1].input == { "channel": "chat", "serialOrMessage": "serial-1", "params": { "page": "2" } }
ASSERT run.calls[3].input == { "params": { "page": "2" } }
ASSERT run.scheduled[3].summary == "push.admin.deviceRegistrations.list (next page)"
```

---

## TMPG2d - first() and current()

**Test ID**: `temporal/unit/TMPG2d/first-current-0`

**Spec requirement:** `first()` and `current()` run the activity for their link. Without the link they reject with an Ably failure with code 40400 and status 404, without an activity.

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  presence = TemporalAblyHttpClient().channels.get("chat").presence
  page = AWAIT presence.get()
  AWAIT page.first()
  AWAIT page.current()
  bare = AWAIT TemporalAblyHttpClient().channels.get("nolinks").presence.get()
  RETURN [ capture_error(() => bare.first()), capture_error(() => bare.current()) ]
}, { "ably.channel.presence.get": (input) => input.channel == "nolinks" ? no_links_responder(input) : paged_responder(input) })
```

### Assertions
```pseudo
ASSERT run.calls.length == 4
ASSERT run.calls[1].input.params == { "page": "1" }
ASSERT run.calls[2].input.params == { "page": "1" }
ASSERT run.scheduled[1].summary == "presence.get chat (first page)"
ASSERT run.scheduled[2].summary == "presence.get chat (current page)"
FOR error IN run.result:
  ASSERT error.is_application_failure == true
  ASSERT error.type == "AblyError"
  ASSERT error.details.code == 40400
  ASSERT error.details.statusCode == 404
```

---

## TMPG4 - request() pages

**Test ID**: `temporal/unit/TMPG4b/request-next-page-0`

| Spec | Requirement |
|------|-------------|
| TMPG4a | `errorCode` and `errorMessage` are null when absent, `headers` empty when absent |
| TMPG4b | A related page is a `GET` to the same path, with the same version and headers, the link's params, and no body |

### Setup
```pseudo
responders = { "ably.request": (input) =>
  input.params == { "page": "2" }
    ? { "items": [{ "n": 2 }], "links": {}, "statusCode": 200, "success": true }
    : { "items": [{ "n": 1 }], "links": { "next": { "page": "2" } }, "statusCode": 201, "success": true,
        "headers": { "link": "<./x?page=2>; rel=\"next\"" } }
}
```

### Test Steps
```pseudo
run = AWAIT env.run_workflow(() => {
  first = AWAIT TemporalAblyHttpClient().request("post", "/things", 3, { "q": "1" }, { "a": 1 }, { "X-Custom": "y" })
  second = AWAIT first.next()
  RETURN { statusCode: second.statusCode, items: second.items, errorCode: second.errorCode,
           errorMessage: second.errorMessage, headers: second.headers }
}, responders)
```

### Assertions
```pseudo
ASSERT run.calls[1].input == {
  "method": "get", "path": "/things", "version": 3, "params": { "page": "2" }, "headers": { "X-Custom": "y" }
}
ASSERT run.result == { statusCode: 200, items: [{ "n": 2 }], errorCode: null, errorMessage: null, headers: {} }
ASSERT run.scheduled[1].summary == "request POST /things (next page)"
```

Note: the method of the related request is compared case-insensitively; ably-js sends `get`.
