# REST Client Tests

Spec points: `RSC5`, `RSC7`, `RSC7c`, `RSC7d`, `RSC7e`, `RSC8`, `RSC8a`, `RSC8b`, `RSC8c`, `RSC8d`, `RSC8e`, `RSC13`, `RSC17`, `RSC18`

## Test Type
Unit test with mocked HTTP client

## Mock HTTP Infrastructure

See `uts/rest/unit/helpers/mock_http.md` for the full Mock HTTP Infrastructure specification.

---

## RSC5 - Auth Attribute

**Test ID**: `rest/unit/RSC5/auth-attribute-accessible-0`

**Spec requirement:** `RestClient#auth` attribute provides access to the `Auth` object that was instantiated with the `ClientOptions` provided in the `RestClient` constructor.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret"
))
```

### Assertions
```pseudo
ASSERT client.auth IS NOT null
ASSERT client.auth IS Auth
```

---

## RSC7e - X-Ably-Version header

**Test ID**: `rest/unit/RSC7e/ably-version-header-0`

**Spec requirement:** All REST requests must include the `X-Ably-Version` header with the spec version.

Tests that all REST requests include the `X-Ably-Version` header.

### Setup
```pseudo
captured_request = null

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_request = req
    req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
AWAIT client.time()
```

### Assertions
```pseudo
ASSERT captured_request IS NOT null
ASSERT "X-Ably-Version" IN captured_request.headers
ASSERT captured_request.headers["X-Ably-Version"] matches pattern "[0-9.]+"
```

---

## RSC7d, RSC7d1, RSC7d2 - Ably-Agent header

**Test ID**: `rest/unit/RSC7d/ably-agent-header-format-0`

| Spec | Requirement |
|------|-------------|
| RSC7d | All requests must include Ably-Agent header |
| RSC7d1 | Header format: space-separated key/value pairs |
| RSC7d2 | Must include library name and version |

Tests that all REST requests include the `Ably-Agent` header with correct format.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
AWAIT client.time()
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT "Ably-Agent" IN request.headers

agent = request.headers["Ably-Agent"]
# Format: key[/value] entries joined by spaces
# Must include at least library name/version
ASSERT agent matches pattern "ably-[a-z]+/[0-9]+\\.[0-9]+\\.[0-9]+"
# May include additional entries like platform info
```

---

## RSC7c - Request ID when addRequestIds enabled

**Test ID**: `rest/unit/RSC7c/request-id-included-0`

**Spec requirement:** When `addRequestIds` is true, all requests must include a `request_id` query parameter with a unique URL-safe identifier.

Tests that `request_id` query parameter is included when `addRequestIds` is true.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  addRequestIds: true
))
```

### Test Steps
```pseudo
AWAIT client.time()
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT "request_id" IN request.url.query_params

request_id = request.url.query_params["request_id"]
# Should be url-safe base64 encoded, at least 12 characters (9 bytes base64)
ASSERT request_id.length >= 12
ASSERT request_id matches pattern "[A-Za-z0-9_-]+"
```

---

## RSC7c - Request ID preserved on fallback retry

**Test ID**: `rest/unit/RSC7c/request-id-preserved-fallback-1`

**Spec requirement:** The same `request_id` must be preserved when retrying a failed request to fallback hosts.

Tests that the same `request_id` is used when retrying to a fallback host.

### Setup
```pseudo
request_count = 0
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    request_count++
    IF request_count == 1:
      # First request fails with 500 (triggers fallback retry)
      req.respond_with(500, { "error": { "message": "Internal error", "code": 50000, "statusCode": 500 } })
    ELSE:
      # Retry succeeds
      req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  addRequestIds: true,
  fallbackHosts: ["a.example.com", "b.example.com"]
))
```

### Test Steps
```pseudo
AWAIT client.time()
```

### Assertions
```pseudo
ASSERT captured_requests.length == 2

