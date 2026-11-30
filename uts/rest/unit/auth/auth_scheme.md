# Auth Scheme Selection Tests

Spec points: `RSA1`, `RSA2`, `RSA3`, `RSA4`, `RSA4a2`, `RSA11`, `RSC1b`

## Test Type
Unit test with mocked HTTP client

## Mock HTTP Infrastructure

See `uts/rest/unit/rest_client.md` for the full Mock HTTP Infrastructure specification. These tests use the same `MockHttpClient` interface with `PendingConnection` and `PendingRequest`.

## Purpose

These tests verify that the library correctly selects between Basic authentication (API key) and Token authentication based on ClientOptions configuration.

### Key Rules

- **Basic auth**: Uses `Authorization: Basic {base64(key)}` header
- **Token auth**: Uses `Authorization: Bearer {token}` header

---

## RSA4 - Basic auth with API key only

**Test ID**: `rest/unit/RSA4/basic-auth-key-only-0`

**Spec requirement:** When only an API key is provided (no clientId), Basic auth is used.

Tests that when only an API key is provided (no clientId), Basic auth is used.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(key: "appId.keyId:keySecret")
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
request = captured_requests[0]

# Basic auth header uses base64-encoded key
expected_auth = "Basic " + base64("appId.keyId:keySecret")
ASSERT request.headers["Authorization"] == expected_auth
```

---

## RSA3 - Token auth with explicit token

**Test ID**: `rest/unit/RSA3/token-auth-explicit-token-0`

**Spec requirement:** When an explicit token is provided, it is used for Bearer auth.

Tests that when an explicit token is provided, it is used for Bearer auth.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(token: "explicit-token-string")
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT request.headers["Authorization"] == "Bearer explicit-token-string"
```

---

## RSA3 - Token auth with TokenDetails

**Test ID**: `rest/unit/RSA3/token-auth-token-details-1`

**Spec requirement:** When TokenDetails is provided, the token string is extracted and used for Bearer auth.

Tests that when TokenDetails is provided, the token string is extracted and used.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    tokenDetails: TokenDetails(
      token: "token-from-details",
      expires: now() + 3600000
    )
  )
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT request.headers["Authorization"] == "Bearer token-from-details"
```

---

## RSA4 - useTokenAuth forces token auth

**Test ID**: `rest/unit/RSA4/use-token-auth-forced-1`

**Spec requirement:** `useTokenAuth: true` forces token auth even with just an API key.

Tests that `useTokenAuth: true` forces token auth even with just an API key.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.path matches "/keys/.*/requestToken":
      # Token request
      req.respond_with(200, {
        "token": "obtained-token",
        "expires": now() + 3600000
      })
    ELSE:
      # API request
      req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    key: "appId.keyId:keySecret",
    useTokenAuth: true
  )
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
# Should obtain token rather than use Basic auth
api_request = captured_requests[1]
ASSERT api_request.headers["Authorization"] == "Bearer obtained-token"
```

---

## RSA4 - authCallback triggers token auth

**Test ID**: `rest/unit/RSA4/auth-callback-triggers-token-2`

**Spec requirement:** Presence of authCallback triggers token auth.

Tests that presence of authCallback triggers token auth.

### Setup
```pseudo
captured_requests = []

auth_callback = FUNCTION(params):
  RETURN TokenDetails(
    token: "callback-token",
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(authCallback: auth_callback)
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT request.headers["Authorization"] == "Bearer callback-token"
```

---

## RSA4 - authUrl triggers token auth

**Test ID**: `rest/unit/RSA4/authurl-triggers-token-3`

**Spec requirement:** Presence of authUrl triggers token auth.

