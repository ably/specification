# UTS Test Spec Completion Status

This matrix lists all spec items from the [Ably features spec](../../specifications/features.md) and indicates which have a UTS test specification.

**Legend:**
- **Yes** — UTS test spec exists covering this item
- **Partial** — some sub-items covered, others not
- *blank* — no UTS test spec exists

---

## Specification and Protocol Versions

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| CSV1–CSV2 | Specification & protocol versions | Information only |

## Client Library Endpoint Configuration

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| REC1 | Primary domain determination (REC1a–REC1d2) | Yes — `rest/unit/fallback.md` |
| REC2 | Fallback domains determination (REC2a–REC2c6) | Yes — `rest/unit/fallback.md` |
| REC3 | Connectivity check URL (REC3a–REC3b) | Yes — `realtime/unit/connection/connectivity_check_test.md` |

---

## REST Client Library

### RestClient

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSC1 | Constructor options (RSC1a–RSC1c) | Yes — `realtime/unit/client/realtime_client.md` |
| RSC2 | Logger default | Yes — `rest/unit/logging.md` |
| RSC3 | Log level configuration | Yes — `rest/unit/logging.md` |
| RSC4 | Custom logger | Yes — `rest/unit/logging.md` |
| RSC5 | Auth object attribute | Yes — `rest/unit/rest_client.md` |
| RSC6 | Stats function (RSC6a–RSC6b4) | Yes — `rest/unit/stats.md`, `rest/integration/time_stats.md` |
| RSC7 | HTTP request headers (RSC7a–RSC7d7) | Yes — `rest/unit/rest_client.md` |
| RSC8 | Protocol support (RSC8a–RSC8e2) | Yes — `rest/unit/rest_client.md` |
| RSC9 | Auth usage for authentication | Information only |
| RSC10 | Token error retry handling | Yes — `rest/unit/auth/token_renewal.md`, `rest/integration/auth.md` |
| RSC13 | Connection and request timeouts | Yes — `rest/unit/rest_client.md` |
| RSC15 | Host fallback behaviour (RSC15a–RSC15n) | Yes — `rest/unit/fallback.md`, `rest/integration/proxy/rest_fallback.md` |
| RSC16 | Time function | Yes — `rest/unit/time.md`, `rest/integration/time_stats.md` |
| RSC17 | ClientId attribute | Yes — `rest/unit/rest_client.md` |
| RSC18 | TLS configuration | Yes — `rest/unit/rest_client.md`, `rest/unit/time.md` |
| RSC19 | Request function (RSC19a–RSC19f1) | Yes — `rest/unit/request.md` |
| RSC20 | Deprecated exception reporting (RSC20a–RSC20f) |N/A |
| RSC21 | Push object attribute | Yes — `rest/unit/push/push_admin_publish.md` (RSH1 type assertions) |
| RSC22 | BatchPublish (RSC22a–RSC22d) | Yes — `rest/unit/batch_publish.md` |
| RSC23 | Deleted | N/A |
| RSC24 | BatchPresence | Yes — `rest/unit/batch_presence.md`, `rest/integration/batch_presence.md` |
| RSC25 | Request endpoint | Yes — `rest/unit/request_endpoint.md` |
| RSC26 | CreateWrapperSDKProxy (RSC26a–RSC26c) | |

### Auth

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSA1 | Basic Auth requires HTTPS | Yes — `rest/unit/auth/auth_scheme.md` |
| RSA2 | Basic Auth default | Yes — `rest/unit/auth/auth_scheme.md` |
| RSA3 | Token Auth support (RSA3a–RSA3d) | Yes — `rest/unit/auth/auth_scheme.md` |
| RSA4 | Token Auth selection logic (RSA4a–RSA4g) | Yes — `rest/unit/auth/auth_scheme.md` covers RSA4, RSA4b; `rest/unit/auth/token_renewal.md` covers RSA4b4; `realtime/unit/auth/connection_auth_test.md` covers RSA4; `realtime/unit/connection/error_reason_test.md` covers RSA4c1, RSA4d; `realtime/unit/auth/token_expiry_non_renewable_test.md` covers RSA4a, RSA4a1, RSA4a2; `realtime/unit/auth/auth_callback_errors_test.md` covers RSA4c, RSA4c1–RSA4c3, RSA4d, RSA4e, RSA4f; `realtime/integration/auth/token_renewal_test.md` covers RSA4b |
| RSA5 | TTL for tokens | Yes — `rest/unit/auth/token_request_params.md`, `rest/integration/auth.md` |
| RSA6 | Capability JSON | Yes — `rest/unit/auth/token_request_params.md`, `rest/integration/auth.md` |
| RSA7 | ClientId and authenticated clients (RSA7a–RSA7e2) | Partial — `rest/unit/auth/client_id.md` covers RSA7, RSA7a–RSA7c; `realtime/integration/auth.md` covers RSA7 |
| RSA8 | RequestToken function (RSA8a–RSA8g) | Partial — `rest/unit/auth/auth_callback.md` covers RSA8c, RSA8d; `realtime/unit/auth/connection_auth_test.md` covers RSA8d; `rest/integration/auth.md` covers RSA8; `realtime/integration/auth.md` covers RSA8 |
| RSA9 | CreateTokenRequest (RSA9a–RSA9i) | Partial — `rest/integration/auth.md` covers RSA9; `realtime/integration/auth/token_request_test.md` covers RSA9a, RSA9g |
| RSA10 | Authorize function (RSA10a–RSA10l) | Partial — `rest/unit/auth/authorize.md` covers RSA10a, RSA10b, RSA10e, RSA10g, RSA10i, RSA10j, RSA10k |
| RSA11 | Base64 encoded API key | Yes — `rest/unit/auth/auth_scheme.md` (with RSA2) |
| RSA12 | Auth#clientId attribute (RSA12a–RSA12b) | Yes — `rest/unit/auth/client_id.md` |
| RSA14 | Error when token auth selected without token | Yes — `rest/unit/auth/token_renewal.md`, `rest/integration/auth.md` |
| RSA15 | ClientId validation (RSA15a–RSA15c) | Yes — `rest/unit/auth/client_id.md`, `realtime/integration/auth.md` (RSA15c Realtime case) |
| RSA16 | TokenDetails attribute (RSA16a–RSA16d) | Yes — `rest/unit/auth/token_details.md`; `rest/unit/auth/authorize.md` covers RSA16c |
| RSA17 | RevokeTokens (RSA17a–RSA17g) | Yes — `rest/unit/auth/revoke_tokens.md`, `rest/integration/revoke_tokens.md` |