request_id_1 = captured_requests[0].url.query_params["request_id"]
request_id_2 = captured_requests[1].url.query_params["request_id"]

ASSERT request_id_1 == request_id_2  # Same ID for retry
```

---

## RSC8a, RSC8b - Protocol selection

**Test ID**: `rest/unit/RSC8a/protocol-selection-0`

| Spec | Requirement |
|------|-------------|
| RSC8a | MessagePack protocol is used by default |
| RSC8b | JSON protocol used when `useBinaryProtocol` is false |

Tests that the correct protocol (MessagePack or JSON) is used based on configuration.

**Note:** This test covers both `Content-Type` and `Accept` headers for the configured protocol. RSC8c below tests the same assertions in a single-case form for clarity. The two tests are complementary — RSC8a/b focuses on protocol *selection*, RSC8c on header *consistency*.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(201, { "serials": ["s1"] })
  }
)
install_mock(mock_http)
```

### Test Cases

| ID | useBinaryProtocol | Expected Content-Type |
|----|-------------------|----------------------|
| 1 | `true` (default) | `application/x-msgpack` |
| 2 | `false` | `application/json` |

### Test Steps
```pseudo
FOR EACH test_case IN test_cases:
  captured_requests = []

  client = Rest(options: ClientOptions(
    key: "appId.keyId:keySecret",
    useBinaryProtocol: test_case.useBinaryProtocol
  ))

  AWAIT client.channels.get("test").publish(name: "e", data: "d")

  request = captured_requests[0]
  ASSERT request.headers["Content-Type"] == test_case.expected_content_type
  ASSERT request.headers["Accept"] == test_case.expected_content_type
```

---

## RSC8c - Accept and Content-Type headers

**Test ID**: `rest/unit/RSC8c/accept-content-type-headers-0`

**Spec requirement:** Accept and Content-Type headers must match the configured protocol (application/json or application/x-msgpack).

Tests that Accept and Content-Type headers reflect the configured protocol.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(201, { "serials": ["s1"] })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: false  # JSON for easier inspection
))
```

### Test Steps
```pseudo
AWAIT client.channels.get("test").publish(name: "e", data: "d")
```

### Assertions
```pseudo
request = captured_requests[0]
ASSERT request.headers["Accept"] == "application/json"
ASSERT request.headers["Content-Type"] == "application/json"
```

---

## RSC8d - Handle mismatched response Content-Type

**Test ID**: `rest/unit/RSC8d/mismatched-response-content-type-0`

**Spec requirement:** The client must be able to decode responses in either JSON or MessagePack format, regardless of which format was requested.

Tests that responses with different Content-Type than requested are still processed if supported.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    # Client requests JSON but server returns msgpack
    req.respond_with(200,
      body: msgpack_encode([1234567890000]),
      headers: { "Content-Type": "application/x-msgpack" }
    )
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: false  # Client prefers JSON
))
```

### Test Steps
```pseudo
result = AWAIT client.time()
```

### Assertions
```pseudo
# Should successfully parse msgpack response despite requesting JSON
ASSERT result IS DateTime OR result == 1234567890000
```

---

## RSC8e - Unsupported Content-Type handling

**Test ID**: `rest/unit/RSC8e/unsupported-content-type-0`

**Spec requirement:** When the server returns an unsupported Content-Type, the client must raise an error with code 40013 for 2xx responses, or propagate the HTTP status code for error responses.

Tests error handling when server returns unsupported Content-Type.

### Test Cases

| ID | Status Code | Content-Type | Expected Error Code |
|----|-------------|--------------|---------------------|
| 1 | 500 | `text/html` | 500 (status propagated) |
| 2 | 200 | `text/html` | 40013 |

