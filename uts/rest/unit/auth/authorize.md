# Auth.authorize() Tests

Spec points: `RSA10`, `RSA10a`, `RSA10b`, `RSA10e`, `RSA10g`, `RSA10i`, `RSA10j`, `RSA10k`, `RSA16c`

## Test Type
Unit test with mocked HTTP client and/or mocked authCallback

## Mock HTTP Infrastructure

See `uts/rest/unit/rest_client.md` for the full Mock HTTP Infrastructure specification. These tests use the same `MockHttpClient` interface with `PendingConnection` and `PendingRequest`.

---

## RSA10a - authorize() with default tokenParams

**Test ID**: `rest/unit/RSA10a/authorize-default-params-0`

**Spec requirement:** `authorize()` obtains a token using configured defaults.

Tests that `authorize()` obtains a token using configured defaults.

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
        "expires": now() + 3600000,
        "keyName": "appId.keyId"
      })
    ELSE:
      # Subsequent request to verify token is used
      req.respond_with(200, { "channelId": "test", "status": { "isActive": true } })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
token_details = AWAIT client.auth.authorize()
```

### Assertions
```pseudo
ASSERT token_details IS TokenDetails
ASSERT token_details.token == "obtained-token"

# Verify token is now used for requests
AWAIT client.channels.get("test").status()
ASSERT captured_requests.last.headers["Authorization"] == "Bearer obtained-token"
```

---

## RSA10b - authorize() with explicit tokenParams

**Test ID**: `rest/unit/RSA10b/authorize-explicit-params-0`

**Spec requirement:** Provided `tokenParams` override defaults in authorize().

Tests that provided `tokenParams` override defaults.

### Setup
```pseudo
callback_params = []

mock_auth_callback = (params) => {
  callback_params.append(params)
  RETURN TokenDetails(token: "callback-token", expires: now() + 3600000)
}

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(
  authCallback: mock_auth_callback,
  clientId: "default-client"  # Default TokenParams
))
```

### Test Steps
```pseudo
AWAIT client.auth.authorize(
  tokenParams: TokenParams(
    clientId: "override-client",
    ttl: 7200000
  )
)
```

### Assertions
```pseudo
params = callback_params[0]
ASSERT params.clientId == "override-client"  # Overridden
ASSERT params.ttl == 7200000
```

---

## RSA10g - authorize() saves tokenParams for reuse

**Test ID**: `rest/unit/RSA10g/authorize-saves-params-0`

**Spec requirement:** `tokenParams` provided to `authorize()` are saved and reused on subsequent token requests.

Tests that `tokenParams` provided to `authorize()` are saved and reused.

### Setup
```pseudo
callback_invocations = []

mock_auth_callback = (params) => {
  callback_invocations.append(params)
  RETURN TokenDetails(
    token: "token-" + str(callback_invocations.length),
    expires: now() + 3600000
  )
}

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200, [])
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(authCallback: mock_auth_callback))
```

### Test Steps
```pseudo
# First authorize with custom params
AWAIT client.auth.authorize(
  tokenParams: TokenParams(clientId: "saved-client", ttl: 3600000)
)

# Second authorize without explicit params — RSA10a: authorize() always requests
# a new token, so the callback runs again and must receive the saved params.
# (Deterministic: no short-expiry token or real-time wait needed.)
AWAIT client.auth.authorize()
```

### Assertions
```pseudo
ASSERT callback_invocations.length == 2

# Second callback should have received the saved params
ASSERT callback_invocations[1].clientId == "saved-client"
ASSERT callback_invocations[1].ttl == 3600000
```

---

## RSA16c - authorize() updates Auth.tokenDetails

**Test ID**: `rest/unit/RSA16c/authorize-updates-token-details-0`

**Spec requirement:** After `authorize()`, `auth.tokenDetails` reflects the new token.

Tests that after `authorize()`, `auth.tokenDetails` reflects the new token.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200, {
      "token": "new-token",
      "expires": now() + 3600000,
      "keyName": "appId.keyId",
      "clientId": "token-client"
    })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
ASSERT client.auth.tokenDetails IS null  # Before authorize

result = AWAIT client.auth.authorize()
```

### Assertions
```pseudo
ASSERT client.auth.tokenDetails IS NOT null
ASSERT client.auth.tokenDetails.token == "new-token"
ASSERT client.auth.tokenDetails.clientId == "token-client"
ASSERT client.auth.tokenDetails == result  # Same object
```

---

## RSA10e - authorize() obtains the token via authOptions

**Test ID**: `rest/unit/RSA10e/authorize-replaces-auth-options-0`

**Spec requirement:** When the `authOptions` passed to `authorize()` contain a way of obtaining a token (here an `authCallback`), that is used to obtain the new token in place of the stored one.

Tests that an `authCallback` passed in `authOptions` is used to obtain the token instead of the one configured on the constructor.

### Setup
```pseudo
original_callback_called = false
new_callback_called = false

original_callback = (params) => {
  original_callback_called = true
  RETURN TokenDetails(token: "original", expires: now() + 3600000)
}

new_callback = (params) => {
  new_callback_called = true
  RETURN TokenDetails(token: "new", expires: now() + 3600000)
}

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(authCallback: original_callback))
```

### Test Steps
```pseudo
AWAIT client.auth.authorize(
  authOptions: AuthOptions(authCallback: new_callback)
)
```