### Channels (REST)

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSN1–RSN4 | REST channels collection (RSN1–RSN4c) | Yes — `rest/unit/channels_collection.md` |

### RestChannel

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSL1 | Publish function (RSL1a–RSL1n1) | Yes — `rest/unit/channel/publish.md`, `rest/unit/channel/publish_result.md`, `rest/integration/publish.md`, `rest/integration/mutable_messages.md` |
| RSL1k | Idempotent publishing (RSL1k1–RSL1k5) | Yes — `rest/unit/channel/idempotency.md`, `rest/integration/proxy/rest_fallback.md` (RSL1k4 pending proxy enhancement) |
| RSL2 | History function (RSL2a–RSL2b3) | Yes — `rest/unit/channel/history.md`, `rest/integration/history.md` |
| RSL3 | Presence attribute | Yes — `rest/unit/presence/rest_presence.md` (with RSP1a) |
| RSL4 | Message encoding (RSL4a–RSL4d4) | Yes — `rest/unit/encoding/message_encoding.md`, `realtime/integration/channels/channel_publish_test.md` |
| RSL5 | Message encryption (RSL5a–RSL5c) | |
| RSL6 | Message decoding (RSL6a–RSL6b) | Yes — `rest/unit/encoding/message_encoding.md`, `realtime/integration/channels/channel_publish_test.md` covers RSL6, RSL6a2 |
| RSL7 | SetOptions function | Yes — `rest/unit/channel/rest_channel_attributes.md` |
| RSL8 | Status function (RSL8a) | Yes — `rest/unit/channel/rest_channel_attributes.md` |
| RSL9 | Name attribute | Yes — `rest/unit/channel/rest_channel_attributes.md` |
| RSL10 | Annotations attribute | Yes — `rest/unit/channel/annotations.md` |
| RSL11 | GetMessage function (RSL11a–RSL11c) | Yes — `rest/unit/channel/get_message.md`, `rest/integration/mutable_messages.md` |
| RSL14 | GetMessageVersions (RSL14a–RSL14c) | Yes — `rest/unit/channel/message_versions.md`, `rest/integration/mutable_messages.md` |
| RSL15 | UpdateMessage/DeleteMessage/AppendMessage/PatchMessage (RSL15a–RSL15h) | Yes — `rest/unit/channel/update_delete_message.md`, `rest/unit/channel/patch_message.md`, `rest/integration/mutable_messages.md` |

### Plugins

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| PC1–PC5 | Plugin architecture, VCDiff, Objects | Partial — `realtime/unit/channels/channel_delta_decoding.md` covers PC3, PC3a; `realtime/integration/delta_decoding_test.md` covers PC3 |
| PT1–PT2 | PluginType enum | |
| VD1–VD2 | VCDiffDecoder | Partial — `realtime/unit/helpers/mock_vcdiff.md` references VD2a |

### RestPresence

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSP1 | Associated with single channel | Yes — `rest/unit/presence/rest_presence.md`, `rest/integration/presence.md` |
| RSP2 | No presence registration via REST | Information only   |
| RSP3 | Get function (RSP3a–RSP3a3) | Yes — `rest/unit/presence/rest_presence.md`, `rest/integration/presence.md` |
| RSP4 | History function (RSP4a–RSP4b3) | Yes — `rest/unit/presence/rest_presence.md`, `rest/integration/presence.md` |
| RSP5 | Presence message decoding | Yes — `rest/unit/presence/rest_presence.md`, `rest/integration/presence.md` |

