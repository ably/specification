# LiveObjects

`LiveObjects.tla` models the LiveObjects objects sync and apply-on-ACK path from `specifications/objects-features.md`, for one counter. A counter is the strictest object to check: `COUNTER_INC` is not idempotent, so an op applied twice or not at all shows up directly. The model records how many times the client has applied each op.

It covers:

- this client's increments, published with `publishAndApply` (RTO20), and other clients' increments, from this client's site or another;
- the channel stream: live OBJECT messages, OBJECT_SYNC sequences of one or two messages, restarts of a sequence, and ATTACHED (RTO4, RTO5, RTO8);
- ACKs, which can arrive before or after the echo on the stream;
- `siteTimeserials` (RTLO4a, RTLC7b, RTLC7c), `appliedOnAckSerials` (RTO7b, RTO9a3, RTO9a2a4, RTO5c9) and the sync buffer (RTO7a, RTO8a, RTO4d, RTO5c6);
- in-place ATTACHED from the server, with the stream either continuing or restarting;
- the user calling `detach()` and `attach()` (RTO27a, RTO20e1).

RTO4 is applied to every ATTACHED, including one received after the channel is DETACHED.

The server contract follows RTO7 and the server's object state, which is built "up until the attach point". A sync after an ATTACHED covers at least every op up to the attach point. A server-initiated resync covers at least every op already delivered on the stream. Later ops may or may not be in the snapshot. The server sends an in-place ATTACHED that keeps the stream going when it has lost its own state for the channel, and then builds the sync from that state.

Two proposed spec changes are constants, so each can be checked on its own:

- `ClearAckSerialsFirst`: clear `appliedOnAckSerials` (RTO5c9) before applying the buffered operations (RTO5c6), not after.
- `FailWaitIfAlreadyDetached`: RTO20e1 fails a `publishAndApply` waiting for SYNCED while the channel is DETACHED, not only when the channel enters DETACHED during the wait.

| Property | Kind | Meaning |
|---|---|---|
| `NoDoubleApply` | invariant | no op is applied to the counter twice |
| `Converges` | invariant | once everything is delivered and the channel is attached and synced, the counter holds every op exactly once |
| `ReadsNotCleared` | invariant | the sync state is not SYNCED while RTO27a's cleared data is readable |
| `PublishSettles` | liveness | every ACKed `increment()` eventually resolves or rejects |

## Results

Every config expects its properties to hold. `lost_echo.cfg`, `hang.cfg` and `detach_reads.cfg` reproduce the findings below, so they fail until the spec is fixed. `fixed_detach.cfg` fails too, on the `detach_reads` finding, which has no proposed fix yet.

| Config | Proposed changes | Result | Distinct states |
|---|---|---|---|
| `lost_echo.cfg` | none | **fails `Converges`** (13-state trace) | |
| `hang.cfg` | RTO5c9 first | **fails `PublishSettles`** | |
| `detach_reads.cfg` | both | fails `ReadsNotCleared` (6-state trace) | |
| `fixed_sync.cfg` | both | passes, including liveness | 381,522 |
| `fixed_detach.cfg` | both | **fails `ReadsNotCleared`**: the `detach_reads` finding | |

The `fixed_sync` config covers resyncs and in-place ATTACHED with one local op, one remote op from the same site, one optional resync and one reattach. The `fixed_detach` config covers one `detach()`/`attach()` cycle. Both at once, or two local ops, gives tens of millions of states: too many for the liveness check, so they are split. A one-off run of `fixed_sync` with two local ops, invariants only, passed over 17,376,538 distinct states in 2.5 minutes.

## Finding: an op applied on ACK can be lost if its echo arrives during a sync

`lost_echo.cfg` fails `Converges` in 13 states:

1. The client publishes an increment, receives the ACK while SYNCED, and applies it locally. Its serial goes into `appliedOnAckSerials` (RTO9a2a4). LOCAL does not update `siteTimeserials` (RTLC7c).
2. Before the echo is delivered, the server sends an in-place ATTACHED that keeps the stream going. The client moves to SYNCING (RTO4c).
3. The echo arrives and is buffered (RTO8a).
4. The sync's snapshot does not include the op. This is allowed, because the op comes after the attach point.
5. At sync completion the snapshot replaces the counter's data (RTO5c1), which removes the local apply. RTO5c6 then applies the buffered echo, but RTO9a3 finds its serial in `appliedOnAckSerials` and discards it. RTO5c9 clears the set only afterwards.

The counter has now permanently lost the increment, until some later sync happens to include it. A server-initiated resync (RTO5) reaches the same state.

The fix is to clear `appliedOnAckSerials` before applying the buffered operations. After a sync, the snapshot's `siteTimeserials` alone decide whether a buffered op is already included. `fixed_sync.cfg` passes with that change.

## Finding: `publishAndApply` can wait forever after `detach()`

`hang.cfg` fails `PublishSettles`:

1. The client publishes an increment while the channel is attached but still SYNCING.
2. The user calls `detach()`. RTO20e1 has nothing to fail, because the publish has not been ACKed yet.
3. The ACK arrives. The sync state is not SYNCED, so RTO20e waits for SYNCED.
4. The channel is already DETACHED, so it never enters DETACHED again and RTO20e1 never fires. The sync state stays SYNCING until the user attaches again, so the `increment()` promise never settles.

TLC also finds a second path. An OBJECT_SYNC that is already in flight arrives after `detach()` and moves the sync state back to SYNCING, because RTO5e and RTO8 do not check the channel state. An ATTACHED received while DETACHED does the same.

The fix is for RTO20e1 to fail a waiting `publishAndApply` while the channel is DETACHED, SUSPENDED or FAILED, whether it enters that state during the wait or is already in it. With that change, `fixed_detach.cfg` passed `PublishSettles` over 248,790 distinct states before it checked `ReadsNotCleared`.

## Observation: reads see an empty counter while the channel reattaches

`detach_reads.cfg` fails `ReadsNotCleared`. RTO27a clears the objects' data on DETACHED but leaves the sync state SYNCED. After `attach()`, the channel is ATTACHING, so the access API (RTO25b) is allowed and reads the cleared data until the ATTACHED arrives. A `PathObject` held from before the detach reads 0. `get()` is not affected, because it waits for the attach first (RTO23e). This is expected from the spec text and does not affect convergence. The trace shows the window.

## Found while reading, not modelled

- With `HAS_OBJECTS` set and an empty OBJECT_SYNC, which RTO4a allows, RTO5c2 removes every object except `root`, but `root` keeps its old entries. RTO4b2 clears `root` only for `HAS_OBJECTS` = 0.
- RTO8 and RTO5e do not restrict which channel states OBJECT and OBJECT_SYNC are processed in.

## Limits

- One counter. No maps, tombstones, GC (RTO10), object creation or partial object state.
- No connection loss: the publish path's resend behaviour is in `RealtimePublish.tla`.
- `HAS_OBJECTS` is always set.
