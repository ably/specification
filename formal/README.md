# Formal models

These are exploratory [TLA+](https://lamport.azurewebsites.net/tla/tla.html) models of parts of the features spec, checked with the TLC model checker. They are not wired into CI.

Each model is the spec as written. A model explores every interleaving of client calls, server messages and faults within its bounds, and checks properties that any SDK following the spec should have. So a property that fails here fails for every SDK that implements the spec faithfully.

- `RealtimePublish.tla` models realtime publishing: `channel.publish` and `presence.enter`/`update` across every connection state, channel states, NACKs, `queueMessages`, resume, `close()` and a server-initiated DETACHED.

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

