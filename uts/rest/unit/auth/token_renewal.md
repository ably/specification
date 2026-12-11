# Token Renewal Tests

Spec points: `RSA4a2`, `RSA4b`, `RSA4b1`, `RSC10`

## Test Type
Unit test with mocked HTTP client

## Mock HTTP Infrastructure

See `uts/rest/unit/rest_client.md` for the full Mock HTTP Infrastructure specification. These tests use the same `MockHttpClient` interface with `PendingConnection` and `PendingRequest`.

## Purpose

These tests verify that the library correctly handles token expiry and triggers renewal when:
1. A request is rejected by the server with a token error (RSA4b)
2. Optionally, a token is known to be expired before a request because the client has persisted a server-time offset (RSA4b1)

---

## RSA4b - Token renewal on expiry rejection

**Test ID**: `rest/unit/RSA4b/renewal-on-40142-0`

**Spec requirement:** When a request is rejected with error code 40142 (token expired), the library must obtain a new token via the auth callback and retry the request automatically.

Tests that when a request is rejected with a token expiry error, the library obtains a new token and retries.

### Setup
```pseudo
callback_count = 0
tokens = ["first-token", "second-token"]
captured_requests = []
request_count = 0

auth_callback = FUNCTION(params):
  token = tokens[callback_count]
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: token,
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    request_count++
    IF request_count == 1:
      # First request fails with token expired
      req.respond_with(401, {
        "error": {
          "code": 40142,
          "statusCode": 401,
          "message": "Token expired"
        }
      })
    ELSE:
      # Second request (after renewal) succeeds
      req.respond_with(200, [{"channel": "test"}])
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
result = AWAIT client.channels.get("test").history()
```

### Assertions
```pseudo
# authCallback was called twice (initial + renewal)
ASSERT callback_count == 2

# Two HTTP requests were made
ASSERT request_count == 2

# First request used first token
ASSERT captured_requests[0].headers["Authorization"] == "Bearer first-token"

# Second request used renewed token
ASSERT captured_requests[1].headers["Authorization"] == "Bearer second-token"

# Final result is successful
ASSERT result.items IS List
```

---

## RSA4b - Token renewal on 40140 error

**Test ID**: `rest/unit/RSA4b/renewal-on-40140-1`

**Spec requirement:** Token renewal must also be triggered for error code 40140 (token error), not just 40142 (token expired).

Tests renewal is triggered for error code 40140 (token error).

### Setup
```pseudo
callback_count = 0
request_count = 0

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: "token-" + callback_count,
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    request_count++
    IF request_count == 1:
      # First attempt fails with 40140
      req.respond_with(401, {
        "error": {
          "code": 40140,
          "statusCode": 401,
          "message": "Token error"
        }
      })
    ELSE:
      # Retry succeeds
      req.respond_with(200, [])
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").history()
```

### Assertions
```pseudo
ASSERT callback_count == 2
ASSERT request_count == 2
```

---

## RSA4b - Token renewal on token error after expiry

**Test ID**: `rest/unit/RSA4b/renewal-on-token-error-5`

**Spec requirement:** Per RSA4b, when the client has a means to renew the token and the server responds with a token error (401 HTTP status code and an Ably error value `40140 <= code < 40150`), the client makes a single attempt to reissue the token and resend the request using the new token.

Note: This test does not rely on RSA4b1 pre-emptive local expiry detection, which is optional and gated on a persisted server-time offset. The initial (expired) token is sent, the server rejects it with a token error, and renewal is triggered per RSA4b.

Tests that when the initial token is rejected by the server with a token error, the library obtains a new token and retries the request with it.

### Setup
```pseudo
callback_count = 0
captured_requests = []

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  IF callback_count == 1:
    # First token is already expired
    RETURN TokenDetails(
      token: "expired-token",
      expires: now() - 1000  # Already expired
    )
  ELSE:
    RETURN TokenDetails(
      token: "fresh-token",
      expires: now() + 3600000
    )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.headers["Authorization"] == "Bearer expired-token":
      # Server rejects the expired token with a token error
      req.respond_with(401, {
        "error": {
          "code": 40142,
          "statusCode": 401,
          "message": "Token expired"
        }
      })
    ELSE:
      # Retry with the renewed token succeeds
      req.respond_with(200, [])
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
# Force initial (expired) token acquisition
AWAIT client.auth.authorize()

# The expired token is rejected by the server, triggering renewal (RSA4b)
AWAIT client.channels.get("test").history()
```