### Encryption

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSE1 | Crypto::getDefaultParams (RSE1a–RSE1e) | |
| RSE2 | Crypto::generateRandomKey (RSE2a–RSE2b) | |

### RestAnnotations

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSAN1–RSAN3 | Annotations publish/delete/get | Yes — `rest/unit/channel/annotations.md`, `rest/integration/mutable_messages.md` |

### Forwards Compatibility (REST)

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSF1 | Robustness principle | Yes — `realtime/unit/connection/forwards_compatibility_test.md` |

---

## Realtime Client Library

### RealtimeClient

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTC1 | ClientOptions (RTC1a–RTC1f1) | Yes — `realtime/unit/client/realtime_client.md` |
| RTC2 | Connection object attribute | Yes — `realtime/unit/client/realtime_client.md` |
| RTC3 | Channels object attribute | Yes — `realtime/unit/client/realtime_client.md` |
| RTC4 | Auth object attribute (RTC4a) | Yes — `realtime/unit/client/realtime_client.md` |
| RTC5 | Stats function (RTC5a–RTC5b) | Yes — `realtime/unit/client/realtime_stats.md` (proxies to RSC6 tests) |
| RTC6 | Time function (RTC6a) | Yes — `realtime/unit/client/realtime_time.md` (proxies to RSC16 tests) |
| RTC7 | Uses configured timeouts | Yes — `realtime/unit/client/realtime_timeouts.md` |
| RTC8 | Authorize function for realtime (RTC8a–RTC8c) | Yes — `realtime/unit/auth/realtime_authorize.md`, `realtime/integration/auth.md`; `realtime/integration/proxy/auth_reauth.md` covers RTC8a |
| RTC9 | Request function | Yes — `realtime/unit/client/realtime_request.md` (proxies to RSC19 tests) |
| RTC10–RTC11 | Deleted | N/A |
| RTC12 | Same constructors as RestClient | Yes — `realtime/unit/client/realtime_client.md` |
| RTC13 | Push object attribute | Yes — `realtime/unit/client/realtime_client.md` |
| RTC14 | CreateWrapperSDKProxy (RTC14a–RTC14c) | |
| RTC15 | Connect function (RTC15a) | Yes — `realtime/unit/client/realtime_client.md` |
| RTC16 | Close function (RTC16a) | Yes — `realtime/unit/client/realtime_client.md` |
| RTC17 | ClientId attribute (RTC17a) | Yes — `realtime/unit/client/realtime_client.md` |

### Connection

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTN1 | Uses websocket connection | Information only |
| RTN2 | Default host and query string params (RTN2a–RTN2g) | Partial — `realtime/unit/auth/connection_auth_test.md` covers RTN2e |
| RTN3 | AutoConnect option | Yes — `realtime/unit/connection/auto_connect_test.md` |
| RTN4 | Connection event emission (RTN4a–RTN4i) | Partial — `realtime/integration/connection_lifecycle_test.md` covers RTN4b, RTN4c; `realtime/unit/connection/update_events_test.md` covers RTN4h |
| RTN5 | Concurrency test (50+ clients) | |
| RTN6 | Successful connection definition | Information only|
| RTN7 | ACK and NACK handling (RTN7a–RTN7e) | Yes — `realtime/unit/channels/channel_publish.md` covers RTN7a, RTN7b (via RTL6j tests), RTN7d, RTN7e; `realtime/integration/channels/channel_publish_test.md` covers RTN7a |
| RTN8 | Connection#id attribute (RTN8a–RTN8d) | Yes — `realtime/unit/connection/connection_id_key_test.md` |
| RTN9 | Connection#key attribute (RTN9a–RTN9d) | Yes — `realtime/unit/connection/connection_id_key_test.md` |
| RTN11 | Connect function (RTN11a–RTN11f) | Partial — `realtime/integration/connection_lifecycle_test.md` covers RTN11; `realtime/unit/connection/error_reason_test.md` covers RTN11d |
| RTN12 | Close function (RTN12a–RTN12f) | Partial — `realtime/integration/connection_lifecycle_test.md` covers RTN12, RTN12a |
| RTN13 | Ping function (RTN13a–RTN13e) | Yes — `realtime/unit/connection/connection_ping_test.md` |
| RTN14 | Connection opening failures (RTN14a–RTN14h) | Yes — `realtime/unit/connection/connection_open_failures_test.md`; `realtime/integration/connection/connection_failures_test.md` covers RTN14a, RTN14g; `realtime/integration/auth/token_renewal_test.md` covers RTN14b; `realtime/integration/proxy/connection_open_failures.md` covers RTN14a–RTN14d, RTN14g; `realtime/unit/connection/connection_failures_test.md` and `realtime/integration/proxy/connection_resume.md` cover RTN14h |
| RTN15 | Connection failures when CONNECTED (RTN15a–RTN15j) | Yes — `realtime/unit/connection/connection_failures_test.md`; `realtime/integration/proxy/connection_resume.md` covers RTN15a, RTN15b, RTN15c6, RTN15c7, RTN15h1, RTN15h3, RTN15j |
| RTN16 | Connection recovery (RTN16a–RTN16m1) | Yes — `realtime/unit/connection/connection_recovery_test.md` covers RTN16d, RTN16f, RTN16f1, RTN16g, RTN16g1, RTN16g3, RTN16i, RTN16j, RTN16k, RTN16l; `realtime/integration/proxy/connection_resume.md` covers RTN16d, RTN16l; `realtime/unit/connection/error_reason_test.md` covers RTN16e |
| RTN17 | Domain selection and fallback (RTN17a–RTN17j) | Yes — `realtime/unit/connection/fallback_hosts_test.md` |
| RTN19 | Transport state side effects (RTN19a–RTN19b) | Yes — `realtime/unit/channels/channel_publish.md` covers RTN19a, RTN19a2, RTN19b; `realtime/integration/proxy/connection_resume.md` covers RTN19a, RTN19a2 |
| RTN20 | OS network change handling (RTN20a–RTN20c) | Yes — `realtime/unit/connection/network_change_test.md` |
| RTN21 | ConnectionDetails override defaults | Partial — `realtime/unit/connection/update_events_test.md` covers RTN21; `realtime/integration/connection_lifecycle_test.md` covers RTN21 |
| RTN22 | Re-authentication request handling (RTN22a) | Yes — `realtime/unit/connection/server_initiated_reauth_test.md`; `realtime/integration/proxy/auth_reauth.md` covers RTN22 |
| RTN23 | Heartbeats (RTN23a–RTN23c, incl. PING/PONG) | Yes — `realtime/unit/connection/heartbeat_test.md` |
| RTN24 | UPDATE event on CONNECTED while connected | Yes — `realtime/unit/connection/update_events_test.md` |
| RTN25 | Connection#errorReason attribute | Yes — `realtime/unit/connection/error_reason_test.md` |
| RTN26 | Connection#whenState function (RTN26a–RTN26b) | Yes — `realtime/unit/connection/when_state_test.md` |
| RTN27 | Connection state machine (RTN27a–RTN27h) | Partial — `realtime/unit/auth/connection_auth_test.md` covers RTN27b |

