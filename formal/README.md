# Formal models

These are exploratory [TLA+](https://lamport.azurewebsites.net/tla/tla.html) models of parts of the features spec, checked with the TLC model checker. They are not wired into CI.

Each model is the spec as written. A model explores every interleaving of client calls, server messages and faults within its bounds, and checks properties that any SDK following the spec should have. So a property that fails here fails for every SDK that implements the spec faithfully.

- `RealtimePublish.tla` models realtime publishing: `channel.publish` and `presence.enter`/`update` across every connection state, channel states, NACKs, `queueMessages`, resume, `close()` and a server-initiated DETACHED.
- `LiveObjects.tla` models the LiveObjects objects sync and apply-on-ACK path for one counter.
- `ChannelState.tla` models the channel state machine: `attach()`, `detach()`, the ATTACH/DETACH exchange, timeouts, server DETACHED, transport loss and connection SUSPENDED.

## How the models are organised

Each action in a model cites the spec points it follows.

Where the spec leaves a choice open, or can be read more than one way, a constant selects the choice. Proposed spec changes are constants too, with `FALSE` meaning the spec as written. That way a config can check the spec as written, and another can check that a proposed change fixes what was found.

The server is modelled on how Ably's realtime service behaves today. Each model states what it assumes about the server.

Each `<Module>_<name>.cfg` is a TLC config for `<Module>.tla`. Its first line records what TLC is expected to find: `Expected: PASS` or `Expected: FAIL <Property>`. A config that is expected to fail is a reproducible record of a finding. Run it and TLC prints the trace.

A model could later be checked against one SDK by adding a constant for each place that SDK deviates from the spec. A finding that then appears only with the SDK's choices is specific to that SDK.

## Running

```sh
curl -sSfLO https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
echo "bee4a54f3ee3d4afc347c3240ec2d9e93b075104  tla2tools.jar" | shasum -a 1 -c   # from the v1.7.4 release notes
TLA2TOOLS_JAR=$PWD/tla2tools.jar ./check.sh
```

`check.sh` needs Java 11 or later. It runs every config, in about two minutes, and checks each outcome against the one documented on the config's first line. To run some configs only, name them: `./check.sh ChannelState_*.cfg`. For a failing config, the number of distinct states depends on when a worker reaches the violation, so it varies a little between runs.

## RealtimePublish

`RealtimePublish.tla` models `channel.publish` and `presence.enter`/`update` on one channel, from the call to the callback.

**Client side:**

- every connection state: CONNECTED, DISCONNECTED, SUSPENDED, CLOSING, CLOSED and FAILED;
- channel states ATTACHED, ATTACHING, SUSPENDED, DETACHED and FAILED;
- RTL6c and RTP16, with `queueMessages` on or off;
- msgSerial and resend (RTN7b, RTN19a), and the RTL3d2 presence transfer;
- ACK/NACK matching (RTN7a);
- `close()` (RTN12a, RTN12d).

**Server side:**

- a message whose msgSerial is not above the last one on the transport is dropped with no ACK or NACK;
- PRESENCE without an attachment gets NACK 90001 and then DETACHED;
- ACKs leave in arrival order;
- dedup is by `<<connectionId, msgSerial>>`.

**Environment:**

- transport loss, with both directions truncated;
- a successful or failed resume, from DISCONNECTED or SUSPENDED;
- the suspend timer, `close()`, a fatal ERROR, and a server-initiated DETACHED (RTL13a).

RTL3d2 says that presence moved off the connection-wide queue is queued "at the channel level (per RTP16b)", but not where in that queue. The constant `MovedPresence` selects `"back"`, behind presence already queued, or `"front"`.

| Property | Kind | Meaning |
|---|---|---|
| `CallbackAtMostOnce` | invariant | each callback fires at most once |
| `OkImpliesApplied` | invariant | a success callback means the operation took effect |
| `RejectedImpliesNotApplied` | invariant | a NACK, or an immediate rejection, means it did not take effect |
| `NoLateApply` | invariant | nothing takes effect after its callback has fired |
| `NoSilentDrop` | invariant | the server never drops a message for a non-monotonic msgSerial |
| `NoStrayAck` | invariant | every ACK or NACK matches a message awaiting one |
| `MessageOrder`, `PresenceOrder` | invariant | operations take effect in the order they were called |
| `NoDuplicateApply` | invariant | each operation takes effect at most once |
| `EveryOpCompletes` | liveness | every operation eventually gets its callback |

A failure after SUSPENDED, CLOSED or FAILED may leave the operation applied or not (RTN7e), so `RejectedImpliesNotApplied` does not cover it. `NoLateApply` still does.

### Results

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `RealtimePublish_baseline` | every fault except a server DETACHED | passes, including liveness | 147,443 |
| `RealtimePublish_messages` | `channel.publish` only, resume always succeeds | passes, including `NoDuplicateApply` and liveness | 39,687 |
| `RealtimePublish_noqueue` | `queueMessages: false` | passes, including liveness | 133,756 |
| `RealtimePublish_duplicate` | presence, resume always succeeds | **fails `NoDuplicateApply`** (8-state trace) | |
| `RealtimePublish_detach_nack` | as above, plus a server DETACHED | **fails `RejectedImpliesNotApplied`** (11-state trace) | |
| `RealtimePublish_presence_order` | two presence operations and a server DETACHED, moved presence at the back | **fails `PresenceOrder`** (11-state trace) | |
| `RealtimePublish_presence_order_front` | as above, moved presence at the front | passes, including liveness | 135,818 |
| `RealtimePublish_failedresume` | a failed resume | fails `NoDuplicateApply`: what the spec intends (RTN15c7) | |

The presence-order configs exclude `RejectedImpliesNotApplied`, and the baseline turns off the server DETACHED, because of the finding in `RealtimePublish_detach_nack`.

What held up: msgSerial assignment, the server's monotonic check, ACK and NACK matching, publish ordering, the RTN7e failure paths, `close()` and liveness. These all hold across every fault in the model.

### Finding: RTL3d2 can make the server apply an in-flight presence operation twice

`RealtimePublish_duplicate` fails `NoDuplicateApply` in 8 states:

1. The channel is attached and the client calls `presence.update(x)`, sent with msgSerial 0.
2. The server applies it and sends an ACK.
3. The transport drops before the ACK arrives. The message goes back on the connection-wide queue, with msgSerial 0 (RTN19a1).
4. The client reconnects and the resume succeeds. RTL3d2 moves the presence message to the channel-level queue, which drops its msgSerial.
5. The channel re-attaches and sends the message again, with msgSerial 1.
6. The server cannot recognise it as a resend, so it applies the operation again. Presence subscribers see the update twice.

This is a conflict between two spec points. RTN19a2 says a resent message must keep its msgSerial so that Ably can dedup it. RTL3d2 says queued presence must move to the channel-level queue, and in-flight messages reach that queue via RTN19a1.

The fix needs a server-side or spec decision. One option is for the server to accept presence on a resumed connection before the re-ATTACH. Another is to keep the operation's identity when it moves to the channel queue, so the server can dedup it.

User impact is likely to be small. For `enter`, RTP17i already re-enters members on re-attach, so the duplicate is mostly masked. For `update` with data, subscribers receive a duplicate `update` event.

### Finding: the RTL3d2 resend can also be NACKed after it was applied

This has the same root cause. If the server detaches the channel (RTL13a) before the resend arrives, the server NACKs the resend with 90001. The user is told the operation failed, but the first send took effect.

`RealtimePublish_detach_nack` fails `RejectedImpliesNotApplied` in 11 states:

1. `presence.update(A)` is applied, and its ACK is lost in a transport drop.
2. The client resumes, and RTL3d2 moves A to the channel-level queue.
3. On ATTACHED, A is sent again with msgSerial 1.
4. The server detaches the channel before msgSerial 1 arrives, so it NACKs the resend with 90001.

Any fix that keeps the operation's identity across the move would fix both symptoms.

### Finding: RTL3d2 can reorder presence operations

If RTL3d2 appends the moved presence to the channel-level queue, it goes behind presence the user issued later while the channel was ATTACHING.

`RealtimePublish_presence_order` fails `PresenceOrder` in 11 states:

1. `presence.update(A)` is sent while the channel is attached.
2. The server detaches the channel (RTL13a) before A arrives. The client processes DETACHED and re-attaches.
3. The transport drops with A unacknowledged. A is requeued on the connection-wide queue (RTN19a1).
4. The user calls `presence.update(B)`. The channel is ATTACHING, so B waits on the channel-level queue (RTP16b).
5. The resume succeeds. RTL3d2 moves A to the channel-level queue after B.
6. On ATTACHED, the client sends B, then A. The member's presence data ends as A.

Putting the moved messages at the front fixes it: `RealtimePublish_presence_order_front` passes, including liveness. RTL3d2 should say so. This needs a server-initiated DETACHED and a transport loss while presence is in flight, so it is rare.

### Also observed

If the server NACKs a message transiently (for example on a rate limit) and the NACK is lost in a transport drop, RTN19a resends it. It can then be accepted after messages published later, which breaks `MessageOrder`. The configs make server rejection deterministic, so this case does not hide others.

### Limits

- One channel, and one ProtocolMessage per operation: no batching of presence.
- No RTP17i re-entry, recovery (RTN16), transport fallback or `detach()`.
- The server is assumed to dedup a resent PRESENCE by message id, as it does for MESSAGE.
- Ably's server writes CLOSED as soon as it reads CLOSE, without first sending ACKs it still owes. The model's server answers every message before the CLOSE, so it does not cover a publish still in progress on the server when the connection closes.

## LiveObjects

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

### Results

| Config | Proposed changes | Result | Distinct states |
|---|---|---|---|
| `LiveObjects_lost_echo` | none | **fails `Converges`** (13-state trace) | |
| `LiveObjects_hang` | RTO5c9 first | **fails `PublishSettles`** | |
| `LiveObjects_detach_reads` | both | fails `ReadsNotCleared` (6-state trace) | |
| `LiveObjects_fixed_sync` | both | passes, including liveness | 381,522 |
| `LiveObjects_fixed_detach` | both | passes, including liveness | 248,790 |

The `fixed_sync` config covers resyncs and in-place ATTACHED with one local op, one remote op from the same site, one optional resync and one reattach. The `fixed_detach` config covers one `detach()`/`attach()` cycle. Both at once, or two local ops, gives tens of millions of states: too many for the liveness check, so they are split. A one-off run of `fixed_sync` with two local ops, invariants only, passed over 17,376,538 distinct states in 2.5 minutes.

### Finding: an op applied on ACK can be lost if its echo arrives during a sync

`LiveObjects_lost_echo` fails `Converges` in 13 states:

1. The client publishes an increment, receives the ACK while SYNCED, and applies it locally. Its serial goes into `appliedOnAckSerials` (RTO9a2a4). LOCAL does not update `siteTimeserials` (RTLC7c).
2. Before the echo is delivered, the server sends an in-place ATTACHED that keeps the stream going. The client moves to SYNCING (RTO4c).
3. The echo arrives and is buffered (RTO8a).
4. The sync's snapshot does not include the op. This is allowed, because the op comes after the attach point.
5. At sync completion the snapshot replaces the counter's data (RTO5c1), which removes the local apply. RTO5c6 then applies the buffered echo, but RTO9a3 finds its serial in `appliedOnAckSerials` and discards it. RTO5c9 clears the set only afterwards.

The counter has now permanently lost the increment, until some later sync happens to include it. A server-initiated resync (RTO5) reaches the same state.

The fix is to clear `appliedOnAckSerials` before applying the buffered operations. After a sync, the snapshot's `siteTimeserials` alone decide whether a buffered op is already included. The `fixed` configs pass with that change.

### Finding: `publishAndApply` can wait forever after `detach()`

`LiveObjects_hang` fails `PublishSettles`:

1. The client publishes an increment while the channel is attached but still SYNCING.
2. The user calls `detach()`. RTO20e1 has nothing to fail, because the publish has not been ACKed yet.
3. The ACK arrives. The sync state is not SYNCED, so RTO20e waits for SYNCED.
4. The channel is already DETACHED, so it never enters DETACHED again and RTO20e1 never fires. The sync state stays SYNCING until the user attaches again, so the `increment()` promise never settles.

TLC also finds a second path. An OBJECT_SYNC that is already in flight arrives after `detach()` and moves the sync state back to SYNCING, because RTO5e and RTO8 do not check the channel state. An ATTACHED received while DETACHED does the same.

The fix is for RTO20e1 to fail a waiting `publishAndApply` while the channel is DETACHED, SUSPENDED or FAILED, whether it enters that state during the wait or is already in it. The `fixed` configs pass `PublishSettles` with that change.

### Observation: reads see an empty counter while the channel reattaches

`LiveObjects_detach_reads` fails `ReadsNotCleared`. RTO27a clears the objects' data on DETACHED but leaves the sync state SYNCED. After `attach()`, the channel is ATTACHING, so the access API (RTO25b) is allowed and reads the cleared data until the ATTACHED arrives. A `PathObject` held from before the detach reads 0. `get()` is not affected, because it waits for the attach first (RTO23e). This is expected from the spec text and does not affect convergence. The trace shows the window.

### Found while reading, not modelled

- With `HAS_OBJECTS` set and an empty OBJECT_SYNC, which RTO4a allows, RTO5c2 removes every object except `root`, but `root` keeps its old entries. RTO4b2 clears `root` only for `HAS_OBJECTS` = 0.
- RTO8 and RTO5e do not restrict which channel states OBJECT and OBJECT_SYNC are processed in.

### Limits

- One counter. No maps, tombstones, GC (RTO10), object creation or partial object state.
- No connection loss: the publish path's resend behaviour is in `RealtimePublish.tla`.
- `HAS_OBJECTS` is always set.

## ChannelState

`ChannelState.tla` models the `RealtimeChannel` state machine for one channel, from RTL3, RTL4, RTL5, RTL13 and RTN19b in `specifications/features.md`. It covers:

- the user's `attach()` and `detach()` calls, and the result of the latest of each (RTL4d, RTL5e);
- ATTACH and DETACH, and the server's ATTACHED and DETACHED replies, in order;
- `attach()` while DETACHING and `detach()` while ATTACHING waiting for the pending request (RTL4h, RTL5i);
- faults: a request timeout (RTL4f, RTL5f), a server-initiated DETACHED (RTL13), and transport loss;
- reconnecting with a successful or failed resume (RTN15c6, RTN15c7, RTL3d, RTN19b), and the connection going SUSPENDED (RTL3c);
- the channel retry timer (RTL13b).

The server answers ATTACH with ATTACHED, and DETACH with DETACHED, including when the channel isn't attached. A successful resume keeps the server's attachments and replays what it had sent. A failed resume, or a connection that went SUSPENDED, starts with no attachments. A client drops MESSAGE on a channel that isn't attached (RTL17), so an attachment the client has forgotten keeps receiving, and paying for, messages it drops.

One proposed spec change is a constant:

- `DetachTellsServer`: `detach()` from SUSPENDED (RTL5j) or while DISCONNECTED (RTL5l) moves to DETACHING and sends DETACH, at once or on reconnect (RTN19b), instead of moving straight to DETACHED. It does not apply while the connection is SUSPENDED, because the server has dropped the attachment by then.

| Property | Kind | Meaning |
|---|---|---|
| `NoSpuriousAttachFailure` | invariant | an `attach()` call fails only if a fault happened while it was pending |
| `NoSpuriousDetachFailure` | invariant | likewise for `detach()` |
| `AgreeAtRest` | invariant | once nothing is in flight and the connection is CONNECTED, the channel is ATTACHED exactly when the server holds an attachment |
| `IntentHonoured` | liveness | the channel ends up where the user last asked, on both sides. A detach that times out gives up (RTL5f), so it no longer counts |

### Results

| Config | `DetachTellsServer` | Result | Distinct states |
|---|---|---|---|
| `ChannelState_attach_race` | no | passes, with no faults | 34 |
| `ChannelState_detach_offline` | no | **fails `AgreeAtRest`** (7-state trace) | |
| `ChannelState_stale_detached` | yes | fails `NoSpuriousAttachFailure` (10-state trace) | |
| `ChannelState_fixed` | yes | passes, including liveness | 19,843 |

`ChannelState_fixed` allows five user calls, three faults, failed resumes and connection SUSPENDED.

### Finding: `detach()` while DISCONNECTED leaves the channel attached on the server

`ChannelState_detach_offline` fails `AgreeAtRest` in 7 states:

1. The channel is ATTACHED.
2. The transport drops, and the connection is DISCONNECTED.
3. The user calls `detach()`. RTL5l moves the channel straight to DETACHED without telling the server.
4. The connection resumes. The server still holds the attachment, and RTL3d only reattaches channels that are ATTACHING, ATTACHED or SUSPENDED, so nothing is sent for this one.

The server keeps sending messages on a channel the client has detached. The client drops them (RTL17), but they are still delivered and counted, and any presence member this connection entered stays present. This lasts until the connection closes. TLC also finds the same gap through RTL5j: a channel can be SUSPENDED while the server still holds the attachment (after an attach timeout, with the attachment kept by a resume), and `detach()` then moves it straight to DETACHED.

The fix is `DetachTellsServer`: while the server might still hold the attachment, `detach()` goes through DETACHING and sends DETACH, now or on reconnect (RTN19b). RTL5l can still go straight to DETACHED while the connection is SUSPENDED, or before it was ever CONNECTED. `ChannelState_fixed` passes with the change.

### Observation: a server DETACHED can be taken as the reply to DETACH

`ChannelState_stale_detached` fails `NoSpuriousAttachFailure` in 10 states, with one fault:

1. The server detaches the channel (RTL13) just as the user calls `detach()`.
2. The client takes the server's DETACHED as the reply to its DETACH, and the user's next `attach()` goes ahead.
3. The real reply then arrives while ATTACHING. RTL13b treats it as a failed attach: the channel goes SUSPENDED and `attach()` rejects.

DETACHED carries no request id, so the client can't tell the two apart. This needs a server DETACHED to coincide with a user detach, and the channel recovers by itself, so it is recorded rather than proposed for a fix.

### Found while reading, not modelled

- RTL4h, deferring an `attach()` until a pending detach completes, conflicts with RTL4d, which fails the callback on the next DETACHED. The model takes the callback to belong to the deferred attach.

### Limits

- One channel. No channel ERROR (RTL14), connection CLOSED or FAILED, `setOptions` (RTL16), or decode-failure recovery (RTL18).
- Only the latest `attach()` and `detach()` results are tracked.
- Timeouts are bounded faults rather than timers, so the model does not check RTL4f's timing guarantee.

