# Formal models

These are exploratory [TLA+](https://lamport.azurewebsites.net/tla/tla.html) models of parts of the features spec, checked with the TLC model checker. They are not wired into CI.

Each model is the spec as written. A model explores every interleaving of client calls, server messages and faults within its bounds, and checks properties that any SDK following the spec should have. So a property that fails here fails for every SDK that implements the spec faithfully.

- `RealtimePublish.tla` models realtime publishing: `channel.publish` and `presence.enter`/`update` across every connection state, channel states, NACKs, `queueMessages`, resume, `close()` and a server-initiated DETACHED.
- `LiveObjects.tla` models the LiveObjects objects sync and apply-on-ACK path for one counter.
- `ChannelState.tla` models the channel state machine: `attach()`, `detach()`, the ATTACH/DETACH exchange, timeouts, server DETACHED, transport loss and connection SUSPENDED.
- `PresenceSync.tla` models the presence set: live PRESENCE, SYNC sequences, the newness check, residual members and the events subscribers see.
- `MessageStream.tla` models a `MessageStream`: sequenced writes to one message, repairs after a failed write, and `abort`, against Ably's handling of `version.sequence`. It also models subscribers reading the message as AI Transport's chunk reader does.
- `AITurns.tla` models AI Transport turns on one channel: tabs posting turns and stopping them, agents publishing each turn and hearing cancels, and the chat transport handing each reply its turn's chunks. AI Transport has no spec yet, so this model follows the 2.0 draft of `ably-ai-transport-js` instead.
- `AIReconcile.tla` models how a page joins the conversation an application stores with what the channel holds, by rewinding the channel to a stored serial, as the 2.0 draft of `ably-ai-transport-js` shows it.
- `AIContinuity.tla` models how the 2.0 draft's `useChat` transport joins history with live delivery, what it does when the channel loses continuity, and how a reloaded page picks the conversation up.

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

`check.sh` needs Java 11 or later. It runs every config, in about five minutes, and checks each outcome against the one documented on the config's first line. To run some configs only, name them: `./check.sh ChannelState_*.cfg`. For a failing config, the number of distinct states depends on when a worker reaches the violation, so it varies a little between runs.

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

## PresenceSync

`PresenceSync.tla` models the presence set of one attached channel, from RTP1, RTP2, RTP18, RTP19 and RTP5f in `specifications/features.md`. It covers:

- other clients entering, updating and leaving, as live PRESENCE messages;
- ATTACHED with or without `HAS_PRESENCE` (RTP1, RTP19a);
- SYNC sequences of one page per member, in any order (RTP2c, RTP18), and empty syncs;
- the newness check (RTP2a, RTP2b2), ABSENT members during a sync (RTP2h2) and residual members (RTP19);
- in-place reattachment, with the stream either continuing or resuming after a gap, which also covers a reattach after SUSPENDED with the set kept (RTP5f);
- the ENTER, UPDATE, PRESENT and LEAVE events the app's subscribers receive.

What the model assumes about the server:

- `HAS_PRESENCE` stays set once a channel has had presence, so `HAS_PRESENCE` with an empty sync is common.
- The sync runs after ATTACHED. It reads the presence set at some later point, and its SYNC pages are interleaved with live PRESENCE messages. So live messages newer than the snapshot can arrive before the snapshot's pages.
- An empty presence set gives one SYNC page with `presence: []`.

The model reads RTP2h2 and RTP19 so that a LEAVE received during the sync does not count as updating the member, so RTP19 still emits its LEAVE. The other reading never emits it.

Constants select a reading or a proposed change, so each can be checked on its own:

- `Rtp19Seen` (reading): a member is no longer residual once any ENTER, UPDATE or PRESENT for it arrives during the sync. RTP5f's test description ("any members present before and after the sync should not emit presence events") needs this. FALSE reads RTP19's "added or updated" literally.
- `SyncFromAttached`: ATTACHED with `HAS_PRESENCE` starts the sync, which adopts the sync id of its first page.
- `AbsentForUnknown`: a LEAVE during a sync for a member not in the set is stored as ABSENT.
- `LeaveFix`: a LEAVE during a sync for a member the set has as PRESENT is emitted at once, and the member is no longer residual.

| Property | Kind | Meaning |
|---|---|---|
| `Converges` | invariant | once everything is delivered, the set holds exactly the server's members |
| `SyncEnds` | invariant | once everything is delivered, no sync is left open |
| `ViewMatches` | invariant | once everything is delivered, the members the app was told about are the members in the set |
| `NoDoubleLeave` | invariant | the app is never sent LEAVE for a member it has already seen leave |

### Results

| Config | Changes | Result | Distinct states |
|---|---|---|---|
| `PresenceSync_rtp19_literal` | all but `Rtp19Seen` | **fails `Converges`** (9-state trace) | |
| `PresenceSync_late_start` | all but `SyncFromAttached` | **fails `Converges`** (7-state trace) | |
| `PresenceSync_ghost` | all but `AbsentForUnknown` | **fails `Converges`** (8-state trace) | |
| `PresenceSync_leave_lost` | all but `LeaveFix` | **fails `ViewMatches`** (9-state trace) | |
| `PresenceSync_fixed` | all four | passes | 183,657 |

The configs use two members. `PresenceSync_fixed` allows four presence changes and two reattachments, and the rest allow three and one.

### Finding: a member who enters as the client attaches can be dropped

`PresenceSync_late_start` fails `Converges` in 7 states:

1. The client attaches to a channel that has had presence before, so ATTACHED has `HAS_PRESENCE` and the sync's snapshot is empty.
2. A member enters after the snapshot was read. The live ENTER arrives before the SYNC page, and is added to the set.
3. The empty SYNC page arrives. Under RTP18a, the sync starts here, so RTP19 counts the new member as residual, removes it and emits LEAVE.

The member is present on the server but missing from the client until the next sync. The fix is for ATTACHED with `HAS_PRESENCE` to start the sync. Then the live ENTER arrives during the sync and takes the member out of the residual set.

### Finding: a member who leaves as the client attaches can become a ghost

`PresenceSync_ghost` fails `Converges` in 8 states:

1. A member is present when the snapshot is read, and leaves straight after.
2. The live LEAVE arrives before the snapshot's PRESENT. RTP2h discards a LEAVE for a member not in the set.
3. The stale PRESENT then adds the member, and it stays in the set after it has left.

This happens whether the sync started on ATTACHED or not. The fix is to store such a LEAVE as ABSENT during a sync, so the newness check rejects the stale PRESENT.

### Finding: RTP19 read literally drops members that did not change

`PresenceSync_rtp19_literal` fails `Converges` in 9 states. A resync's page carries the same entry the set already has. That entry is not newer, so the sync has not "added or updated" the member, and RTP19 removes it with a LEAVE. Read this way, every member that did not change during a reattach would be removed, which contradicts RTP5f's test description. The fix is to word RTP19 as "members not seen during the sync".

### Finding: the spec never emits LEAVE for a member a sync added

`PresenceSync_leave_lost` fails `ViewMatches` in 9 states:

1. A member is added during a sync, which emits its ENTER or PRESENT.
2. The member leaves before the sync ends. RTP2h2 stores the LEAVE as ABSENT without emitting it.
3. The member was not present when the sync started, so it isn't residual, and RTP19 doesn't emit a LEAVE either.

Subscribers are never told it left. `LeaveFix` fixes this: emit the LEAVE once when it arrives, and take the member out of the residual set.

### Found while reading, not modelled

- RTP18b ends a sync by its cursor, not its contents, but does not say what to do with a SYNC that has no `presence` field. The server always sends `presence: []` for an empty sync, so this doesn't happen today.

### Limits

- Other clients' members only: no RTP17 re-entry, no synthesized leaves (RTP2b1), and no DETACHED or FAILED (RTP5a).
- Each SYNC page carries one member, and the server cancels an unfinished sync when it reattaches.
- The SYNC a client sends to resume a sync (RTL4c) is not modelled.

## MessageStream

`MessageStream.tla` models a `MessageStream` writing to one message, from the MessageStream clauses proposed for `features.md` (RTL34, RTL35 and RTMS1 to RTMS18). It covers:

- `append`, `update` and `delete`, and ephemeral writes, made from a fixed script at any moment (RTMS5 to RTMS10);
- sending each write at once, numbered with `version.sequence` (RTMS11);
- processing outcomes in order, confirming writes, and holding writes while a repair is needed or in progress (RTMS12, RTMS15, RTMS6e);
- repairs: the attempt's numbering, retries on a 40901 that reports the stored sequence, and stopping the stream (RTMS13, RTMS14);
- `abort`, which sends a message with no sequence (RTMS18), or, with `AbortSends` off, sends nothing;
- a stream adopted at a stale sequence (RTL35e);
- with `Subs` above 0, subscribers reading the message as AI Transport's chunk reader does (see [Subscribers](#subscribers)).

The server follows RTMS2. A write numbered one more than the stored sequence applies. One not more than it is acknowledged without applying. One further ahead is refused with 40901, which may or may not report the stored sequence. A write with no sequence applies whatever the stored sequence is.

Faults, bounded by `MaxFaults`:

- Ably NACKs a write without reporting a sequence, as for a timeout, a rate limit or a connection that fails with the write in flight. With `LateApply`, the write may still apply later, at any moment, under the RTMS2 rules. RTMS2g says this can happen: "Ably may `NACK` a write that timed out, and then apply it."
- With `Reorder`, Ably processes a write ahead of the one sent before it, and still sends their outcomes in the order the writes were sent.
- Ably applies a write but the ACK is lost, so the write is resent after a resume (RTN19a) and Ably sees it twice.

The constant `Fix` selects a proposed change, with `"none"` meaning the spec as written:

- `"monotonic"`: the stream never lowers _storedSequence_ to a sequence that a 40901 reports. This is a change to the client only.
- `"dupack"`: Ably's ACK says when a write was a duplicate (RTMS2c) and reports the stored sequence, and the stream treats a duplicate repair attempt as a 40901.
- `"jump"`: Ably applies a repair attempt or an abort message whose sequence is more than the stored sequence, not only one more. The stream numbers every repair attempt, and the abort message, one more than _lastSentSequence_.

| Property | Kind | Meaning |
|---|---|---|
| `Agreement` | invariant | once every write is confirmed, the stream's `message` matches the stored message, sequence included (RTMS3b1) |
| `ConfirmedApplied` | invariant | a confirmed write that is not ephemeral has applied, by itself or in a repair (RTMS15a) |
| `NoSwallowedRepair` | invariant | Ably never acknowledges a repair attempt that has not applied, unless an abort overtook it (RTMS13g) |
| `LastSentBound` | invariant | the stored sequence never exceeds _lastSentSequence_ (RTMS13g) |
| `AbortWins` | invariant | once the abort's message applies, the message keeps it (RTMS18f) |
| `AtMostTwoAttempts` | invariant | a repair never needs a third attempt |
| `Settles` | liveness | every write is eventually confirmed, unless the stream stops or aborts, so `flush` and `close` don't hang |
| `RepairExtends` | invariant | no subscriber receives a whole message, newer than what it has read, whose text doesn't begin with the text it has read |
| `ShowsStored` | invariant | a subscriber that has received every delivery shows the stored message |
| `ShowsWritten` | invariant | once every write is confirmed, a subscriber that has received every delivery shows what the stream wrote |
| `SubscribersSettle` | liveness | every subscriber that holds the message ends up showing the stored message |

### How Ably's server behaves

The two faults that break the spec are what Ably's realtime service does today, in these cases:

- A write that Ably NACKs with 50003 after the ACK timeout is still being processed, and it can still apply. But it keeps its place: a later write to the same message is processed after it, so it can't apply after a later write. Without a before-publish rule, `MessageStream_baseline` covers this.
- On a channel with a before-publish rule, such as moderation, Ably doesn't keep the order of publishes. The rule receives creates and updates but not appends, so an append can reach the sequence check ahead of an update sent before it. That is `Reorder`, and it needs no timeout or other fault.
- If the rule also takes longer than the ACK timeout, Ably NACKs the update with 50003 and may then apply it after the append was refused. That is `LateApply`.

MessageStream isn't designed for channels with a before-publish rule. On a channel without one, the server behaves as `MessageStream_baseline` assumes, and every property holds. The spec should say that a MessageStream needs a channel with no before-publish rule. The findings below show what goes wrong without that, and the fixes that would make it safe there.

### Results

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `MessageStream_baseline` | appends, an ephemeral write, an update and `abort`, with writes processed in order and no late applies | passes, including liveness | 10,087 |
| `MessageStream_delete` | as above, with a delete, so a repair can be a delete | passes, including liveness | 5,965 |
| `MessageStream_reorder` | an update, then appends, with reordering | **fails `Agreement`** (8-state trace) | |
| `MessageStream_reorder_monotonic` | reordering, with `"monotonic"` | passes, including liveness | 1,934 |
| `MessageStream_late_apply` | late applies | **fails `Agreement`** (10-state trace) | |
| `MessageStream_late_apply_dupack` | late applies, with `"dupack"` | **fails `Agreement`** (12-state trace) | |
| `MessageStream_abort_late` | late applies and `abort` | **fails `AbortWins`** (6-state trace) | |
| `MessageStream_jump` | late applies, reordering and `abort`, with `"jump"` | passes, including liveness | 36,167 |
| `MessageStream_stale_adopt` | a stream adopted one sequence behind | fails `ConfirmedApplied` (4-state trace): see below | |
| `MessageStream_subscribers` | four appends and `abort` without a message, read by two subscribers, one joining late, with writes processed in order and no late applies | passes, including liveness | 268,896 |
| `MessageStream_subscribers_late_apply` | as above, with late applies | **fails `RepairExtends`** (17-state trace) | |
| `MessageStream_subscribers_reorder` | as above, with reordering | **fails `RepairExtends`** (15-state trace) | |
| `MessageStream_subscribers_monotonic` | reordering, with `"monotonic"` | passes, including liveness | 326,763 |
| `MessageStream_subscribers_jump` | three appends, late applies, reordering and `abort`, with `"jump"` | passes, including liveness | 286,569 |
| `MessageStream_subscribers_abort_message` | `abort` with a message | fails `RepairExtends` (7-state trace): see below | |

What held up: when Ably processes writes in order and a NACKed write never applies after a later one, every property holds, including liveness. That covers NACKs with and without a sequence, lost ACKs and resends, ephemeral writes, writes held during a repair, a repair sent as a delete, and `abort`. RTMS13g's claim that Ably never acknowledges an attempt without applying it holds in that case too.

### Finding: a reordered write can make the stream lose a repair

`MessageStream_reorder` fails `Agreement` in 8 states, with no timeout:

1. The stream updates the message to `u` (sequence 1), then appends `a` (sequence 2).
2. Ably processes the append first and refuses it with a 40901 that reports stored sequence 0. Then it applies the update.
3. The client processes the outcomes in the order sent (RTMS12a). The update's ACK sets _storedSequence_ to 1 (RTMS12c). Then the 40901 sets it back to 0 (RTMS12e).
4. Nothing is pending, so the client sends the repair, holding `ua`, as sequence 1.
5. Ably has already reached sequence 1, so it acknowledges the repair as a duplicate without applying it (RTMS2c).
6. The client confirms both writes. `flush` resolves with the stream's `message` holding `ua`, while Ably stores `u`.

The stream never finds out. Its next append is numbered 2 and applies on top of `u`.

RTMS12e follows a reported sequence even when it is behind one the stream has already seen acknowledged, on the grounds that Ably's stored sequence never goes backwards. That's true, but a 40901 for a write processed early reports the sequence from before the writes sent ahead of it.

`MessageStream_reorder_monotonic` passes, including liveness. The fix is a change to the client only: the stream takes the larger of _storedSequence_ and the reported sequence. Then the repair is numbered 2 and applies. This doesn't fix the late-apply finding below, or reordering around `abort`.

### Finding: a write that applies after its NACK can undo a repair

`MessageStream_late_apply` fails `Agreement` in 10 states:

1. The stream appends `a` (sequence 1) and `b` (sequence 2).
2. Ably NACKs the first append without a sequence, for example after a timeout, but it is still in progress. The client sets _storedSequenceUnknown_.
3. The second append is processed first, and Ably refuses it with a 40901 that reports stored sequence 0.
4. The client takes 0 from the 40901 (RTMS12e). Nothing is pending, so it sends the repair, holding `ab`, as sequence 1 (RTMS13b3).
5. The first append now applies, so the message holds `a` at sequence 1.
6. The repair arrives as sequence 1. Ably acknowledges it as a duplicate without applying it (RTMS2c).
7. The client confirms both writes. `flush` resolves with the stream's `message` holding `ab`, while Ably stores `a`.

On Ably's server today this needs a before-publish rule that takes longer than the ACK timeout (see above).

RTMS12h says the stream waits until no write is in flight before it repairs. But RTMS2g says a write whose outcome is known may still apply, so waiting for _pendingWrites_ to empty is not enough. RTMS13g's argument covers the first attempt only when _storedSequenceUnknown_ is true. An attempt numbered from a reported stored sequence can still collide with a write that hasn't applied yet. `"monotonic"` doesn't help here, since the reported sequence isn't behind the stream's.

`MessageStream_late_apply_dupack` shows that telling the stream about duplicates is not enough. Ably NACKs both appends without a sequence. The first attempt, numbered 3, is refused with a 40901 that reports 0, so the second attempt is numbered 1, and Ably applies it. Then the second append, sequence 2, applies on top of it, and the message holds `abb`.

`MessageStream_jump` passes, including liveness, with late applies, reordering and `abort` all allowed. If a repair attempt is numbered one more than _lastSentSequence_ and Ably applies it whenever it is ahead of the stored sequence, then no write sent before it can apply after it. This needs a change to RTMS2 on the server. It also makes the protocol simpler: an attempt is never refused with 40901, so retries are no longer needed.

### Finding: a late or reordered write can overwrite `abort`

`MessageStream_abort_late` fails `AbortWins` in 6 states. The stream appends `a`, and the user calls `abort` with a message holding `x`. Ably NACKs the append without a sequence, then applies the abort's message. The append then applies on top, leaving `xa`. With `Reorder`, the same happens without a NACK, if the abort's message is processed ahead of the append. RTMS18f sends the abort's message with no sequence so that Ably applies it whatever the stored sequence is, but that also means a later write is not refused. With `"jump"`, the abort's message is numbered past every write sent, so no write sent before it can apply after it.

### Observation: a repair never needs a third attempt under RTMS2

RTMS13e allows 3 attempts, but `AtMostTwoAttempts` holds in every config. Only an attempt numbered one more than _lastSentSequence_ can be refused with 40901. The next attempt is numbered from the stored sequence that the 40901 reported, and that sequence can only have grown since, so Ably applies the attempt or acknowledges it as a duplicate.

Ably's server can need the third attempt, though. A 40901 can report the sequence of a write that Ably is still processing, and that write may then be refused. RTMS2d says the 40901 reports the stored sequence, so it should also allow for this. The model's server doesn't do it.

### Observation: adopting a stale message drops writes silently

`MessageStream_stale_adopt` adopts a message whose `version.sequence` is one behind Ably's stored sequence. The first write is numbered at or below the stored sequence, so Ably acknowledges it without applying it (RTMS2c), and the stream confirms it. RTMS1 assumes the stream is the only writer, so this is arguably out of scope. But a `Message` from history or from a subscription can be behind, and RTL35 doesn't warn about that. RTL35 or RTMS3b1 could say that `adoptMessageStream` needs the stored sequence, such as from the `message` of a stream whose `flush` has resolved. None of the fixes help here. AI Transport's agent adopts a stream this way after a handoff: it reads the message back with `getMessage` and passes it to `adoptMessageStream`. So the observation applies there if `getMessage` can return a version behind the stored one.

### Subscribers

With `Subs` above 0, subscribers read the message. Subscriber 1 reads it from its create. The others join at any moment, and may first read the message from history.

They read it as AI Transport's chunk reader does (`src/core/client/event-reader.ts` in the 2.0 draft of `ably-ai-transport-js`). AI Transport's agent writes each stream of text deltas with a `MessageStream`: its create holds the first delta, and each later delta is a `patch` that appends to the text. The reader keeps, for each message, the text it has read and the version it has read up to. It hands on to the reply the text each delivery adds:

- A whole message, newer than the version it holds, whose text begins with the text it holds: it hands on the rest.
- A whole message whose text doesn't begin with the text it holds: it logs a warning, takes the new text, and hands on nothing. Its comment gives the reason: "the text a repair carries always begins with the text delivered before it".
- A patch, newer than the version it holds, to a message it holds: it hands on the text the patch appends.
- Anything not newer than the version it holds: nothing.

What the model assumes of Ably's delivery:

- Ably delivers each write it stores, in the order it stores them, each under a newer version. It delivers nothing for a write it refuses or acknowledges as a duplicate.
- Ably delivers an append as the text it adds, or as the whole message at that version. It can send the whole message at any time, and does for the first delivery on an attachment. It delivers every other write, a repair included, as the whole message.

AI Transport's writer calls `abort` without a message, so the subscriber configs turn `AbortSends` off, except `MessageStream_subscribers_abort_message`. They use appends only, which is all the writer makes.

What held up: when Ably processes writes in order and a NACKed write never applies after a later one, every subscriber shows exactly what the stream wrote, including liveness (`MessageStream_subscribers`). That covers NACKs with and without a sequence, lost ACKs and resends, repairs, `abort`, a subscriber joining late with or without a history read, and Ably sending an append as the whole message. So on a channel without a before-publish rule, the reader's assumption holds.

#### Finding: a repair can replace text that subscribers have shown

`MessageStream_subscribers_reorder` fails `RepairExtends` in 15 states. The stream appends `a`, `b`, `a`:

1. Ably processes `b` (sequence 2) ahead of `a` (sequence 1), as in `MessageStream_reorder`. The stream's repair, holding `ab`, is acknowledged as a duplicate without applying. Ably holds `a`, and the stream holds `ab`.
2. The stream appends `a` as sequence 2. Ably applies it, so it holds `aa`, but the ACK is lost, and the resend is NACKed without a sequence.
3. A subscriber reads `aa`.
4. The stream repairs the message with `aba` as sequence 3, which Ably applies.
5. The subscriber receives `aba`, which doesn't begin with `aa`. The reader logs a warning and hands on nothing, so the reply shows `aa`.

The repair does what it should: Ably's message ends up holding what the stream wrote. But a subscriber that read the text in between keeps showing it, while a page that reads the message later shows `aba`. Steps 2 to 5 need only faults that a channel without a before-publish rule has. Step 1 needs the before-publish rule.

`MessageStream_subscribers_late_apply` fails `RepairExtends` in 17 states in the same way, with late applies in place of reordering, as in `MessageStream_late_apply`.

So the reader's assumption needs the stream never to lose text silently, which is what `MessageStream_reorder` and `MessageStream_late_apply` found it can do. The fixes for those carry over: `MessageStream_subscribers_monotonic` passes with reordering, and `MessageStream_subscribers_jump` passes with reordering and late applies.

The reader's warning case can't do better within one reply: the reply has already shown the text, and the text deltas it hands on can only add to it. It could end the reply with an error instead, as `AIContinuity`'s `FailOnLoss` fix does when the reader loses continuity, so that `useChat` shows the reply as failed and the page can read the message again. The model doesn't check that change.

#### Observation: `abort` with a message replaces the text

`MessageStream_subscribers_abort_message` fails `RepairExtends` in 7 states. The stream appends `a` and then calls `abort` with a message holding `x`. A subscriber that has shown `a` receives `x`, and keeps showing `a`. This is what RTMS18d says `abort` does, so the reader's assumption holds only for streams whose `abort` has no message. AI Transport's writer passes none.

### Limits

- One stream on one connection, and the stream is the only writer (RTMS1).
- The message's data is a sequence of tokens, and name and extras are left out. A patch would behave as an update for these properties, so it is not modelled.
- `flush` and `close` are not actions. The properties are stated over _confirmedCount_, which is what `flush` waits for (RTMS16c).
- Outcomes arrive in the order the writes were sent, so RTMS12a's handling of a write that fails before it is sent is not exercised.
- A NACKed write that applies late can apply at any later moment, and `Reorder` swaps any two messages next to each other. On Ably's server, both need a before-publish rule, which mostly holds back creates and updates.
- The configs use three or four writes and at most three faults.
- Subscribers receive every delivery in order. A subscriber that misses one on the same attachment, or reads history that overlaps live delivery, is `AIContinuity`'s case. The subscriber configs use appends only, and ephemeral writes, which Ably delivers without storing, are not delivered to them.

## AITurns

`AITurns.tla` models AI Transport turns on one conversation channel: how a turn starts and ends, how Stop cancels one, and how a tab's chat transport hands each reply the chunks of its turn. AI Transport has no spec yet, so the model follows the 2.0 draft of `ably-ai-transport-js` ([#439](https://github.com/ably/ably-ai-transport-js/pull/439) and the stack below it): the Vercel chat transport and its turn reader in the tab, and the agent adapter's pipe in the agent.

In 2.0 a turn is a run of chunks on the channel, from a `start` chunk to the first terminal chunk after it: `finish`, `abort` or `error`. The SDK has no cancel of its own. Stopping the agent, and running one turn at a time, are the application's job, and the model follows the pattern the README and the transport's documentation give:

- `sendMessages` opens a reply that waits for the next `start` chunk, then posts the turn to the backend. The transport is reading the channel before it posts.
- Stop calls `useChat`'s `stop()`, which ends the reply in this tab, and publishes a `cancel` on the channel without waiting for it.
- The backend runs the agent past the request, and starts a turn only once the previous turn has published its terminal chunk, in the order the requests arrived.
- The agent subscribes to the channel for cancels before it publishes anything. When it hears one, its pipe publishes nothing more and rejects, and the agent publishes `abort`.

A turn's chunks are `start`, one `text` and `finish`. A stream of deltas is one message on the channel, so one `text` chunk stands for it.

`Tagged`, `TagCancel` and `Rewind` are proposed fixes, with `FALSE` meaning the 2.0 draft. The other switches choose how the application, the server and the user behave:

- `Tagged`: a reply takes only its own turn's chunks, by an id the request carries and every chunk repeats. AG-UI's client already does this with `runId`, and the demo agent already puts the prompt's id on every message of a turn as a header.
- `TagCancel`: a `cancel` names its turn, and an agent acts only on its own.
- `Rewind`: an agent that subscribes also reads the cancels published before it subscribed, by a rewind or a history read.
- `EarlyAttach`: an agent subscribes as soon as its request arrives, while an earlier turn may still be running. Otherwise it subscribes once its turn may run.
- `CrossOrder`: a subscriber may receive two publishers' messages in an order other than the channel's (see below).
- `MayFail`: an agent can fail at any point before its pipe resolves, and `error` is published for it.
- `MayStop`: the user can press Stop.

| Property | Kind | Meaning |
|---|---|---|
| `ReplyOwnTurn` | invariant | a reply shows the turn its tab posted, not another |
| `ReplyPure` | invariant | a reply holds the chunks of one turn only |
| `CancelRightTurn` | invariant | a cancel stops only the turn the user stopped |
| `NoLostCancel` | invariant | a turn that was stopped before its agent subscribed is not run to its end |
| `RepliesEnd` | liveness | every reply ends, so `useChat` doesn't stay `submitted` or `streaming` |
| `TurnsEnd` | liveness | every turn that is posted ends with a terminal chunk on the channel |

### How Ably's server behaves

- Each region gives the channel's messages an order, and every subscriber connected to that region receives them in it. The position of a message is fixed by the time its publisher receives the ACK.
- A message published in another region joins that order when it arrives. So subscribers in two regions can receive two publishers' messages in different orders. This also holds when the second message was published only after the first was ACKed. One publisher's own messages arrive in order. With `CrossOrder` off, every publisher is on the same region.
- A message that a tab publishes takes its place on the channel when it reaches Ably. Its request to the backend travels separately, so the two can arrive in either order.

### Results

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `AITurns_no_stop` | one tab, three turns, no Stop, agents on different regions | passes, including liveness | 53 |
| `AITurns_stop_send` | one tab, Stop then a second turn | **fails `ReplyOwnTurn`** (7-state trace) | |
| `AITurns_stray_cancel` | one tab, Stop then a second turn | **fails `CancelRightTurn`** (8-state trace) | |
| `AITurns_hang` | one tab, Stop then a second turn | **fails `RepliesEnd`** (19-state trace) | |
| `AITurns_lost_cancel` | one tab, Stop before the agent subscribes | **fails `NoLostCancel`** (10-state trace) | |
| `AITurns_cross_region` | one tab, agents on different regions | **fails `ReplyPure`** (14-state trace) | |
| `AITurns_late_error` | one tab, no Stop, an agent that fails after `finish` | **fails `ReplyOwnTurn`** (13-state trace) | |
| `AITurns_fixed` | `Tagged`, `TagCancel` and `Rewind`, with failures and cross-region order | passes, including liveness | 217,538 |
| `AITurns_fixed_tabs` | as fixed, with two tabs sending at once, failures and `EarlyAttach` | passes | 16,525,963 |

A larger run of the fixed design adds `CrossOrder` to `AITurns_fixed_tabs` and checks the same invariants. It passes, with 296,606,141 distinct states. It takes 29 minutes, so it isn't one of the configs `check.sh` runs.

What held up: when one tab sends turns one after another and never presses Stop, every property holds in the 2.0 draft, including liveness, even with agents on different regions (`AITurns_no_stop`). The trouble starts when a turn is stopped and another is sent before the first one's chunks have all arrived, which is the normal way to use a Stop button. Two tabs or devices sending at once cause the same problems as Stop: with `Tabs = {1, 2}` and no Stop, the second tab's reply takes the first tab's turn.

### Finding: a reply can show the turn before it

`AITurns_stop_send` fails `ReplyOwnTurn` in 7 states:

1. The user sends turn 1, then presses Stop before its `start` chunk has arrived. The reply ends in the tab, and the `cancel` is on its way.
2. The user sends turn 2. Its reply waits for the next `start` chunk.
3. Turn 1's agent hasn't heard the cancel yet, and publishes `start`.
4. Turn 2's reply takes it, and shows turn 1's reply as the answer to the second prompt.

If turn 1's agent then hears the cancel, it publishes `abort`, which ends turn 2's reply. Turn 2's own reply comes next, and no reply in the tab takes it.

An `error` between turns ends every waiting reply, as the reply of an agent that failed before it streamed anything. `AITurns_late_error` shows that this needs no Stop. Turn 1 publishes `finish`, and the tab sends turn 2. Then the agent dies before it returns, and whatever runs it publishes `error` for turn 1. Turn 2's reply ends with turn 1's error.

The transport's documentation says what a reply takes: the next `start` chunk on the channel. The window is the time between Stop and the stopped turn's `start` reaching the tab, which includes the request to the backend and the agent starting up. Stopping a turn that seems slow to start is common.

`Tagged` fixes it. The transport puts an id in the request, the agent repeats it on every chunk of the turn, and a reply takes only chunks that carry its id. A waiting reply also ends at a terminal chunk with its id, for a turn stopped before its `start`. The demo agent already tags every message with the prompt's id, as `requestId`, and AG-UI's client already matches a run by its `runId`.

### Finding: a cancel can stop the next turn

`AITurns_stray_cancel` fails `CancelRightTurn` in 8 states. The user sends turn 1, presses Stop, and sends turn 2. The request for turn 2 reaches the backend first, its agent subscribes, and then the `cancel` arrives. The cancel names no turn, so turn 2's agent stops.

The requests don't need to cross. `AITurns_hang` has them arrive in order:

1. The user sends turn 1 and presses Stop. The `cancel` is delayed, for example while the tab's connection is down: the Pub/Sub SDK queues the publish and sends it after it reconnects.
2. Turn 1 runs to its end without hearing it, and its `finish` reaches the tab.
3. The user sends turn 2. Its agent subscribes, and then the `cancel` arrives. Turn 2's agent stops before its `start`, and publishes `abort`.
4. A chunk between turns reaches no reply, so turn 2's reply waits for a `start` that never comes, and `useChat` stays `submitted` until the user presses Stop again. That fails `RepliesEnd`.

With `EarlyAttach`, the agent of a queued turn also hears a cancel meant for the turn still running, so one Stop stops both.

`TagCancel` fixes it: the cancel names its turn by the same id as `Tagged`, and an agent ignores a cancel for another turn. `Tagged` alone stops the hang, since turn 2's `abort` then ends its own reply, but turn 2 is still stopped.

### Finding: a cancel published before the agent subscribes is lost

`AITurns_lost_cancel` fails `NoLostCancel` in 10 states. The user presses Stop before the agent has subscribed, which is easy while the request is still on its way. The `cancel` is on the channel before the subscription, so the agent never hears it, and the turn runs to its end. The tab has already let go of it, but the model still produces the turn, and a tab that reloads shows it.

`Rewind` fixes it: when the agent subscribes, it also reads the cancels published since the turn was posted, with a rewind or a history read, before it publishes anything. That needs `TagCancel`, or an old cancel would stop every later turn. Another fix is for the backend to keep the cancels it has received and check them before it starts a turn.

### Finding: agents on different regions can mix two turns' chunks

`AITurns_cross_region` fails `ReplyPure` in 14 states. Turn 1's agent publishes `abort`, and only then does turn 2's agent publish `start`, as the backend contract requires. But the two agents are connected to different regions, so the tab receives turn 2's `start` before turn 1's `abort`. Turn 2's reply begins at the `start`, and then turn 1's `abort` ends it.

This needs two agents, or an agent and whatever publishes `error` for it, to connect to different Ably regions. A backend in one cloud region usually connects to one Ably region, but a backend spread over several regions, or a connection that falls back to another region, doesn't. The backend's rule, "start a turn only once the previous one has published its terminal chunk", doesn't order the chunks for a subscriber in another region. `Tagged` fixes this too: a reply drops chunks without its id.

### Limits

- A tab reads the channel from before its first turn. Joining a turn that is already running, with `reconnectToStream` after a reload, isn't modelled here. `AIContinuity` models it.
- A stream of deltas is one `text` chunk, so the delta handling and repairs that `MessageStream` models are left out. `MessageStream` also checks how a tab reads them.
- A turn's `error` tail (`finish-step` and `finish` after an `error`) isn't modelled.
- The publish of `abort` always succeeds. In the draft it is best effort, and a turn without a terminal chunk stays open until the next `start`.
- The cancel and the backend's queue follow one reasonable pattern, and an application can build them differently. The findings are about that pattern, and about the transport's rule that a reply takes the next `start` chunk.
- The configs use two turns and one tab, or two tabs without `CrossOrder`.

## AIReconcile

`AIReconcile.tla` models how a page shows a conversation that is partly in the application's store and partly only on the channel. AI Transport 1.x did this in the SDK, by matching the echo of the user's own message against an optimistic copy. The 2.0 draft has no conversation of its own, and the page shows the user's prompt only when the channel delivers it, so there is nothing to match. What is left is joining the store with the channel. The model follows the pattern the README's "Catching up from a stored serial" section and its minimal demo give:

- The tab publishes the user's prompt on the channel, then posts it to the backend with the serial the publish returned.
- When the request arrives, the backend records the prompt and an empty placeholder for its reply, with the prompt's serial. Once the reply's pipe resolves, it records the reply, with the serial of the reply's last message. The stored serial only moves forward.
- When the agent can't finish a reply, it publishes `abort`, and the placeholder stays empty. In the demo that happens when the model call fails, or when the tab that asked closes and the request is aborted.
- A page reads the store and shows what it holds. It then attaches the channel with `rewind` set to the stored serial, or with no rewind when nothing is stored. A prompt it receives goes in the list by id. A `start` resets the reply's place in the list and opens the reply's stream, and the reply's text goes through that stream.

A reply is `start`, one text message that one patch appends to, and `finish`. The model counts text in deltas.

`Ingest` and `RewindAll` are proposed fixes, with `FALSE` meaning the demo as written. `Wait` and `MayAbort` choose how the user and the agent behave:

- `Wait` says when the next prompt can be sent. With `"stored"`, that is once the backend has recorded the previous turn. With `"ended"`, it is once the previous turn's last message is on the channel, as for one tab whose composer is held while a reply streams. With `"any"`, it is at any time, as from a second tab. One tab can also do this before the reply's first chunk arrives, since the composer is held only while a chunk has arrived and the reply is still running.
- `MayAbort`: the agent can stop before `finish`.
- `Ingest`: one writer records the channel into the store in channel order, and moves the stored serial only to a point where no reply is open.
- `RewindAll`: a page with nothing stored rewinds the whole channel, rather than attaching with no rewind.

| Property | Kind | Meaning |
|---|---|---|
| `NothingLost` | invariant | once a page has read everything on the channel, it shows every prompt, and every reply with all the text the channel holds for it |
| `NoExtraText` | invariant | a page never shows more of a reply than the channel holds |
| `ReplyAfterPrompt` | invariant | a page shows a reply only after the prompt it answers |

### How Ably's server behaves

- `rewind` set to a serial starts after that message's place in the channel's order, in the region the page is connected to. It delivers what comes after it, in that order, and then live messages, with no gap and no duplicate between the two.
- A message that was appended to comes once, as one update with its content so far, at the place of its latest version. Appends after the attach arrive as patches.
- Right after the rewind point, appends to a message created at or before the serial are skipped. Further on, they are delivered as an update.
- A rewind delivers at most 1,000 messages, and keeps the newest when there are more.

The model has one region, where a serial is a position in the channel's order. Serials are stamped from each region's clock, so with publishers in different regions this holds only while the clock skew between regions is smaller than the time a message takes to cross between them. The server makes the same assumption.

### Results

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `AIReconcile_first_prompt` | the demo as written, one tab that waits for each turn to be stored | **fails `NothingLost`** (4-state trace) | |
| `AIReconcile_one_tab` | as `first_prompt`, with `RewindAll` | passes | 804 |
| `AIReconcile_record_lag` | one tab that sends once the reply has ended, before it is recorded | **fails `NothingLost`** (11-state trace) | |
| `AIReconcile_abort` | one tab that waits for each turn to be stored, with aborts | **fails `NothingLost`** (10-state trace) | |
| `AIReconcile_two_tabs` | prompts sent at any time | **fails `NothingLost`** (6-state trace) | |
| `AIReconcile_fixed` | `Ingest` and `RewindAll`, with prompts sent at any time and aborts | passes | 1,995,247 |

The four failing configs other than `first_prompt` turn `RewindAll` on, so each one shows a separate finding.

What held up: no config fails `NoExtraText` or `ReplyAfterPrompt`. The page never shows a reply's text twice, even when the rewind replays a reply whose placeholder the store holds, and never shows a reply above its prompt. When one tab sends a turn only after the previous one has been stored, and the agent always finishes, the page shows the whole conversation, given `RewindAll` (`AIReconcile_one_tab`).

### Finding: a page that opens before anything is stored misses the first prompt

`AIReconcile_first_prompt` fails `NothingLost` in 4 states. The tab publishes the conversation's first prompt, and its request is still on the way to the backend. A second tab opens the conversation and finds nothing stored, so it attaches with no rewind and never receives the prompt. It then shows the reply live, without the prompt it answers.

`RewindAll` fixes it. A page with nothing stored rewinds the whole channel, for example by message count, or reads the channel's history.

### Finding: a stopped reply is lost once the next turn is stored

`AIReconcile_abort` fails `NothingLost` in 10 states:

1. The agent publishes part of turn 1's reply and stops. In the demo, that happens when the model fails or the tab that asked is closed. The store holds an empty placeholder for it.
2. The user sends turn 2, and the backend stores it, with the serial of turn 2's prompt.
3. A page loads, and rewinds from turn 2's prompt. Turn 1's reply comes before it on the channel and is empty in the store, so the page shows an empty reply.

The demo's comment says that a page fills a cancelled reply's placeholder from the channel. That holds only until the next prompt is stored. After that, every page shows the reply as empty.

### Finding: a reply that ends just before the next prompt can be lost

`AIReconcile_record_lag` fails `NothingLost` in 11 states. It is the same gap as an abort, but for a reply that finished. The backend records a reply only once its pipe resolves. The tab sees `finish` at about the same time, so the user can send the next prompt before the reply is recorded. The backend stores the new prompt's serial while the store holds only an empty placeholder for the reply before it. A page that loads before that reply is recorded rewinds past it. A real store write takes time, but this window is short.

### Finding: two turns at once can lose a prompt or a reply

`AIReconcile_two_tabs` fails `NothingLost` in 6 states. Two tabs publish a prompt each, and the second request reaches the backend first. The store then holds the second turn with its serial, and a page that loads now rewinds past the first prompt. When the first request arrives, the backend stores it, but the page has already read the store, so it never shows the first prompt.

The requests don't need to cross. If turn 2 is sent while turn 1's reply is streaming, a page that loads after turn 2 is stored rewinds from turn 2's prompt. It misses turn 1's `start`, so it shows none of turn 1's text, even after turn 1 is stored.

The demo stores a serial that only moves forward. That only works if the store holds everything on the channel up to that serial, and with two turns in flight it doesn't. The same holds for an application that stores the serial of each prompt and each finished reply, as the README describes.

`Ingest` fixes all three findings. The store is written in channel order by one writer, such as a server that subscribes to the channel, and the stored serial moves only to a point where no reply is open. A page then rewinds from a point where the store holds everything before it. Having the backend publish and record each prompt, one at a time per conversation, puts prompts in the store in channel order. It doesn't fix the abort and record-lag findings, or a reply that is still running when the next prompt is stored.

### Limits

- A page reads the store once. The demo reads it again and remounts the page after the channel loses continuity, and the model treats that the same as a new page load.
- The model has one region, and doesn't model the rewind limit of 1,000 messages. A conversation with more than 1,000 messages after the stored serial loses its oldest.
- A reply is one text message with one append. Tool calls and several text messages work the same way, but aren't modelled.
- The `useChat` transport doesn't use a rewind. It reads history back to the latest turn, and an application gives `useChat` its stored messages. That join has gaps of its own, which `AIContinuity` checks.
- The configs use two turns and one page.

## AIContinuity

`AIContinuity.tla` models how the 2.0 draft's `useChat` transport reads a conversation's channel. It covers three things: how the transport joins history with live delivery, what it does when the channel loses continuity, and how a reloaded page picks the conversation up. `AIReconcile` covers the other pattern, rewinding the channel from a stored serial.

The model follows the transport's code:

- The transport keeps one reader per channel. The reader subscribes, attaches the channel if nothing else has, and reads history from the attach point back to the newest `start` chunk. It then takes the messages that arrived while it read history, and keeps the latest turn.
- The chunk reader holds each text message's text and `version.serial`. It drops a delivery whose version it already holds, and a patch to a message it doesn't hold.
- `sendMessages` opens a reply that waits for the next `start`. `reconnectToStream` replays the latest turn if it is still running, and otherwise returns `null`.
- When the channel loses continuity, the reader is marked stale but goes on feeding the replies it has. That means the channel becomes SUSPENDED or FAILED, or ATTACHED without `resumed`. The next call replaces the stale reader and ends its replies as a stop. If the old reader attached the channel, the call also detaches the channel and attaches it again.

The application follows the README's `useChat` example:

- The backend runs turns one at a time. It records each finished reply before it starts the next turn, since it reads the conversation from its store.
- A page reads the store when it loads, then mounts `useChat` with `resume: true`, which calls `reconnectToStream`.
- A page sends a turn only once the previous turn has started on the channel. `AITurns` covers what happens when it hasn't.

A turn is `start`, one text message that one or two patches append to, and `finish`. The model counts text in deltas.

Switches:

- `MaxLoss` and `MaxLoads`: how many times the channel can lose continuity, and how many times the page can reload.
- `AppAttaches`: the application attaches the channel itself when the page mounts, so the transport can find it already attached.
- `SameAttachment`: a loss can also be a discontinuity on an attachment that stays in place. Otherwise every loss ends with a fresh attachment.

`FailOnLoss` and `RejoinFix` are proposed fixes, with `FALSE` and `"none"` meaning the code as written:

- `FailOnLoss`: when the reader goes stale, it ends the replies it feeds with an error.
- `RejoinFix`: `reconnectToStream` is told which turns the page's stored messages lack.
  - With `"latest"`, it replays the latest turn if that is one of them, even if it has ended. Otherwise it waits for the next turn, if one is still to start.
  - With `"all"`, it reads history back to the oldest turn the page lacks and gives the page every one of those turns that has ended. Then it joins a running turn or waits for the next one. After that reply ends, the page resumes again while it still lacks a turn.

| Property | Kind | Meaning |
|---|---|---|
| `TextExact` | invariant | a reply holds one turn's text in order, with no delta twice or skipped |
| `FinishedWhole` | invariant | a reply that ends with its turn's `finish` holds the turn's whole text |
| `NoSilentLoss` | invariant | once the page is idle and every turn sent has ended, every turn shows on the page: from the store, as a whole reply, or as a reply that visibly stopped or failed |

The model also defines `RightTurn`: a reply sent for a turn reads that turn. No config checks it, since `AITurns` covers it.

### How Ably's server behaves

- An attach without rewind starts at a point in the channel's order. History requested with `untilAttach` covers the messages up to and including that point. Live delivery starts after it. In one region there is no gap and no duplicate between the two.
- History is not a snapshot at the attach point. A message that was appended to around the attach point can be left out, returned as it stood at the attach point, or returned with later appends. The model allows all three.
- On each attachment, the first delivery of a message that has been appended to is the whole message. After that, appends arrive as patches. The server can also send the whole message at any time.
- When a resume fails, the channel attaches again without `resumed`. The server may first replay some of what the client missed, as whole messages. The rest is never delivered.
- After a discontinuity on an attachment that stays in place, the server goes on sending patches for messages it had already delivered on it. That holds even though the client missed the versions in between. This comes from reading the server's code; no test covers it.
- When the server combines several appends, it gives them a single new version. The versions in between never exist, so history never returns one. The model's patches are the appends the server commits.

The model has one region.

### Results

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `AIContinuity_base` | one page that sends two turns, with no loss and no reload | passes | 55 |
| `AIContinuity_lost_tail` | the channel loses continuity once, and attaches again on a fresh attachment | **fails `FinishedWhole`** (17-state trace) | |
| `AIContinuity_same_attachment` | a loss that can be a discontinuity on the same attachment, checking `TextExact` only | **fails `TextExact`** (18-state trace) | |
| `AIContinuity_reload` | the page reloads once | **fails `NoSilentLoss`** (20-state trace) | |
| `AIContinuity_rejoin_latest` | as `reload`, with `RejoinFix` set to `"latest"` | **fails `NoSilentLoss`** (33-state trace) | |
| `AIContinuity_fixed` | `FailOnLoss`, and `RejoinFix` set to `"all"`, with one loss on either kind of attachment and one reload | passes | 20,894 |
| `AIContinuity_fixed_three_turns` | as `fixed`, with three turns, two losses and two reloads | passes | 435,790 |
| `AIContinuity_fixed_app_attaches` | as `fixed`, with the application attaching the channel itself | **fails `TextExact`** (26-state trace) | |

Each fix is needed. With `FailOnLoss` off, `fixed` fails `FinishedWhole`. With `RejoinFix` off, it fails `NoSilentLoss`.

What held up: when the transport attaches the channel itself, its join of history and live delivery is sound. In `fixed`, no reply shows a delta twice or skips one, whichever version history returns for a message appended to around the attach point, and wherever the server sends a whole message instead of a patch. The chunk reader's version check does that work: history can overlap live delivery, and the reader drops what it already holds. A turn that is running when the page loads is rejoined from its `start`.

### Finding: a reply can finish without the text sent while the channel was out

`AIContinuity_lost_tail` fails `FinishedWhole` in 17 states:

1. A tab sends turn 1, and its reply has the turn's `start`.
2. The channel loses continuity. Meanwhile, the agent publishes the turn's text message and its patch, and neither is delivered.
3. The channel attaches again without resuming. The reader is stale, but it still feeds the reply. Then `finish` arrives, and the reply ends as finished, with no text.

`useChat` shows an empty reply, as finished and with no error, until the page reloads. The transport's documentation says a reply "may miss chunks" when the channel loses continuity, and this is what that looks like. Text that keeps streaming after the re-attach is recovered, because the first delivery of a message on a fresh attachment is the whole message. Text whose message gets no further patch after the re-attach is lost. So is a whole chunk published while the channel was out, such as a tool call.

`FailOnLoss` fixes it. When the reader goes stale, it ends the replies it feeds with an error, as the AG-UI client already does with `SessionContinuityNotGuaranteed`. `useChat` shows the reply as failed, and the next call reads the channel again. A gentler fix would read the channel again and carry the reply on from where it got to, but the model doesn't check that.

### Finding: after a discontinuity, a reply can skip text in the middle

`AIContinuity_same_attachment` fails `TextExact` in 18 states. The reply has delta 1 when the attachment has a discontinuity, and delta 2's patch is never delivered. The server sends delta 3 as a patch, because this attachment has already delivered the message. Its version is newer than the one the chunk reader holds, so the reader appends it. The reply shows deltas 1 and 3 without 2, and carries on as if nothing were missing.

The chunk reader checks only that a version is newer than the one it holds, not that it follows it. `FailOnLoss` covers this case too, since the reader is stale by then. The server could also send the whole message for the first append after a discontinuity, as it does on a new attachment.

### Finding: a turn that ends while the page loads is not shown

`AIContinuity_reload` fails `NoSilentLoss` in 20 states:

1. A tab sends turn 1, and the agent starts it.
2. The page reloads and reads the store while turn 1 is running, so the store doesn't hold turn 1's reply.
3. Turn 1 ends before the transport attaches the channel.
4. `reconnectToStream` reads history, finds that the latest turn has ended, and returns `null`.

The page shows turn 1's reply neither from the store nor from the channel. It appears only after another reload.

A probe found the same result when the page reloads after sending a turn but before the agent publishes its `start`. `reconnectToStream` finds no turn running and returns `null`, and when the turn streams, no reply on the page reads it.

`RejoinFix` set to `"latest"` fixes both cases. `useChat` passes `reconnectToStream` only the chat's id, so the transport would need to be told which turns the page lacks, through an option or a call from the page.

### Finding: replaying the latest turn isn't enough

`AIContinuity_rejoin_latest` fails `NoSilentLoss` in 33 states:

1. The page shows turn 1's reply and sends turn 2.
2. The page reloads and reads the store before the backend has recorded turn 1.
3. While the page loads, turn 2 runs to the end.
4. The store as read lacks both turns. `reconnectToStream` replays turn 2, the latest, and turn 1 shows nowhere.

There is a second way to get here. Once a reply has failed or stopped, the user can send the next turn while the previous one is still running. A page that reloads then can lack both a running turn and one that hasn't started.

`RejoinFix` set to `"all"` fixes this, and `AIContinuity_fixed` passes with it. `useChat` resumes one assistant message, so giving the page earlier turns needs a way to add messages, such as `setMessages`. The other way is the `AIReconcile` pattern, where the page rewinds from a serial the store holds everything up to.

### Finding: an application that attaches the channel itself can lose text in the middle

`AIContinuity_fixed_app_attaches` fails `TextExact` in 26 states, with both fixes on:

1. The application attaches the channel when the page mounts, while turn 1 is running.
2. The first delivery of the turn's text message on this attachment is the whole message, with deltas 1 and 2. It reaches only the application's listener, because the transport hasn't subscribed yet.
3. The transport subscribes. History, read from the application's attach point, returns the message as it stood there, with delta 1.
4. The next patch carries delta 3, and the transport appends it. The reply shows deltas 1 and 3.

The transport's documentation already says to leave the first attach to the transport, because history reaches back only to where the channel attached. This finding shows that the cost is worse than missing messages: text can be missing from the middle of a reply that otherwise looks whole. The fixes don't cover it. The transport logs a warning when it finds the channel already attached, and could refuse to read such a channel, or detach and attach it again.

### Limits

- The model has one region. With publishers in more than one region, history may return a message that is also delivered live. The chunk reader's version check would drop the second copy of a text message, but not of a `start` or `finish`.
- The model doesn't model history for messages older than the server's recent window, about two minutes or 1,000 messages. Older messages come from storage, which can lag behind. A text message served from there can be older than what was already delivered. If no further patch arrives, the reply keeps the older text.
- A turn is one text message. Tool calls, several text messages, and turns that end with `abort` or `error` aren't modelled.
- A failed attach or history read isn't modelled, and neither is Stop.
- The configs use one page, and two turns, or three in one config.