### Channels (Realtime)

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTS1 | Channels collection accessible via RealtimeClient | Yes — `realtime/unit/channels/channels_collection.md` |
| RTS2 | Methods to check existence and iterate | Yes — `realtime/unit/channels/channels_collection.md` |
| RTS3 | Get function (RTS3a–RTS3c1) | Yes — `realtime/unit/channels/channels_collection.md` (RTS3a), `realtime/unit/channels/channel_options.md` (RTS3b, RTS3c, RTS3c1) |
| RTS4 | Release function (RTS4c–RTS4e) | Yes — `realtime/unit/channels/channels_collection.md` |
| RTS5 | GetDerived function (RTS5a–RTS5a2) | Yes — `realtime/unit/channels/channel_options.md` |

### RealtimeChannel

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTL1 | Message and presence processing | Information only |
| RTL2 | Channel event emission (RTL2a–RTL2i) | Yes — `realtime/unit/channels/channel_state_events.md` |
| RTL3 | Connection state side effects (RTL3a–RTL3e) | Yes — `realtime/unit/channels/channel_connection_state.md`; `realtime/integration/proxy/channel_faults.md` covers RTL3d |
| RTL4 | Attach function (RTL4a–RTL4m) | Yes — `realtime/unit/channels/channel_attach.md`; `realtime/integration/channels/channel_attach_test.md` covers RTL4, RTL4c; `realtime/integration/proxy/channel_faults.md` covers RTL4f |
| RTL5 | Detach function (RTL5a–RTL5l) | Yes — `realtime/unit/channels/channel_detach.md`; `realtime/integration/channels/channel_attach_test.md` covers RTL5, RTL5d; `realtime/integration/proxy/channel_faults.md` covers RTL5f |
| RTL6 | Publish function (RTL6a–RTL6k) | Yes — `realtime/unit/channels/channel_publish.md`; `realtime/integration/channels/channel_publish_test.md` covers RTL6, RTL6f |
| RTL7 | Subscribe function (RTL7a–RTL7h) | Yes — `realtime/unit/channels/channel_subscribe.md`; `realtime/integration/channels/channel_subscribe_test.md` covers RTL7, RTL7a, RTL7b, RTL7d |
| RTL8 | Unsubscribe function (RTL8a–RTL8c) | Yes — `realtime/unit/channels/channel_subscribe.md` |
| RTL9 | Presence attribute (RTL9a) | Yes — `realtime/unit/presence/realtime_presence_channel_state.md` |
| RTL10 | History function (RTL10a–RTL10d) | Yes — `realtime/unit/channels/channel_history.md` covers RTL10a, RTL10b, RTL10c (proxies to RSL2 tests); `realtime/integration/channel_history_test.md` covers RTL10d |
| RTL11 | Channel state effect on presence (RTL11a) | Yes — `realtime/unit/presence/realtime_presence_channel_state.md` |
| RTL12 | Additional ATTACHED message handling | Yes — `realtime/unit/channels/channel_additional_attached.md`; `realtime/integration/proxy/channel_faults.md` covers RTL12 |
| RTL13 | Server-initiated DETACHED handling (RTL13a–RTL13c) | Yes — `realtime/unit/channels/channel_server_initiated_detach.md` |
| RTL14 | ERROR message handling | Yes — `realtime/unit/channels/channel_error.md`; `realtime/integration/channels/channel_attach_test.md` covers RTL14; `realtime/integration/proxy/channel_faults.md` covers RTL14 |
| RTL15 | Channel#properties attribute (RTL15b–RTL15c) | Yes — `realtime/unit/channels/channel_properties.md` |
| RTL16 | SetOptions function (RTL16a) | Yes — `realtime/unit/channels/channel_options.md` |
| RTL17 | No messages outside ATTACHED state | Yes — `realtime/unit/channels/channel_subscribe.md` |
| RTL18 | Vcdiff decoding failure recovery (RTL18a–RTL18c) | Yes — `realtime/unit/channels/channel_delta_decoding.md`, `realtime/integration/delta_decoding_test.md` |
| RTL19 | Base payload storage for vcdiff (RTL19a–RTL19c) | Yes — `realtime/unit/channels/channel_delta_decoding.md`, `realtime/integration/delta_decoding_test.md` |
| RTL20 | Last message ID storage | Yes — `realtime/unit/channels/channel_delta_decoding.md`, `realtime/integration/delta_decoding_test.md` |
| RTL21 | Message ordering in arrays | Yes — `realtime/unit/channels/channel_delta_decoding.md` |
| RTL22 | Message filtering (RTL22a–RTL22d) | Yes — `realtime/unit/channels/channel_subscribe.md` |
| RTL23 | Name attribute | Yes — `realtime/unit/channels/channel_attributes.md` |
| RTL24 | ErrorReason attribute | Yes — `realtime/unit/channels/channel_attributes.md` |
| RTL25 | WhenState function (RTL25a–RTL25b) | Yes — `realtime/unit/channels/channel_when_state_test.md` |
| RTL26 | Annotations attribute | Yes — `realtime/unit/channels/channel_annotations.md` |
| RTL27 | Objects attribute (RTL27a–RTL27b) | |
| RTL28 | GetMessage function | Yes — `realtime/unit/channels/channel_get_message.md` (proxies to RSL11 tests), `realtime/integration/mutable_messages_test.md` |
| RTL31 | GetMessageVersions function | Yes — `realtime/unit/channels/channel_message_versions.md` (proxies to RSL14 tests), `realtime/integration/mutable_messages_test.md` |
| RTL32 | UpdateMessage/DeleteMessage/AppendMessage/PatchMessage (RTL32a–RTL32g) | Yes — `realtime/unit/channels/channel_update_delete_message.md`, `realtime/unit/channels/channel_patch_message.md`, `realtime/integration/mutable_messages_test.md` |
| RTL34 | NewMessageStream function (RTL34a–RTL34e) | Yes — `realtime/unit/channels/message_stream.md`, `realtime/integration/message_stream_test.md` |
| RTL35 | AdoptMessageStream function (RTL35a–RTL35e) | Yes — `realtime/unit/channels/message_stream.md`, `realtime/integration/message_stream_test.md` |