### Assertions
```pseudo
# Callback was called twice (initial + renewal after 401)
ASSERT callback_count == 2

# Without a server-time offset the expired token is sent once and
# rejected, then the request is retried once with the renewed token
requests_to_history = captured_requests.filter(
  r => r.path == "/channels/test/messages"
)
ASSERT requests_to_history.length == 2
ASSERT requests_to_history[0].headers["Authorization"] == "Bearer expired-token"
ASSERT requests_to_history[1].headers["Authorization"] == "Bearer fresh-token"
```

---

## RSA4b1 - Pre-emptive token renewal with server-time offset

**Test ID**: `rest/unit/RSA4b1/preemptive-renewal-with-offset-0`

**Spec requirement:** Per RSA4b1, a client library MAY save a round-trip for expired tokens by detecting expiry locally, but only when all of the following apply: the current token is a `TokenDetails` object with an `expires` attribute; the library has previously queried the time from the Ably service and persisted the local clock offset (RSA10k); and the `expires` time has passed based on the Ably service time and not the local clock.

Note: RSA4b1 is optional. A conformant SDK that declines the optional pre-emptive detection will instead send the expired token and renew on the server's token error (covered by `rest/unit/RSA4b/renewal-on-token-error-5`). SDKs that do not implement RSA4b1 should skip this test.

Tests that, once the client has persisted a server-time offset and its current token has expired by Ably service time, the library renews the token before the request rather than sending the expired token.

The preconditions are established as follows:

- **A key client with `useTokenAuth: true` and `queryTime: true`.** `queryTime` only makes the library query `/time` when it generates and signs a token request itself (RSA9d, RSA10k), which needs a key. A client that authenticates through `authCallback` or `authUrl` signs nothing, so it never obtains an offset and RSA4b1 never applies to it.
- **The Ably clock is set well ahead of the local clock.** `/time` returns a time one hour ahead of the local clock, so the persisted offset is large and non-zero.
- **The first token is expired by Ably time but not by the local clock.** It expires ten minutes after the local time, which is fifty minutes before the Ably time. The client therefore renews only if it judges expiry by Ably time, as RSA4b1 requires; a client that checks the local clock instead keeps the token and fails this test.

### Setup
```pseudo
captured_requests = []
token_request_count = 0

# The Ably service clock runs one hour ahead of the local clock
SERVER_CLOCK_AHEAD = 3600000

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.path == "/time":
      # /time returns an ARRAY holding a single server time in ms
      req.respond_with(200, [now() + SERVER_CLOCK_AHEAD])
    ELSE IF req.path matches "/keys/.*/requestToken":
      token_request_count = token_request_count + 1
      IF token_request_count == 1:
        # Unexpired by the local clock (10 minutes left), but expired
        # by the Ably clock (50 minutes ago)
        req.respond_with(200, {
          "token": "expired-token",
          "issued": now() + SERVER_CLOCK_AHEAD - 4200000,
          "expires": now() + 600000
        })
      ELSE:
        # Unexpired by both clocks
        req.respond_with(200, {
          "token": "fresh-token",
          "issued": now() + SERVER_CLOCK_AHEAD,
          "expires": now() + SERVER_CLOCK_AHEAD + 3600000
        })
    ELSE IF req.headers["Authorization"] == "Bearer expired-token":
      # Under RSA4b1 the expired token never reaches the API. If it does,
      # reject it as the server would, so the client still completes and
      # the failure shows in the assertions below.
      req.respond_with(401, {
        "error": {
          "code": 40142,
          "statusCode": 401,
          "message": "Token expired"
        }
      })
    ELSE:
      # Request with the renewed token succeeds
      req.respond_with(200, [])
  }
)
install_mock(mock_http)

# The key, useTokenAuth and queryTime together make the library sign its
# own token requests and obtain the server time first (RSA9d, RSA10k).
client = Rest(
  options: ClientOptions(
    key: "appId.keyId:keySecret",
    useTokenAuth: true,
    queryTime: true
  )
)
```

### Test Steps
```pseudo
# Obtain the first token. Signing its token request queries /time and
# persists the server-time offset (RSA10k).
AWAIT client.auth.authorize()

# With the offset persisted and the token expired by Ably time, the
# client detects the expiry itself and renews before the request
AWAIT client.channels.get("test").history()
```

