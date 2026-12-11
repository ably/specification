# Ably Failure Tests

Spec points: `TMPF1a`, `TMPF4`, `TMPF4a`, `TMPF4b`, `TMPF4c`, `TMPF4d`, `TMPF4e`

## Test Type

Unit test. Pure: constructs Temporal failures directly, with no Temporal environment and no mocks.

## Purpose

Tests `getAblyErrorDetails` (TMPF4), which workflow code and Temporal clients use to find the Ably error behind a failed call.

```pseudo
DETAILS = { "code": 40160, "statusCode": 401, "message": "Not permitted", "href": "https://help.ably.io/error/40160" }

ably_application_failure(details) =>
  ApplicationFailure(type: "AblyError", message: details.message, nonRetryable: true, details: [details])
```

---

## TMPF1a - ABLY_ERROR_TYPE

**Test ID**: `temporal/unit/TMPF1a/ably-error-type-0`

**Spec requirement:** The type of an Ably failure is `AblyError`, exported as `ABLY_ERROR_TYPE`, from both the workflow side and the worker side (TMPF4e).

### Assertions
```pseudo
ASSERT workflow_side.ABLY_ERROR_TYPE == "AblyError"
ASSERT worker_side.ABLY_ERROR_TYPE == "AblyError"
ASSERT workflow_side.getAblyErrorDetails IS Function
ASSERT worker_side.getAblyErrorDetails IS Function
```

---

Where a test asserts `null`, JavaScript's `undefined` is equivalent (TMPF4b, TMPF4c).

---

## TMPF4a - Details from an activity failure

**Test ID**: `temporal/unit/TMPF4a/activity-failure-cause-0`

**Spec requirement:** `getAblyErrorDetails` follows the cause chain to the first application failure of type `AblyError`, and returns its first detail.

### Test Steps
```pseudo
error = ActivityFailure(activityType: "ably.channel.publish", cause: ably_application_failure(DETAILS))
details = getAblyErrorDetails(error)
```

### Assertions
```pseudo
ASSERT details == DETAILS
```

---

## TMPF4a - Details from the failure itself and from a deeper cause

**Test ID**: `temporal/unit/TMPF4a/direct-and-nested-1`

**Spec requirement:** The failure may be the error itself, or several causes down, as in a `WorkflowFailedError` that a Temporal client receives.

### Test Steps
```pseudo
direct = getAblyErrorDetails(ably_application_failure(DETAILS))
nested = getAblyErrorDetails(
  WorkflowFailedError(cause: ActivityFailure(cause: ably_application_failure(DETAILS)))
)
```

### Assertions
```pseudo
ASSERT direct == DETAILS
ASSERT nested == DETAILS
```

---

## TMPF4b - Malformed details

**Test ID**: `temporal/unit/TMPF4b/malformed-details-0`

**Spec requirement:** If the detail is not an object with an integer or `null` `code` and a string `message`, the result is null.

### Test Steps
```pseudo
cases = [
  [],                                          # no details
  [{ "code": "40160", "message": "x" }],       # code is not a number
  [{ "code": 40160 }],                         # no message
  ["not an object"],
]
results = cases.map(details =>
  getAblyErrorDetails(ApplicationFailure(type: "AblyError", message: "x", details: details)))
null_code = getAblyErrorDetails(
  ApplicationFailure(type: "AblyError", message: "x", details: [{ "code": null, "message": "Bad gateway" }]))
```

### Assertions
```pseudo
ASSERT results.every(r => r == null)
ASSERT null_code == { "code": null, "message": "Bad gateway" }
```

---

## TMPF4c - Not an Ably error

**Test ID**: `temporal/unit/TMPF4c/not-ably-error-0`

**Spec requirement:** If no error in the chain is an application failure of type `AblyError`, the result is null.

### Test Steps
```pseudo
other_type = getAblyErrorDetails(ActivityFailure(cause: ApplicationFailure(type: "OtherError", message: "x", details: [DETAILS])))
plain = getAblyErrorDetails(Error("boom"))
not_error = getAblyErrorDetails(null)
```

### Assertions
```pseudo
ASSERT other_type == null
ASSERT plain == null
ASSERT not_error == null
```

---

## TMPF4d - Cyclic cause chain

**Test ID**: `temporal/unit/TMPF4d/cyclic-chain-0`

**Spec requirement:** The search stops after at most 32 errors, so a cyclic chain does not loop forever.

### Test Steps
```pseudo
a = Error("a")
b = Error("b")
a.cause = b
b.cause = a
details = getAblyErrorDetails(a)     # must return
```

### Assertions
```pseudo
ASSERT details == null
```