### RealtimePresence

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTP1 | HAS_PRESENCE flag and SYNC | Yes — `realtime/unit/presence/realtime_presence_channel_state.md` |
| RTP2 | PresenceMap maintenance (RTP2a–RTP2h2) | Yes — `realtime/unit/presence/presence_map.md`; `realtime/integration/presence/presence_sync_test.md` covers RTP2 |
| RTP4 | Large member count test | Yes — `realtime/unit/presence/realtime_presence_enter.md`, `realtime/integration/presence_lifecycle_test.md` |
| RTP5 | Channel state side effects (RTP5a–RTP5f) | Yes — `realtime/unit/presence/realtime_presence_channel_state.md` |
| RTP6 | Subscribe function (RTP6a–RTP6e) | Yes — `realtime/unit/presence/realtime_presence_subscribe.md`, `realtime/integration/presence_lifecycle_test.md` |
| RTP7 | Unsubscribe function (RTP7a–RTP7c) | Yes — `realtime/unit/presence/realtime_presence_subscribe.md` |
| RTP8 | Enter function (RTP8a–RTP8j) | Yes — `realtime/unit/presence/realtime_presence_enter.md`, `realtime/integration/presence_lifecycle_test.md` |
| RTP9 | Update function (RTP9a–RTP9e) | Yes — `realtime/unit/presence/realtime_presence_enter.md`, `realtime/integration/presence_lifecycle_test.md` |
| RTP10 | Leave function (RTP10a–RTP10e) | Yes — `realtime/unit/presence/realtime_presence_enter.md`, `realtime/integration/presence_lifecycle_test.md` |
| RTP11 | Get function (RTP11a–RTP11g) | Yes — `realtime/unit/presence/realtime_presence_get.md`, `realtime/integration/presence_lifecycle_test.md`; `realtime/integration/presence/presence_sync_test.md` covers RTP11a |
| RTP12 | History function (RTP12a–RTP12d) | Yes — `realtime/unit/presence/realtime_presence_history.md` |
| RTP13 | SyncComplete attribute | Yes — `realtime/unit/presence/realtime_presence_channel_state.md` |
| RTP14 | EnterClient function (RTP14a–RTP14d) | Yes — `realtime/unit/presence/realtime_presence_enter.md` |
| RTP15 | EnterClient/UpdateClient/LeaveClient (RTP15a–RTP15f) | Yes — `realtime/unit/presence/realtime_presence_enter.md` |
| RTP16 | Connection state conditions (RTP16a–RTP16c) | Yes — `realtime/unit/presence/realtime_presence_enter.md` |
| RTP17 | Internal PresenceMap (RTP17a–RTP17j) | Partial — `realtime/unit/presence/local_presence_map.md` covers RTP17, RTP17b, RTP17h; `realtime/unit/presence/realtime_presence_reentry.md` covers RTP17a, RTP17e, RTP17g, RTP17g1, RTP17i; `realtime/integration/proxy/presence_reentry.md` covers RTP17i, RTP17g |
| RTP18 | Server-initiated sync (RTP18a–RTP18c) | Yes — `realtime/unit/presence/presence_sync.md` |
| RTP19 | PresenceMap cleanup on sync (RTP19a) | Yes — `realtime/unit/presence/presence_sync.md`, `realtime/unit/presence/realtime_presence_channel_state.md` |