### Assertions
```pseudo
# The server time was obtained once and then reused (RSA10k)
time_requests = captured_requests.filter(r => r.path == "/time")
ASSERT time_requests.length == 1

# Two token requests: the first token, and the pre-emptive renewal
token_requests = captured_requests.filter(
  r => r.path matches "/keys/.*/requestToken"
)
ASSERT token_requests.length == 2

# Exactly one history request, and it carried the renewed token
requests_to_history = captured_requests.filter(
  r => r.path == "/channels/test/messages"
)
ASSERT requests_to_history.length == 1
ASSERT requests_to_history[0].headers["Authorization"] == "Bearer fresh-token"

# The expired token never reached the API
ASSERT captured_requests.filter(
  r => r.headers["Authorization"] == "Bearer expired-token"
).length == 0
```

---

## RSA4a2 - No renewal without authCallback

**Test ID**: `rest/unit/RSA4a2/no-renewal-without-callback-0`

**Spec requirement:** Token renewal is not attempted if no renewal mechanism (authCallback/authUrl/key) is available.

Tests that token renewal is not attempted if no renewal mechanism is available.

### Setup
```pseudo
request_count = 0

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    request_count++
    req.respond_with(401, {
      "error": {
        "code": 40142,
        "statusCode": 401,
        "message": "Token expired"
      }
    })
  }
)
install_mock(mock_http)

# Client with explicit token but no authCallback
client = Rest(
  options: ClientOptions(token: "static-token")
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").history() FAILS WITH error
ASSERT error.code == 40171
```

### Assertions
```pseudo
# Only one request was made (no retry)
ASSERT request_count == 1
```

---

## RSA4b - Renewal with authUrl

**Test ID**: `rest/unit/RSA4b/renewal-via-authurl-2`

**Spec requirement:** Token renewal must work via authUrl when a request is rejected with error code 40142.

Tests that token renewal works via authUrl.

### Setup
```pseudo
captured_requests = []
request_count = 0

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    request_count++
    
    IF req.url.host == "example.com":
      # authUrl requests - return tokens
      IF request_count == 1:
        req.respond_with(200, {
          "token": "first-token",
          "expires": now() + 3600000
        })
      ELSE:
        # Second token request (renewal)
        req.respond_with(200, {
          "token": "second-token",
          "expires": now() + 3600000
        })
    ELSE:
      # API requests
      IF request_count == 2:
        # First API request fails
        req.respond_with(401, {
          "error": {"code": 40142, "message": "Token expired"}
        })
      ELSE:
        # Retry succeeds
        req.respond_with(200, [])
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    authUrl: "https://example.com/auth"
  )
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").history()
```

### Assertions
```pseudo
# Two requests to authUrl
auth_requests = captured_requests.filter(
  r => r.url.host == "example.com"
)
ASSERT auth_requests.length == 2

# Two requests to Ably API
api_requests = captured_requests.filter(
  r => r.url.host != "example.com"
)
ASSERT api_requests.length == 2

# Second API request used renewed token
ASSERT api_requests[1].headers["Authorization"] == "Bearer second-token"
```

---

## RSA4b - Renewal limit

**Test ID**: `rest/unit/RSA4b/renewal-limit-no-loop-3`

**Spec requirement:** Token renewal must not loop infinitely if server keeps rejecting tokens.

Tests that token renewal doesn't loop infinitely if server keeps rejecting.

### Setup
```pseudo
callback_count = 0
request_count = 0

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: "token-" + callback_count,
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    request_count++
    # Always return token expired
    req.respond_with(401, {
      "error": {"code": 40142, "message": "Token expired"}
    })
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").history() FAILS WITH error
# Should eventually give up
ASSERT error.code == 40142
```

### Assertions
```pseudo
# The library MUST retry at most once per original request (one renewal
# attempt). After the renewed token is also rejected, the error is
# propagated to the caller.
ASSERT callback_count == 2  # Initial token + one renewal
ASSERT request_count == 2   # Original request + one retry
```

---

## RSC10 - REST request retried after token renewal

**Test ID**: `rest/unit/RSC10/request-retried-after-renewal-0`

