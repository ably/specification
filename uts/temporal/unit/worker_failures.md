# Worker Failure, Heartbeat and Cancellation Tests

Spec points: `TMPF1`, `TMPF2a`, `TMPF2b`, `TMPW4a`, `TMPW4b`, `TMPW4d`, `TMPW5`, `TMPW6`

## Test Type

Unit test with mocked HTTP, in an activity context.

## Activity Harness

See `temporal/helpers/activity_harness.md`. The client uses Basic auth, so that a 401 is not retried with a new token.

```pseudo
error_response(statusCode, code, message) =>
  (req) => req.respond_with(statusCode, { "error": { "code": code, "statusCode": statusCode, "message": message } })
```

---

## TMPW4b - A 4xx error fails non-retryably with the error's details

**Test ID**: `temporal/unit/TMPW4b/client-error-non-retryable-0`

| Spec | Requirement |
|------|-------------|
| TMPF1 | An Ably failure of type `AblyError`, with the error's message and its details in `details[0]` |
| TMPW4b | A 4xx other than 408 and 429 is non-retryable |

### Setup
```pseudo
{ client } = mock_ably(error_response(401, 40160, "Not permitted"))
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.channel.status"], { "channel": "chat" }) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure IS ApplicationFailure
ASSERT failure.type == "AblyError"
ASSERT failure.message == "Not permitted"
ASSERT failure.nonRetryable == true
ASSERT failure.details[0].code == 40160
ASSERT failure.details[0].statusCode == 401
ASSERT failure.details[0].message == "Not permitted"
```

---

## TMPW4a - Retryable errors

**Test ID**: `temporal/unit/TMPW4a/retryable-statuses-0`

**Spec requirement:** A status of 500 or above, 408 or 429 is retryable.

### Test Steps
```pseudo
FOR [statusCode, code] IN [[500, 50000], [503, 50003], [408, 40800], [429, 42910]]:
  { client } = mock_ably(error_response(statusCode, code, "x"))
  AWAIT run_activity(createActivities(client)["ably.channel.status"], { "channel": "chat" }) FAILS WITH failure
  ASSERT failure.type == "AblyError"
  ASSERT failure.nonRetryable == false
  ASSERT failure.details[0].statusCode == statusCode
```

Note: the REST client retries a 5xx on fallback hosts first (RSC15). Use a client option that disables fallbacks, or let every host respond the same.

---

## TMPW4a - A failed authCallback is retryable

**Test ID**: `temporal/unit/TMPW4a/auth-callback-retryable-1`

**Spec requirement:** Code 40170 (a failed `authUrl` or `authCallback`) is retryable, whatever its status.

### Setup
```pseudo
{ client } = mock_ably(req => req.respond_with(200, {}),
  { key: null, authCallback: (params, callback) => callback("auth server unreachable", null) })
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.channel.status"], { "channel": "chat" }) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.type == "AblyError"
ASSERT failure.details[0].code == 40170
ASSERT failure.nonRetryable == false
```

---

## TMPF2a - An error response without an Ably code

**Test ID**: `temporal/unit/TMPF2a/null-code-0`

**Spec requirement:** `code` is null when the error has no finite numeric code, such as a 502 from a proxy. Its status code makes it retryable.

### Setup
```pseudo
{ client } = mock_ably(req => req.respond_with(502, "<html>Bad Gateway</html>", { "Content-Type": "text/html" }),
                       { fallbackHosts: [] })
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.time"], null) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure.type == "AblyError"
ASSERT failure.details[0].code == null
ASSERT failure.details[0].statusCode == 502
ASSERT failure.nonRetryable == false
```

---

## TMPW4d - A network failure is retryable

**Test ID**: `temporal/unit/TMPW4d/network-failure-0`

**Spec requirement:** An error that is not an Ably `ErrorInfo` is raised unchanged. An Ably error with no status code is retryable (TMPW4a). Either way, Temporal retries the activity.

### Setup
```pseudo
{ client } = mock_ably(req => req.respond_with(200, [1]))
mock_http.onConnectionAttempt = (conn) => conn.respond_with_refused()
activities = createActivities(client)
```

### Test Steps
```pseudo
AWAIT run_activity(activities["ably.time"], null) FAILS WITH failure
```

### Assertions
```pseudo
ASSERT (failure IS NOT ApplicationFailure) OR (failure.type == "AblyError" AND failure.nonRetryable == false)
```

Note: ably-js raises the platform's network error unchanged here.

---

## TMPW5 - Heartbeats while waiting

**Test ID**: `temporal/unit/TMPW5/heartbeat-half-timeout-0`

**Spec requirement:** With a `heartbeatTimeout`, the activity heartbeats every half of it while it waits. Without one, it does not heartbeat.

### Setup
```pseudo
held = []
{ client } = mock_ably(req => held.append(req))
activities = createActivities(client)
```

### Test Steps
```pseudo
enable_fake_timers()
pending = run_activity(activities["ably.time"], null, ActivityInfo(heartbeatTimeoutMs: 1000))
poll_until(() => held.length == 1)
ADVANCE_TIME(2100)
held[0].respond_with(200, [1])
AWAIT pending
with_timeout = observations.heartbeats.length

pending = run_activity(activities["ably.time"], null, ActivityInfo(heartbeatTimeoutMs: null))
poll_until(() => held.length == 2)
ADVANCE_TIME(2100)
held[1].respond_with(200, [1])
AWAIT pending
```

### Assertions
```pseudo
ASSERT with_timeout == 4                         # at 500, 1000, 1500 and 2000 ms
ASSERT observations.heartbeats.length == 4       # none from the second activity
```

Note: an implementation without fake timers may use real time with a short `heartbeatTimeout`, and assert at least the expected count less one.

---

## TMPW6 - Cancellation wins over the Ably error

**Test ID**: `temporal/unit/TMPW6/cancelled-not-ably-error-0`

**Spec requirement:** If Temporal has cancelled the activity when the operation fails, the activity fails with the cancellation.

### Setup
```pseudo
held = []
fail_all = false
fail(req) => req.respond_with(500, { "error": { "code": 50000, "statusCode": 500, "message": "x" } })
# Once the first request fails, the client tries the fallback hosts (RSC15), which fail at once.
{ client } = mock_ably(req => fail_all ? fail(req) : held.append(req))
activities = createActivities(client)
```

### Test Steps
```pseudo
pending = run_activity(activities["ably.channel.status"], { "channel": "chat" })
poll_until(() => held.length == 1)
observations.cancel("CANCELLED")
fail_all = true
fail(held[0])
AWAIT pending FAILS WITH failure
```

### Assertions
```pseudo
ASSERT failure IS the Temporal cancellation failure     # CancelledFailure in TypeScript
ASSERT failure.type != "AblyError"
```