### RealtimeAnnotations

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTAN1–RTAN5 | Annotations publish/delete/get/subscribe/unsubscribe | Yes — `realtime/unit/channels/channel_annotations.md`, `realtime/integration/mutable_messages_test.md` |

### MessageStream

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTMS1–RTMS2 | Overview and Ably's handling of `version.sequence` | Information only; `realtime/integration/message_stream_test.md` checks Ably's handling (RTMS2b–RTMS2d) |
| RTMS3 | Attributes (`serial`, `message`) | Yes — `realtime/unit/channels/message_stream.md`, `realtime/integration/message_stream_test.md` |
| RTMS4–RTMS5 | Internal state and writes | Yes — `realtime/unit/channels/message_stream.md` (through the behaviour they define) |
| RTMS6–RTMS10 | append/update/patch/delete (RTMS6a–RTMS10c) | Yes — `realtime/unit/channels/message_stream.md`, `realtime/integration/message_stream_test.md` |
| RTMS11–RTMS15 | Sending, outcomes, repair, stopping, confirmation | Yes — `realtime/unit/channels/message_stream.md`, `realtime/integration/message_stream_test.md` (RTMS11, RTMS12f, RTMS13) |
| RTMS16–RTMS18 | flush/close/abort | Yes — `realtime/unit/channels/message_stream.md` |

### EventEmitter

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTE1–RTE6 | EventEmitter interface (on/once/off/emit) | |

### Incremental Backoff and Jitter

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTB1 | Retry timeout calculation (RTB1a–RTB1b) | Yes — `realtime/unit/connection/backoff_jitter_test.md` |

### Forwards Compatibility (Realtime)

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTF1 | Robustness principle | Yes — `realtime/unit/connection/forwards_compatibility_test.md` |

### Wrapper SDK Proxy Client

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| WP1–WP7 | Wrapper SDK proxy client | |

---

## Push Notifications

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RSH1 | Push#admin object (RSH1a–RSH1c5) | Yes — `rest/unit/push/push_admin_publish.md` (RSH1, RSH1a), `rest/unit/push/push_device_registrations.md` (RSH1b1–RSH1b5), `rest/unit/push/push_channel_subscriptions.md` (RSH1c1–RSH1c5), `rest/integration/push_admin.md` (RSH1a–RSH1c5) |
| RSH2 | Platform-specific push operations (RSH2a–RSH2e) | |
| RSH3 | Activation state machine (RSH3a–RSH3g3) | |
| RSH4–RSH5 | Event queueing and sequential handling | |
| RSH6 | Push device authentication (RSH6a–RSH6b) | |
| RSH7 | Push channels (RSH7a–RSH7e) | Yes — `rest/unit/push/push_channels.md`, `rest/integration/push_channels.md` |
| RSH8 | LocalDevice (RSH8a–RSH8k2) | |

---

## Types

