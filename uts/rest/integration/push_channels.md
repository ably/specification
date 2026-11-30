# PushChannel Integration Tests

Spec points: `RSH6a`, `RSH7a`, `RSH7b`, `RSH7c`, `RSH7d`

## Test Type
Integration test against Ably sandbox

## Sandbox Setup

Tests run against the Ably Sandbox at `https://sandbox.realtime.ably-nonprod.net`.

### App Provisioning

Uses `ably-common/test-resources/test-app-setup.json` which provides:
- `keys[0]` — full access (default capability `{"*":["*"]}`)
- `keys[1]` — includes `pushenabled:*` with `push-subscribe` capability (and `pushenabled:admin:*` with `push-admin`)

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json

  app_config = parse_json(response.body)
  full_access_key = app_config.keys[0].key_str
  push_subscribe_key = app_config.keys[1].key_str
  app_id = app_config.app_id

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {full_access_key}
```

### Notes
- All clients use `useBinaryProtocol: false` (SDK does not implement msgpack)
- All clients use `endpoint: "nonprod:sandbox"`
- These tests require the platform to support push notifications and the local device to be configurable for push registration. If the sandbox or platform does not support push device registration, these tests should be skipped.
- A device must be registered (via `PUT /push/deviceRegistrations/:deviceId`) before device-based channel subscriptions can be created
- The `PushChannel` methods operate on behalf of the local device — the `LocalDevice` must be configured to simulate a registered push target device

---

## RSH7a, RSH7c — subscribeDevice and unsubscribeDevice round-trip

**Test ID**: `rest/integration/RSH7a/subscribe-unsubscribe-device-0`

| Spec | Requirement |
|------|-------------|
| RSH7a | subscribeDevice() subscribes the local device to push on a channel |
| RSH7a2 | Performs a POST to /push/channelSubscriptions with device id and channel name |
| RSH7c | unsubscribeDevice() unsubscribes the local device from push on a channel |
| RSH7c2 | Performs a DELETE to /push/channelSubscriptions with device id and channel name |
| RSH7a3, RSH7c3 | Both requests include push device authentication |
| RSH6a | Push device authentication is an `X-Ably-DeviceToken` header carrying the `deviceIdentityToken`, and the server accepts it |

Tests the full device subscription lifecycle: register a device, subscribe it to a channel via `PushChannel.subscribeDevice()`, verify the subscription exists, then unsubscribe via `PushChannel.unsubscribeDevice()` and verify it is removed.

The `PushChannel` client uses `push_subscribe_key`. Its `push-subscribe` capability lets it subscribe and unsubscribe only the device it authenticates as, so both calls succeed only if the server accepts the `X-Ably-DeviceToken` header (`RSH6a`). With `full_access_key` the server would accept the calls whatever device header was sent, or none. Registration and server-side verification use a separate client with `full_access_key`, because they need `push-admin`.

### Setup
```pseudo
# Registers the device and verifies subscriptions server-side (needs push-admin)
admin = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: false
))

# Performs the PushChannel operations under test, as the device
client = Rest(options: ClientOptions(
  key: push_subscribe_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: false
))

device_id = "test-device-pushchan-" + random_id()
channel_name = "pushenabled:test-rsh7a-" + random_id()
device_token = "test-apns-token-" + random_id()

# Register the device (required before device subscriptions work) with the
# request that push.admin.deviceRegistrations.save() sends (RSH1b3). It goes
# through request() because the server issues the device's deviceIdentityToken
# in the response body, and DeviceDetails (PCD) has no field to carry it.
registration = AWAIT admin.request("PUT",
  "/push/deviceRegistrations/" + encode_uri_component(device_id),
  version: 3,
  body: {
    "id": device_id,
    "platform": "ios",
    "formFactor": "phone",
    "push": {
      "recipient": { "transportType": "apns", "deviceToken": device_token }
    }
  }
)
ASSERT registration.statusCode == 200

# The response carries deviceIdentityToken as an object:
# {token, keyName, issued, expires, capability}. RSH6a's X-Ably-DeviceToken
# header takes the `token` string inside it, so that is what the LocalDevice
# holds. A token the server did not issue is refused with 400 / 40005.
device_identity_token = registration.items()[0]["deviceIdentityToken"]["token"]

# Configure the local device to match the registered device
client.device = LocalDevice(
  id: device_id,
  deviceIdentityToken: device_identity_token,
  clientId: null
)

channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Subscribe the device to push on this channel
AWAIT channel.push.subscribeDevice()

# Verify subscription exists via admin API
result = AWAIT admin.push.admin.channelSubscriptions.list({
  "channel": channel_name,
  "deviceId": device_id
})
ASSERT result.items.length >= 1

found = false
FOR sub IN result.items:
  IF sub.deviceId == device_id AND sub.channel == channel_name:
    found = true
ASSERT found == true

# Unsubscribe the device
AWAIT channel.push.unsubscribeDevice()

# Verify subscription is removed
result_after = AWAIT admin.push.admin.channelSubscriptions.list({
  "channel": channel_name,
  "deviceId": device_id
})
ASSERT result_after.items.length == 0
```

### Cleanup
```pseudo
AWAIT admin.push.admin.deviceRegistrations.remove(device_id)
```

---

## RSH7b, RSH7d — subscribeClient and unsubscribeClient round-trip

**Test ID**: `rest/integration/RSH7b/subscribe-unsubscribe-client-0`

| Spec | Requirement |
|------|-------------|
| RSH7b | subscribeClient() subscribes the local device's clientId to push on a channel |
| RSH7b2 | Performs a POST to /push/channelSubscriptions with device clientId and channel name |
| RSH7d | unsubscribeClient() unsubscribes the local device's clientId from push on a channel |
| RSH7d2 | Performs a DELETE to /push/channelSubscriptions with device clientId and channel name |

Tests the full client subscription lifecycle: configure a local device with a `clientId`, subscribe via `PushChannel.subscribeClient()`, verify the subscription exists, then unsubscribe via `PushChannel.unsubscribeClient()` and verify it is removed.

### Setup
```pseudo
client = Rest(options: ClientOptions(
  key: full_access_key,
  endpoint: "nonprod:sandbox",
  useBinaryProtocol: false
))

client_id = "test-client-pushchan-" + random_id()
channel_name = "pushenabled:test-rsh7b-" + random_id()

# Configure the local device with a clientId
# subscribeClient does not require device registration — it subscribes
# by clientId, not by deviceId. subscribeClient and unsubscribeClient send
# no X-Ably-DeviceToken header, so the deviceIdentityToken here is a
# deliberate placeholder, unlike the issued token in the RSH7a test
client.device = LocalDevice(
  id: "test-device-" + random_id(),
  deviceIdentityToken: "test-device-identity-token",
  clientId: client_id
)

channel = client.channels.get(channel_name)
```

### Test Steps
```pseudo
# Subscribe the client to push on this channel
AWAIT channel.push.subscribeClient()

# Verify subscription exists via admin API
result = AWAIT client.push.admin.channelSubscriptions.list({
  "channel": channel_name,
  "clientId": client_id
})
ASSERT result.items.length >= 1

found = false
FOR sub IN result.items:
  IF sub.clientId == client_id AND sub.channel == channel_name:
    found = true
ASSERT found == true

# Unsubscribe the client
AWAIT channel.push.unsubscribeClient()

# Verify subscription is removed
result_after = AWAIT client.push.admin.channelSubscriptions.list({
  "channel": channel_name,
  "clientId": client_id
})
ASSERT result_after.items.length == 0
```
