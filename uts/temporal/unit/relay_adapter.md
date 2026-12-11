# Relay Adapter Tests

Spec points: `TMPRD3`, `TMPRD4a`, `TMPRD4b`, `TMPRD4c`, `TMPRD4d`, `TMPRD4e`

## Test Type

Unit test. The adapter is created directly from its factory, with a fake channel (`helpers/relay_harness.md`). No Temporal runtime is needed.

```pseudo
channel = FakeChannel(name: "chat")
adapter = publishPerEvent()(channel, null)
```

---

## TMPRD3 - unsupportedRelayEvent

**Test ID**: `temporal/unit/TMPRD3/unsupported-event-0`

**Spec requirement:** `unsupportedRelayEvent(reason)` returns a non-retryable application failure of type `AblyRelayUnsupportedEvent` whose message is `reason`.

### Test Steps
```pseudo
failure = unsupportedRelayEvent("binary data")
```

### Assertions
```pseudo
ASSERT failure IS an application failure
ASSERT failure.type == "AblyRelayUnsupportedEvent"
ASSERT failure.type == RELAY_UNSUPPORTED_EVENT_TYPE
ASSERT failure.nonRetryable == true
ASSERT failure.message == "binary data"
```

---

## TMPRD4a - write publishes one message per event

**Test ID**: `temporal/unit/TMPRD4a/publish-per-event-0`

| Spec | Requirement |
|------|-------------|
| TMPRD4a | `write(event)` publishes a message with `name` `event.topic` and `data` `event.data`, without waiting |
| TMPRD4b | `flush()` waits for the publishes, and resolves with `{ handoff: null }` |

### Test Steps
```pseudo
channel.hold_publishes()       # publishes stay pending until released
result_of_write = adapter.write({ topic: "agent", offset: 0, data: { "text": "a" } })
adapter.write({ topic: "status", offset: 1, data: "b" })
flushing = adapter.flush()
ASSERT flushing IS pending
channel.release_publishes()
flushed = AWAIT flushing
```

### Assertions
```pseudo
ASSERT result_of_write IS nothing                  # not a promise
ASSERT channel.published == [
  { name: "agent", data: { "text": "a" } },
  { name: "status", data: "b" }
]
ASSERT flushed == { handoff: null }
```

---

## TMPRD4b - close resolves as flush does

**Test ID**: `temporal/unit/TMPRD4b/close-0`

**Spec requirement:** `close()` waits for every publish in progress, and resolves with `{ handoff: null }`.

### Test Steps
```pseudo
adapter.write({ topic: "agent", offset: 0, data: "a" })
closed = AWAIT adapter.close()
```

### Assertions
```pseudo
ASSERT channel.published.length == 1
ASSERT closed == { handoff: null }
```

---

## TMPRD4c - A failed publish fails the adapter

**Test ID**: `temporal/unit/TMPRD4c/publish-failure-0`

**Spec requirement:** Once a publish has failed, `write()` throws, and `flush()` and `close()` reject, with that publish's error.

### Setup
```pseudo
publish_error = ErrorInfo(message: "rejected", code: 40160, statusCode: 401)
channel.fail_publishes_with(publish_error)
```

### Test Steps
```pseudo
adapter.write({ topic: "agent", offset: 0, data: "a" })
AWAIT adapter.flush() FAILS WITH flush_error
adapter.write({ topic: "agent", offset: 1, data: "b" }) FAILS WITH write_error
AWAIT adapter.close() FAILS WITH close_error
```

### Assertions
```pseudo
ASSERT flush_error IS publish_error
ASSERT write_error IS publish_error
ASSERT close_error IS publish_error
```

---

## TMPRD4d - Calls after close throw

**Test ID**: `temporal/unit/TMPRD4d/after-close-0`

**Spec requirement:** After `close()`, `write()`, `flush()` and `close()` throw.

### Test Steps
```pseudo
AWAIT adapter.close()
adapter.write({ topic: "agent", offset: 0, data: "a" }) FAILS WITH write_error
adapter.flush() FAILS WITH flush_error     # it throws, or returns a rejected future
adapter.close() FAILS WITH close_error
```

### Assertions
```pseudo
ASSERT channel.published == []
ASSERT write_error IS NOT null
ASSERT flush_error IS NOT null
ASSERT close_error IS NOT null
```

---

## TMPRD4e - No abort

**Test ID**: `temporal/unit/TMPRD4e/no-abort-0`

**Spec requirement:** The adapter has no `abort()`.

### Assertions
```pseudo
ASSERT adapter HAS NO method abort
```
