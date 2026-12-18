# RealtimePublish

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

## Results

Every config but `failedresume.cfg` expects its properties to hold. `duplicate.cfg`, `detach_nack.cfg` and `presence_order.cfg` reproduce the findings below, so they fail until the spec is fixed. `baseline.cfg`, `noqueue.cfg` and `presence_order_front.cfg` fail too, on the `detach_nack` finding. `failedresume.cfg` expects `NoDuplicateApply` to fail, because the spec accepts duplicates after a failed resume (RTN15c7).

| Config | What it checks | Result | Distinct states |
|---|---|---|---|
| `baseline.cfg` | every fault | **fails `RejectedImpliesNotApplied`**: the `detach_nack` finding | |
| `messages.cfg` | `channel.publish` only, resume always succeeds | passes, including `NoDuplicateApply` and liveness | 39,687 |
| `noqueue.cfg` | `queueMessages: false`, every fault | **fails `RejectedImpliesNotApplied`**: the `detach_nack` finding | |
| `duplicate.cfg` | presence, resume always succeeds | **fails `NoDuplicateApply`** (8-state trace) | |
| `detach_nack.cfg` | as above, plus a server DETACHED | **fails `RejectedImpliesNotApplied`** (11-state trace) | |
| `presence_order.cfg` | `PresenceOrder` only, with two presence operations and a server DETACHED, moved presence at the back | **fails `PresenceOrder`** (11-state trace) | |
| `presence_order_front.cfg` | every property, moved presence at the front | **fails `RejectedImpliesNotApplied`**: the `detach_nack` finding | |
| `failedresume.cfg` | a failed resume | fails `NoDuplicateApply`: what the spec intends (RTN15c7) | |

`baseline.cfg` and `noqueue.cfg` don't check `NoDuplicateApply`, because they allow failed resumes, after which the spec accepts duplicates. `presence_order.cfg` checks only `PresenceOrder`, so it reproduces its own finding rather than stopping at the `detach_nack` one.

What held up: msgSerial assignment, the server's monotonic check, ACK and NACK matching, publish ordering, the RTN7e failure paths, `close()` and liveness. These all hold in `messages.cfg`, which has no presence and every fault but a failed resume. They also held across every fault but a server DETACHED, over 147,443 distinct states, in an earlier run of `baseline.cfg`.

## Finding: RTL3d2 can make the server apply an in-flight presence operation twice

`duplicate.cfg` fails `NoDuplicateApply` in 8 states:

1. The channel is attached and the client calls `presence.update(x)`, sent with msgSerial 0.
2. The server applies it and sends an ACK.
3. The transport drops before the ACK arrives. The message goes back on the connection-wide queue, with msgSerial 0 (RTN19a1).
4. The client reconnects and the resume succeeds. RTL3d2 moves the presence message to the channel-level queue, which drops its msgSerial.
5. The channel re-attaches and sends the message again, with msgSerial 1.
6. The server cannot recognise it as a resend, so it applies the operation again. Presence subscribers see the update twice.

This is a conflict between two spec points. RTN19a2 says a resent message must keep its msgSerial so that Ably can dedup it. RTL3d2 says queued presence must move to the channel-level queue, and in-flight messages reach that queue via RTN19a1.

The fix needs a server-side or spec decision. One option is for the server to accept presence on a resumed connection before the re-ATTACH. Another is to keep the operation's identity when it moves to the channel queue, so the server can dedup it.

User impact is likely to be small. For `enter`, RTP17i already re-enters members on re-attach, so the duplicate is mostly masked. For `update` with data, subscribers receive a duplicate `update` event.

## Finding: the RTL3d2 resend can also be NACKed after it was applied

This has the same root cause. If the server detaches the channel (RTL13a) before the resend arrives, the server NACKs the resend with 90001. The user is told the operation failed, but the first send took effect.

`detach_nack.cfg` fails `RejectedImpliesNotApplied` in 11 states:

1. `presence.update(A)` is applied, and its ACK is lost in a transport drop.
2. The client resumes, and RTL3d2 moves A to the channel-level queue.
3. On ATTACHED, A is sent again with msgSerial 1.
4. The server detaches the channel before msgSerial 1 arrives, so it NACKs the resend with 90001.

Any fix that keeps the operation's identity across the move would fix both symptoms.

## Finding: RTL3d2 can reorder presence operations

If RTL3d2 appends the moved presence to the channel-level queue, it goes behind presence the user issued later while the channel was ATTACHING.

`presence_order.cfg` fails `PresenceOrder` in 11 states:

1. `presence.update(A)` is sent while the channel is attached.
2. The server detaches the channel (RTL13a) before A arrives. The client processes DETACHED and re-attaches.
3. The transport drops with A unacknowledged. A is requeued on the connection-wide queue (RTN19a1).
4. The user calls `presence.update(B)`. The channel is ATTACHING, so B waits on the channel-level queue (RTP16b).
5. The resume succeeds. RTL3d2 moves A to the channel-level queue after B.
6. On ATTACHED, the client sends B, then A. The member's presence data ends as A.

Putting the moved messages at the front fixes it: `presence_order_front.cfg` passed, including liveness, over 135,818 distinct states before it checked `RejectedImpliesNotApplied`. RTL3d2 should say so. This needs a server-initiated DETACHED and a transport loss while presence is in flight, so it is rare.

## Also observed

If the server NACKs a message transiently (for example on a rate limit) and the NACK is lost in a transport drop, RTN19a resends it. It can then be accepted after messages published later, which breaks `MessageOrder`. The configs make server rejection deterministic, so this case does not hide others.

## Limits

- One channel, and one ProtocolMessage per operation: no batching of presence.
- No RTP17i re-entry, recovery (RTN16), transport fallback or `detach()`.
- The server is assumed to dedup a resent PRESENCE by message id, as it does for MESSAGE.
- Ably's server writes CLOSED as soon as it reads CLOSE, without first sending ACKs it still owes. The model's server answers every message before the CLOSE, so it does not cover a publish still in progress on the server when the connection closes.