Tests that presence of authUrl triggers token auth.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.url.host == "auth.example.com":
      # authUrl response
      req.respond_with(200, {
        "token": "authurl-token",
        "expires": now() + 3600000
      })
    ELSE:
      # API request
      req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    authUrl: "https://auth.example.com/token"
  )
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
api_request = captured_requests[1]
ASSERT api_request.headers["Authorization"] == "Bearer authurl-token"
```

---

## RSC1b - Error when no auth method available

**Test ID**: `rest/unit/RSC1b/no-auth-method-error-0`

**Spec requirement:** An error is raised when no authentication method is configured (code 40106).

Tests that an error is raised when no authentication method is configured.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions()  # No key, token, or auth callback
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test") FAILS WITH error
ASSERT error.code == 40106  # No authentication method
```

### Assertions
```pseudo
# No HTTP request should have been made
ASSERT captured_requests.length == 0
```

---

## RSA4a2 - Error when token expired and no renewal method

**Test ID**: `rest/unit/RSA4a2/expired-token-no-renewal-0`

**Spec requirement:** Per RSA4a2, when the server responds with a token error (401 HTTP status code and an Ably error value `40140 <= code < 40150`) and there's no way to renew the token, the library indicates an error with error code 40171.

Note: RSA4b1 (pre-emptive local expiry detection) is optional and gated on a persisted server-time offset, so this test does not rely on it; the 40171 error is reached via the server's token error (RSA4a2).

Tests that an appropriate error is raised when a token error is returned by the server and there's no way to renew it.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    # Server rejects the (expired) token with a token error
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

client = Rest(
  options: ClientOptions(
    tokenDetails: TokenDetails(
      token: "expired-token",
      expires: now() - 1000  # Already expired
    )
    # No key, authCallback, or authUrl for renewal
  )
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test") FAILS WITH error
ASSERT error.code == 40171  # Token error with no means of renewal
```

### Assertions
```pseudo
# One request, which the server rejected; RSA4a2 forbids a retry
ASSERT captured_requests.length == 1
```

---

## RSA1 - Auth method priority

**Test ID**: `rest/unit/RSA1/token-auth-takes-precedence-0`

**Spec requirement:** When multiple auth options are provided, token-based auth takes precedence over basic auth.

Tests the priority order when multiple auth options are provided.

### Setup
```pseudo
captured_requests = []

auth_callback = FUNCTION(params):
  RETURN TokenDetails(
    token: "callback-token",
    expires: now() + 3600000
  )

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

# Both key and authCallback provided
client = Rest(
  options: ClientOptions(
    key: "appId.keyId:keySecret",
    authCallback: auth_callback
  )
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
# authCallback takes precedence, so Bearer auth is used
request = captured_requests[0]
ASSERT request.headers["Authorization"] == "Bearer callback-token"
```

---

## RSA2, RSA11 - Basic auth header format

**Test ID**: `rest/unit/RSA2/basic-auth-header-format-0`

**Spec requirement:** Basic auth uses the format `Authorization: Basic {base64(key)}` (RSA2). The API key is Base64-encoded per RFC 7235, with the key name as username and key secret as password (RSA11).

Tests the exact format of Basic auth header.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(key: "app123.key456:secretXYZ")
)
```

### Test Steps
```pseudo
AWAIT client.request("GET", "/channels/test")
```

### Assertions
```pseudo
request = captured_requests[0]

# Verify exact Base64 encoding
# "app123.key456:secretXYZ" base64 encoded
expected = "Basic " + base64("app123.key456:secretXYZ")
ASSERT request.headers["Authorization"] == expected

# The Base64 should NOT have URL-safe encoding (+ and / are valid)
ASSERT request.headers["Authorization"] CONTAINS "Basic "
```

---

## RSC18 - Token auth allowed over non-TLS

**Test ID**: `rest/unit/RSC18/token-auth-over-non-tls-0`

**Spec requirement:** Token auth is allowed over non-TLS connections.

Tests that token auth is allowed over non-TLS connections.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, {"channelId": "test", "status": {"isActive": true}})
  }
)
install_mock(mock_http)

client = Rest(
  options: ClientOptions(
    token: "explicit-token",
    tls: false  # Non-TLS allowed for token auth
  )
)
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").status()
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT request.headers["Authorization"] == "Bearer explicit-token"

# Request should use http:// (non-TLS)
ASSERT request.url.scheme == "http"
```