### Data Types

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| TM1–TM9 | Message (TM1–TM9g4) | Partial — `rest/unit/types/message_types.md` covers TM1–TM5; `rest/unit/types/mutable_message_types.md` covers TM2j, TM2r, TM2s, TM2u, TM5, TM8; `rest/unit/types/message_patch_types.md` covers TM2v, TM5 (`MESSAGE_PATCH`); `rest/unit/types/message_apply_patch.md` covers TM9, with `realtime/integration/mutable_messages_test.md` checking it against the message Ably stores; `realtime/unit/channels/message_field_population.md` covers TM2a, TM2c, TM2f (realtime field population); `realtime/unit/channels/message_stream.md` and `realtime/integration/message_stream_test.md` cover TM2s6 |
| DE1–DE2 | DeltaExtras | |
| MPA1–MPA2 | MessagePatches | Yes — `rest/unit/types/message_patch_types.md` |
| MPD1–MPD4 | MessagePatchDataOperation | Yes — `rest/unit/types/message_patch_types.md` (MPD2, MPD4); `rest/unit/channel/patch_message.md` (MPD3, including MPD3f), `realtime/unit/channels/channel_patch_message.md` (MPD3); `rest/integration/mutable_messages.md` (MPD3), `realtime/integration/mutable_messages_test.md` (MPD4); `realtime/integration/proxy/message_patch_decoding.md` (MPD4, an unknown op) |
| MPH1–MPH2 | MessagePatchHeaderOperation | Yes — `rest/unit/types/message_patch_types.md` |
| MPU1–MPU2 | MessagePatchUserClaimOperation | Yes — `rest/unit/types/message_patch_types.md` |
| MPP1–MPP2 | MessagePatchPrivilegedOperation | Yes — `rest/unit/types/message_patch_types.md` |
| TP1–TP5 | PresenceMessage | Yes — `rest/unit/types/presence_message_types.md` |
| OM1–OM5 | ObjectMessage | |
| OOP1–OOP5 | ObjectOperation | |
| OST1–OST3 | ObjectState | |
| OMO1–OMO3 | ObjectsMapOp | |
| OCO1–OCO3 | ObjectsCounterOp | |
| OMP1–OMP4 | ObjectsMap | |
| OCN1–OCN3 | ObjectsCounter | |
| OME1–OME3 | ObjectsMapEntry | |
| OD1–OD5 | ObjectData | |
| TAN1–TAN3 | Annotation | Yes — `rest/unit/types/mutable_message_types.md` |
| TR1–TR4 | ProtocolMessage | |
| TG1–TG7 | PaginatedResult | Yes — `rest/unit/types/paginated_result.md`, `rest/integration/pagination.md` |
| HP1–HP8 | HttpPaginatedResponse | Yes — `rest/unit/request.md` |
| TE1–TE6 | TokenRequest | Yes — `rest/unit/types/token_types.md` |
| TD1–TD7 | TokenDetails | Yes — `rest/unit/types/token_types.md` |
| TN1–TN3 | Token string | |
| AD1–AD2 | AuthDetails | |
| TS1–TS14 | Stats | |
| TI1–TI6 | ErrorInfo | Partial — `rest/unit/types/error_types.md` covers TI1, TI2, TI4; `realtime/unit/auth/token_expiry_non_renewable_test.md` covers TI5 |
| TA1–TA5 | ConnectionStateChange | |
| TH1–TH6 | ChannelStateChange | Yes — `realtime/unit/channels/channel_state_events.md` |
| TC1–TC2 | Capability | |
| CD1–CD2 | ConnectionDetails | |
| CP1–CP2 | ChannelProperties | |
| CHD1–CHD2, CHS1–CHS2, CHO1–CHO2, CHM1–CHM2 | Channel status types | Yes — `rest/unit/channel/rest_channel_attributes.md` |
| BAR1–BAR2 | BatchResult | Partial — `rest/unit/batch_presence.md` covers BAR2 |
| BSP1–BSP2 | BatchPublishSpec | |
| BPR1–BPR2, BPF1–BPF2 | BatchPublish result types | |
| BGR1–BGR2, BGF1–BGF2 | BatchPresence result types | Yes — `rest/unit/batch_presence.md`, `rest/integration/batch_presence.md` |
| PBR1–PBR2 | PublishResult | Yes — `realtime/unit/channels/channel_publish.md` |
| UDR1–UDR2 | UpdateDeleteResult | Yes — `rest/unit/types/mutable_message_types.md` |
| TRT1–TRT2, TRS1–TRS2, TRF1–TRF2 | TokenRevocation types | Yes — `rest/unit/auth/revoke_tokens.md` |
| MFI1–MFI2 | MessageFilter | Yes — `realtime/unit/channels/channel_subscribe.md` |
| REX1–REX2 | ReferenceExtras | |

### Option Types

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| TO1–TO3 | ClientOptions | Yes — `rest/unit/types/options_types.md` |
| TK1, TK2, TK2a–TK2e | TokenParams | Yes — `rest/unit/types/token_types.md` |
| AO1–AO2 | AuthOptions | Yes — `rest/unit/types/options_types.md` |
| TB1–TB4 | ChannelOptions | Yes — `realtime/unit/channels/channel_options.md` |
| DO1–DO2 | DeriveOptions | Yes — `realtime/unit/channels/channel_options.md` |
| TZ1–TZ2 | CipherParams | |
| CO1–CO2 | CipherParamOptions | |
| WPO1–WPO2 | WrapperSDKProxyOptions | |

### Push Notification Types

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| PCS1–PCS5 | PushChannelSubscription | |
| PCD1–PCD7 | DeviceDetails | |
| PCP1–PCP4 | DevicePushDetails | |

### Client Library Introspection

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| CR1–CR3 | ClientInformation | |

### Client Library Defaults

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| DF1 | Default values (DF1a–DF1b) | |

---