### Setup (Case 1 - Error status)
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(500,
      body: "<html>Server Error</html>",
      headers: { "Content-Type": "text/html" }
    )
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps (Case 1)
```pseudo
AWAIT client.time() FAILS WITH error
ASSERT error.statusCode == 500
# Note: the error message is not asserted here because the 500 path
# hits the SDK's generic error-response handling (which attempts to
# parse the body as a JSON error and falls back to a generic message).
# The key assertion is that the HTTP status code is propagated.
```

### Setup (Case 2 - Success status but bad content)
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200,
      body: "<html>OK</html>",
      headers: { "Content-Type": "text/html" }
    )
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps (Case 2)
```pseudo
AWAIT client.time() FAILS WITH error
ASSERT error.statusCode == 400
ASSERT error.code == 40013
```

---

## RSC8 - Error response decoded from MessagePack

**Test ID**: `rest/unit/RSC8/error-decoded-from-msgpack-0`

**Spec requirement:** When the server returns an error response with `Content-Type: application/x-msgpack`, the SDK must decode the error body using MessagePack (not JSON). The error code, status code, and message must be correctly extracted. This is the default behaviour when `useBinaryProtocol` is `true` (the default), because the `Accept: application/x-msgpack` header causes the server to return all responses — including errors — in MessagePack format.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(400,
      body: msgpack_encode({
        "error": {
          "code": 40099,
          "statusCode": 400,
          "message": "Test error"
        }
      }),
      headers: { "Content-Type": "application/x-msgpack" }
    )
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  useBinaryProtocol: true  # Default — server returns msgpack
))
```

### Test Steps
```pseudo
AWAIT client.time() FAILS WITH error
```

### Assertions
```pseudo
ASSERT error.code == 40099
ASSERT error.statusCode == 400
ASSERT error.message == "Test error"
```

### Note
A common implementation bug is to always parse error response bodies as JSON
(e.g. `response.json()`), regardless of the response `Content-Type`. When the
server returns a MessagePack-encoded error body, the JSON parse fails silently
and the SDK falls back to a generic error code (e.g. 50000 InternalError),
losing the real error information. The SDK must check the response
`Content-Type` and use the appropriate deserializer.

---

## RSC13 - Request timeouts

**Test ID**: `rest/unit/RSC13/request-timeout-enforced-0`

**Spec requirement:** HTTP requests must respect the `httpRequestTimeout` option and fail with code 50003 when the timeout is exceeded.

Tests that configured timeouts are applied to HTTP requests.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success()
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  httpRequestTimeout: 1000,  # 1 second timeout
  fallbackHosts: []  # No fallback (RSC15m), so the timeout is observed on the primary host
))
```

### Test Steps
```pseudo
time_future = client.time()

# Wait for request and respond with delay
request = AWAIT mock_http.await_request()
request.respond_with_delay(5000, 200, [1234567890000])

AWAIT time_future FAILS WITH error
ASSERT error.code == 50003 OR error.message CONTAINS "timeout"
```

### Note
The timeout must be enforced at the SDK level (wrapping the HTTP execute call),
not solely by the HTTP library's built-in timeout. HTTP library timeouts
typically do not fire with mock clients since no real network I/O occurs.

The recommended implementation pattern is:
- The mock client's `execute()` sleeps for the configured delay before returning
- The SDK wraps the `execute()` call with its own timeout (using the language's
  async timeout mechanism)
- The SDK timeout fires before the mock delay completes, producing the expected error

This avoids requiring complex async connection-level mocking (`await_request` /
`respond_with_delay`) and keeps the test fast — the test only waits for the
short timeout duration (e.g. 100ms), not the full mock delay.

---

## RSC17 - ClientId Attribute

**Test ID**: `rest/unit/RSC17/client-id-from-options-0`

