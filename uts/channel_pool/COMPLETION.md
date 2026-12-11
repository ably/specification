# Realtime Channel Pool UTS: Completion Status

Coverage of the spec points in [`specifications/channel-pool-features.md`](../../specifications/channel-pool-features.md)
by the test specs in this directory. `docs/completion-status.md` covers `features.md` only, so the pool's
coverage is tracked here, as the objects family tracks its own in `objects/PLAN.md`.

**Legend:** **Yes**: a UTS test covers the point. **Indirect**: the point is exercised by tests written for
other points, with no test of its own. **No test**: deliberately untested, with the reason. **N/A**:
non-normative.

| Spec item | Description | UTS test spec |
|-----------|-------------|---------------|
| RCP1, RCP2 | Scope and terminology | N/A |
| RCP3a | Factory takes client options | Yes — `unit/pool_lifecycle.md` (`RCP5c1/clients-as-standalone-0`) |
| RCP3b | Factory takes pool options | Indirect — every `setup_pool` call |
| RCP3c | Options validated at construction | Yes — `unit/pool_lifecycle.md` (`RCP13a1/invalid-options-0`) |
| RCP3d | No client or connection before `open` | Yes — `unit/pool_lifecycle.md` |
| RCP3e | Client options not modified | Yes — `unit/pool_lifecycle.md` (`RCP5c1/clients-as-standalone-0`) |
| RCP4 | Pool exposes no clients or aggregate state | No test — an absence of API, checked by review |
| RCP4a | `get`, `open`, `close` bound | Yes — `unit/pool_lifecycle.md` (JavaScript-like languages only) |
| RCP4b | `open` and `close` act before returning where async functions start lazily | Yes, in those languages — the `RCP5c2`, `RCP6b` and `RCP8d` tests start `open` and `close` without awaiting them |
| RCP5a | Second `open` returns the first outcome | Yes — `unit/pool_lifecycle.md` |
| RCP5b | `open` on a closing or closed pool fails 80017 | Yes — `unit/pool_lifecycle.md` |
| RCP5c | `open` creates and connects `size` clients | Yes — `unit/pool_lifecycle.md` |
| RCP5c1 | Clients created as standalone clients | Yes — `unit/pool_lifecycle.md` |
| RCP5c2 | Clients exist before `open` yields | Yes — `unit/publisher_channel.md` (`RCP8d/operation-while-opening-0`) |
| RCP5d | `open` waits for each opening outcome | Indirect — `unit/pool_lifecycle.md` (`RCP5c`, `RCP5g`, `RCP5f`) |
| RCP5e | `close` while opening fails `open` with 80017 | Yes — `unit/pool_lifecycle.md` |
| RCP5f | Failed opening outcome closes the pool and fails `open` | Yes — `unit/pool_lifecycle.md` (two tests), `integration/channel_pool_test.md` |
| RCP5g | `open` succeeds with disconnected clients | Yes — `unit/pool_lifecycle.md` |
| RCP5h | Reconnect scheduled for clients failed on entering `OPEN` | Yes — `unit/pool_lifecycle.md` |
| RCP6a | Second `close` returns the first outcome | Yes — `unit/pool_lifecycle.md` |
| RCP6b | `CLOSING` before `close` yields | Yes — `unit/pool_lifecycle.md` |
| RCP6c | `close` cancels reconnects | Yes — `unit/pool_lifecycle.md`, through `pending_reconnects`, since a stale reconnect has no effect (RCP10b) |
| RCP6d | `close` waits for operations in flight | Yes — `unit/pool_lifecycle.md` |
| RCP6e | `close` closes every client | Yes — `unit/pool_lifecycle.md` |
| RCP6f | `close` succeeds once `CLOSED` | Yes — `unit/pool_lifecycle.md` |
| RCP6g | `close` in any state | Yes — `unit/pool_lifecycle.md` (`RCP5b`, `RCP5e`) |
| RCP7a | `get` takes no channel options | No test — an absence of API, checked by review |
| RCP7b | Distinct handle per `get` | Yes — `unit/publisher_channel.md` |
| RCP7c | `get` never fails, no I/O | Yes — `unit/publisher_channel.md` |
| RCP8a | `name` attribute | Yes — `unit/publisher_channel.md` |
| RCP8b1 | `publish` | Yes — `unit/publisher_channel.md`, `integration/channel_pool_test.md` |
| RCP8b2 | `updateMessage`, `deleteMessage`, `appendMessage`, `patchMessage` | Yes — `unit/publisher_channel.md`, `integration/channel_pool_test.md` |
| RCP8b3 | `getMessage` over REST | Yes — `unit/publisher_channel.md`, `unit/client_resolution.md`, `integration/channel_pool_test.md` |
| RCP8b4 | `annotations#publish`, `annotations#delete` | Yes — `unit/publisher_channel.md` |
| RCP8c1 | Released handle fails 40000 | Yes — `unit/publisher_channel.md` (two tests) |
| RCP8c2 | Before `open` fails 40000 | Yes — `unit/publisher_channel.md` |
| RCP8c3 | Closing or closed pool fails 80017 | Yes — `unit/pool_lifecycle.md` (`RCP6b`, `RCP5f`) |
| RCP8d | Operation while `OPENING` proceeds | Yes — `unit/publisher_channel.md` |
| RCP8e | Synchronous errors surfaced as failures | No test — how a channel method can throw synchronously is language-specific |
| RCP8f | Never attaches | Yes — `unit/publisher_channel.md`, `integration/channel_pool_test.md` |
| RCP8g | `release` | Indirect — `RCP11` tests |
| RCP8h | Scoped-release protocol | Yes — `unit/publisher_channel.md` (languages with such a protocol) |
| RCP9a | Affinity to a connected bound client | Yes — `unit/client_resolution.md`, `integration/channel_pool_test.md` |
| RCP9b | Bind to the connected client with the lowest bound count | Yes — `unit/client_resolution.md` (three tests) |
| RCP9c | Keep binding when no client is connected | Yes — `unit/client_resolution.md` |
| RCP9d | Unbound name with no client connected | Yes — `unit/client_resolution.md` |
| RCP9e | Tie-break | Indirect — `RCP9b/balance-by-bound-count-0` passes for any tie-break |
| RCP9f | Release the channel object on a move | Yes — `unit/client_resolution.md` |
| RCP9g | Operation meets the client's connection state | Yes — `unit/client_resolution.md` (two tests), `unit/publisher_channel.md` (`RCP8d`) |
| RCP9h | Retry and ordering note | N/A |
| RCP10a | Schedule reconnect on `FAILED` | Yes — `unit/client_resolution.md` |
| RCP10b | Reconnect only if still `FAILED` and `OPEN` | Yes — `unit/client_resolution.md` (two tests) |
| RCP10c | Reconnect in place | Yes — `unit/client_resolution.md` |
| RCP10d | No action on `DISCONNECTED` or `SUSPENDED` | No test — the client's own retries make the pool's absence of action unobservable without a spy on `connect()` |
| RCP11a | Record kept while held or in flight | Yes — `unit/publisher_channel.md` |
| RCP11b | Record discarded and channel released | Yes — `unit/publisher_channel.md` (two tests) |
| RCP11c | `release` per handle, idempotent | Yes — `unit/publisher_channel.md` (two tests) |
| RCP11d | Operation continues after release | Yes — `unit/publisher_channel.md` |
| RCP12a | Logs through the options' log handler | Yes — `unit/pool_logging.md` |
| RCP12b | Lines identify the client | No test — log text is SDK-specific (RCP12g) |
| RCP12c | No credentials in pool lines | Yes — `unit/pool_logging.md` |
| RCP12d–RCP12f | Availability logging | No test — log text and levels are SDK-specific (RCP12g) |
| RCP12g | Log text is SDK-specific | N/A |
| RCP13a | `size` default 4 | Yes — `unit/pool_lifecycle.md` |
| RCP13a1 | Invalid `size` raises 40003 | Yes — `unit/pool_lifecycle.md` |
| RCP13b | `failedRetryTimeout` default 30000 | No test — waiting out the default adds nothing over `RCP10a` with an explicit value |
| RCP13b1 | Invalid `failedRetryTimeout` raises 40003 | Yes — `unit/pool_lifecycle.md` |