### Assertions
```pseudo
ASSERT original_callback_called == false
ASSERT new_callback_called == true
```

---

## RSA10j - authorize() authOptions argument supersedes stored key

**Test ID**: `rest/unit/RSA10j/authorize-supersedes-authoptions-key-0`

**Spec requirement:** Per `RSA8e`/`RSA10j`, an `AuthOptions` argument passed to `authorize()` supersedes the stored `AuthOptions` in their entirety rather than being merged with them. `AuthOptions#key` is one such attribute, so a `key` configured on the constructor is discarded when the `AuthOptions` argument omits one, leaving the client with no key.

Tests that an `AuthOptions` argument to `authorize()` replaces the stored auth options wholesale, so the constructor key does not survive, and a subsequent `authorize()` that has no other means of authenticating fails.

Note: `features.md` names no error code for an `authorize()` whose `AuthOptions` leave no means of obtaining a token, and implementations differ. One that validates the auth options before requesting a token fails with `40106` / `401`, the code `RSC1b` gives for "no API key, no token and no means to create a token". One that goes on to request a token and finds no way to do so fails with `40171` / `403`, the code `RSA4a` uses for a client with no means to renew its token. Both are correct readings of the spec, so the assertions accept either pair.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.url.host == "new-auth.example.com":
      # The authUrl passed to the first authorize() returns TokenDetails
      req.respond_with(200, {
        "token": "token-via-authurl",
        "expires": now() + 3600000
      })
    ELSE IF req.path matches "/keys/.*/requestToken":
      req.respond_with(200, {
        "token": "token-via-key",
        "expires": now() + 3600000,
        "keyName": "appId.keyId"
      })
    ELSE:
      req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
# Supersede the stored AuthOptions with an argument that carries an authUrl but no key.
# Per RSA8e/RSA10j the stored AuthOptions (including the constructor key) are replaced
# wholesale, so the client no longer holds a key.
token_details = AWAIT client.auth.authorize(
  authOptions: AuthOptions(
    authUrl: "https://new-auth.example.com/token"
  )
)
ASSERT token_details.token == "token-via-authurl"

# A further authorize() with an empty AuthOptions argument again supersedes the stored
# options, leaving no key, no authUrl and no authCallback: no means of authenticating remains.
AWAIT client.auth.authorize(
  authOptions: AuthOptions()
) FAILS WITH error
```

### Assertions
```pseudo
# The constructor key was superseded, so the final authorize() has no key to sign a
# token request with and no other credentials. See the note above for the two codes.
ASSERT (error.code == 40106 AND error.statusCode == 401)
    OR (error.code == 40171 AND error.statusCode == 403)

# The key was never used to request a token
ASSERT captured_requests.filter(r => r.path matches "/keys/.*/requestToken").length == 0
```

---

## RSA10a - authorize() when already authorized

**Test ID**: `rest/unit/RSA10a/authorize-replaces-existing-token-1`

**Spec requirement:** Calling `authorize()` when a valid token exists obtains a new token.

Tests that calling `authorize()` when a valid token exists obtains a new token.

### Setup
```pseudo
token_count = 0

mock_auth_callback = (params) => {
  token_count = token_count + 1
  RETURN TokenDetails(
    token: "token-" + str(token_count),
    expires: now() + 3600000
  )
}

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    req.respond_with(200, {"channelId": "test"})
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(authCallback: mock_auth_callback))
```

### Test Steps
```pseudo
result1 = AWAIT client.auth.authorize()
result2 = AWAIT client.auth.authorize()
```

### Assertions
```pseudo
ASSERT result1.token == "token-1"
ASSERT result2.token == "token-2"
ASSERT client.auth.tokenDetails.token == "token-2"
```

---

## RSA10k - authorize() with queryTime option

**Test ID**: `rest/unit/RSA10k/authorize-query-time-0`

**Spec requirement:** `queryTime: true` causes time to be queried from server before requesting token.

Tests that `queryTime: true` causes time to be queried from server.

### Setup
```pseudo
captured_requests = []

mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
    captured_requests.append(req)
    IF req.url.path == "/time":
      # Time query
      req.respond_with(200, [1234567890000])
    ELSE:
      # Token request
      req.respond_with(200, {
        "token": "time-synced-token",
        "expires": 1234567890000 + 3600000
      })
  }
)
install_mock(mock_http)

client = Rest(options: ClientOptions(key: "appId.keyId:keySecret"))
```

### Test Steps
```pseudo
AWAIT client.auth.authorize(
  authOptions: AuthOptions(queryTime: true)
)
```

### Assertions
```pseudo
# Should have made two requests: time query + token request
time_request = captured_requests.find(r => r.url.path == "/time")
ASSERT time_request IS NOT null
```

---

## RSA10i - authorize() error handling

**Test ID**: `rest/unit/RSA10i/authorize-error-propagated-0`

**Spec requirement:** Errors during authorization are properly propagated to the caller.

Tests that errors during authorization are properly propagated.

### Setup
```pseudo
mock_http = MockHttpClient(
  onConnectionAttempt: (conn) => conn.respond_with_success(),
  onRequest: (req) => {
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

client = Rest(options: ClientOptions(key: "invalid.key:secret"))
```

### Test Steps
```pseudo
AWAIT client.auth.authorize() FAILS WITH error
ASSERT error.code == 40100
ASSERT error.statusCode == 401
```