### Proxy Integration Tests

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RTN14a | Fatal error during connection open → FAILED | Yes — `realtime/integration/proxy/connection_open_failures.md` |
| RTN14b | Token error during connection → renew and retry | Yes — `realtime/integration/proxy/connection_open_failures.md` |
| RTN14c | Connection timeout (no CONNECTED received) | Yes — `realtime/integration/proxy/connection_open_failures.md` |
| RTN14d | Retry after connection refused | Yes — `realtime/integration/proxy/connection_open_failures.md` |
| RTN14g | Connection-level ERROR during open → FAILED | Yes — `realtime/integration/proxy/connection_open_failures.md` |
| RTN15a | Unexpected disconnect triggers resume | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN15b/c6 | Resume preserves connectionId | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN15c7 | Failed resume gets new connectionId | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN14h | Reconnection still resumes after connectionStateTtl expiry | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN15h1 | DISCONNECTED with token error, non-renewable → FAILED | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN15h3 | DISCONNECTED with non-token error → reconnect | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN15j | Fatal ERROR on established connection | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN16d/l | Connection recovery via proxy | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN19a/a2 | Unacked messages resent after resume | Yes — `realtime/integration/proxy/connection_resume.md` |
| RTN23a | Heartbeat starvation causes disconnect | Yes — `realtime/integration/proxy/heartbeat.md` |
| RTN23a | heartbeats=true in connection URL | Yes — `realtime/integration/proxy/heartbeat.md` |
| RTL4f | Attach timeout (server doesn't respond) | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL14 | Server responds with ERROR to ATTACH → FAILED | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL5f | Detach timeout (server doesn't respond) | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL12 | ATTACHED with resumed=false triggers reattach | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL13a | Server sends unsolicited DETACHED → reattach | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL14 | Server sends channel ERROR → FAILED | Yes — `realtime/integration/proxy/channel_faults.md` |
| RTL3d | Channels reattach after connection recovery | Yes — `realtime/integration/proxy/channel_faults.md` |
| RSC15l | Connection drop triggers fallback retry | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSC15l2 | Request timeout triggers fallback retry | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSC15l4 | CloudFront Server header triggers fallback | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSC15l | Unreachable endpoint surfaces correct error | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSC15l | HTTP 5xx with/without error body parsed correctly | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSC15l | HTTP 4xx not retried, error parsed | Yes — `rest/integration/proxy/rest_fallback.md` |
| RSL1k4 | Idempotent publish retry deduplication | Pending — `rest/integration/proxy/rest_fallback.md` (needs proxy enhancement) |
| RSC10 | Token renewal on HTTP 401 | Yes — `realtime/integration/proxy/rest_faults.md` |
| RSC15m/REC2c2 | HTTP 503 error (no fallback, hosts disabled) | Yes — `realtime/integration/proxy/rest_faults.md` |
| RTL6 | End-to-end publish and history | Yes — `realtime/integration/proxy/rest_faults.md` |
| RTN22/RTC8a | Server-initiated re-authentication | Yes — `realtime/integration/proxy/auth_reauth.md` |
| RTP17i/RTP17g | Automatic presence re-entry on non-resumed reattach | Yes — `realtime/integration/proxy/presence_reentry.md` |
| MPD4 | Received patch operation with an unknown op is kept (open to extension) | Yes — `realtime/integration/proxy/message_patch_decoding.md` |

## Summary

| Area | Spec groups | With UTS spec | Coverage |
|------|-------------|---------------|----------|
| **Endpoint config** (REC) | 3 | 3 | Full |
| **REST client** (RSC) | 18 | 16 | Partial |
| **REST auth** (RSA) | 15 | 15 | Full |
| **REST channels** (RSN) | 4 | 4 | Full |
| **REST channel** (RSL) | 13 | 13 | Full |
| **REST presence** (RSP) | 5 | 4 | Mostly |
| **REST encryption** (RSE) | 2 | 0 | None |
| **REST annotations** (RSAN) | 3 | 3 | Full |
| **Realtime client** (RTC) | 14 | 14 | Full |
| **Connection** (RTN) | 23 | 19 | Partial |
| **Realtime channels** (RTS) | 5 | 5 | Full |
| **Realtime channel** (RTL) | 30 | 28 | Partial |
| **Realtime presence** (RTP) | 15 | 15 | Full |
| **Realtime annotations** (RTAN) | 5 | 5 | Full |
| **Message stream** (RTMS) | 18 | 18 | Full |
| **EventEmitter** (RTE) | 6 | 0 | None |
| **Backoff/jitter** (RTB) | 1 | 1 | Full |
| **Wrapper SDK** (WP) | 7 | 0 | None |
| **Push notifications** (RSH) | 8 | 1 | Partial |
| **Plugins** (PC/PT/VD) | 3 | 2 | Partial |
| **Data types** | 35 | 17 | Partial |
| **Option types** | 8 | 5 | Partial |
| **Push types** | 3 | 0 | None |
| **Introspection** (CR) | 1 | 0 | None |
| **Defaults** (DF) | 1 | 0 | None |
| **Compatibility** (RSF/RTF) | 2 | 2 | Full |