**Spec requirement:** When instantiating a `RestClient`, if a `clientId` attribute is set in `ClientOptions`, then the `Auth#clientId` attribute will contain the provided `clientId`.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: "appId.keyId:keySecret",
  clientId: "explicit-client-id"
))
```

### Assertions
```pseudo
ASSERT client.clientId == "explicit-client-id"
ASSERT client.clientId == client.auth.clientId
```

---

## RSC18 - TLS configuration

**Test ID**: `rest/unit/RSC18/tls-controls-protocol-scheme-0`

**Spec requirement:** The `tls` option controls whether HTTPS (true, default) or HTTP (false) is used for REST requests.

Tests that TLS setting controls protocol used.

The client authenticates with a token rather than a key. RSC18 makes Basic Auth over HTTP an error, and an implementation may raise it as early as construction (see `basic-auth-over-http-rejected-1`), so a key-based client cannot be relied on to reach the request when `tls` is false. Token auth is permitted over HTTP, so both cases are valid whenever the implementation applies that check.

### Test Cases

| ID | tls | Expected Scheme |
|----|-----|-----------------|
| 1 | `true` (default) | `https` |
| 2 | `false` | `http` |

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)
```

### Test Steps
```pseudo
FOR EACH test_case IN test_cases:
  captured_requests = []

  client = Rest(options: ClientOptions(
    token: "some-token-string",
    tls: test_case.tls
  ))

  AWAIT client.time()

  request = captured_requests[0]
  ASSERT request.url.scheme == test_case.expected_scheme
```

---

## RSC18 - Basic auth over HTTP rejected

**Test ID**: `rest/unit/RSC18/basic-auth-over-http-rejected-1`

**Spec requirement:** RSC18 / RSA1 — Any attempt to use Basic Auth (API key) over HTTP without TLS must result in an error, as private keys cannot be submitted over an insecure connection. Token authentication is permitted over HTTP.

Tests that Basic authentication is rejected when TLS is disabled. The spec imposes no timing on when the error surfaces, so the failure is accepted whether it is raised at construction time or when the first request is attempted; the only requirement is that no request reaches the transport carrying the key over plaintext.

The request is an authenticated one. `time()` is unauthenticated (RSC16) and sends no `Authorization` header, so an implementation that rejects Basic Auth when a request is made has nothing to reject on `time()` and rightly lets it through.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    req.respond_with(200, [1234567890000])
  }
)
install_mock(mock_http)
```

### Test Steps
```pseudo
error = null
TRY:
  client = Rest(options: ClientOptions(
    key: "appId.keyId:keySecret",
    tls: false
  ))
  # Attempt an authenticated request; the client may instead have failed at construction above.
  AWAIT client.request("GET", "/channels/test", version: 3)
CATCH e:
  error = e
END
```

### Assertions
```pseudo
# An error must have surfaced by the time the request would have been sent.
ASSERT error IS NOT null
ASSERT error.message CONTAINS "insecure" OR error.message CONTAINS "TLS"

# No request carrying the key must have reached the transport over plaintext.
ASSERT captured_requests.length == 0
```

---

## RSC18 - Token auth over HTTP allowed

**Test ID**: `rest/unit/RSC18/token-auth-over-http-allowed-2`

**Spec requirement:** RSC18 rejects only Basic Auth over HTTP. Token authentication is permitted over HTTP.

Tests that an authenticated request with token auth is sent over HTTP when TLS is disabled. The request is an authenticated one so that the token is actually sent: `time()` is unauthenticated (RSC16) and would pass without exercising token auth at all.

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

client = Rest(options: ClientOptions(
  token: "some-token-string",
  tls: false
))
```

### Test Steps
```pseudo
response = AWAIT client.request("GET", "/channels/test", version: 3)
```

### Assertions
```pseudo
ASSERT response.statusCode == 200
ASSERT captured_requests.length == 1
ASSERT captured_requests[0].url.scheme == "http"
ASSERT captured_requests[0].headers["Authorization"] STARTS WITH "Bearer "
```

---

## Test Infrastructure Notes

See `uts/rest/unit/helpers/mock_http.md` for mock installation, test isolation, and timer mocking guidance.