**Spec requirement:** If a REST request responds with a token error (401 HTTP status code and an Ably error value 40140 <= code < 40150), then the Auth class is responsible for reissuing a token and the request should be reattempted.

This test verifies the end-to-end flow at the HTTP client level: the original REST API call is transparently retried after the token is renewed, and the caller receives the successful result without knowing a renewal occurred.

Note: The RSA4b tests above verify the auth renewal mechanism in isolation. This RSC10 test verifies the HTTP client's retry behaviour wrapping that mechanism.

### Setup
```pseudo
callback_count = 0
captured_requests = []

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: "token-" + str(callback_count),
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.headers["Authorization"] == "Bearer token-1":
      # First token is rejected
      req.respond_with(401, {
        "error": {
          "code": 40142,
          "statusCode": 401,
          "message": "Token expired"
        }
      })
    ELSE:
      # Renewed token succeeds — return channel status
      req.respond_with(200, {
        "channelId": "test",
        "status": {"isActive": true, "occupancy": {"metrics": {"connections": 0}}}
      })
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
# Call channel.status() — the caller should not see the 401/renewal
result = AWAIT client.channels.get("test").status()
```

### Assertions
```pseudo
# The call succeeded transparently
ASSERT result IS ChannelDetails

# Two HTTP requests were made to /channels/test (original + retry)
channel_requests = captured_requests.filter(r => r.path == "/channels/test")
ASSERT channel_requests.length == 2

# Auth callback was called twice (initial token + renewal)
ASSERT callback_count == 2

# First request used first token, second used renewed token
ASSERT channel_requests[0].headers["Authorization"] == "Bearer token-1"
ASSERT channel_requests[1].headers["Authorization"] == "Bearer token-2"
```

---

## RSC10b - Non-token 401 errors MUST NOT trigger token renewal

**Test ID**: `rest/unit/RSC10b/non-token-401-no-renewal-0`

**Spec requirement:** Only errors with codes in the range 40140–40149 trigger token renewal. Other 401 errors (e.g. 40100 Unauthorized) MUST be propagated immediately without any renewal or retry attempt.

### Setup
```pseudo
callback_count = 0
request_count = 0

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: "token-" + str(callback_count),
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    request_count = request_count + 1
    # Return a 401 with a non-token error code
    req.respond_with(401, {
      "error": {
        "code": 40100,
        "statusCode": 401,
        "message": "Unauthorized"
      }
    })
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").status() FAILS WITH error
ASSERT error.code == 40100
```

### Assertions
```pseudo
# Only one HTTP request — no retry
ASSERT request_count == 1

# Auth callback was called once (initial token only, no renewal)
ASSERT callback_count == 1
```

---

## RSA4b - Token renewal with MessagePack error response

**Test ID**: `rest/unit/RSA4b/renewal-msgpack-response-4`

**Spec requirement:** Token renewal must work correctly when the server returns the 401 token-error response in MessagePack format (which is the default when `useBinaryProtocol: true`). The SDK must decode the msgpack error body to extract the token-error code (40140–40149) and trigger renewal.

### Setup
```pseudo
callback_count = 0
request_count = 0

auth_callback = FUNCTION(params):
  callback_count = callback_count + 1
  RETURN TokenDetails(
    token: "token-" + str(callback_count),
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    request_count = request_count + 1
    IF request_count == 1:
      # First request fails with token expired — returned as msgpack
      req.respond_with(401,
        body: msgpack_encode({
          "error": {
            "code": 40142,
            "statusCode": 401,
            "message": "Token expired"
          }
        }),
        headers: { "Content-Type": "application/x-msgpack" }
      )
    ELSE:
      # Retry succeeds — channel status returned as msgpack
      req.respond_with(200,
        body: msgpack_encode({
          "channelId": "test",
          "status": {"isActive": true, "occupancy": {"metrics": {"connections": 0}}}
        }),
        headers: { "Content-Type": "application/x-msgpack" }
      )
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    authCallback: auth_callback,
    useBinaryProtocol: true  # Default — msgpack
  )
)
```

### Test Steps
```pseudo
result = AWAIT client.channels.get("test").status()
```

### Assertions
```pseudo
# Auth callback was called twice (initial + renewal)
ASSERT callback_count == 2

# Two HTTP requests were made (original + retry)
ASSERT request_count == 2

# Result is successful
ASSERT result IS ChannelDetails
```
