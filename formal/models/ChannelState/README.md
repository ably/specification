# ChannelState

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

## Results

Every config expects its properties to hold. `detach_offline.cfg` and `stale_detached.cfg` reproduce the findings below, so they fail until the spec is fixed. `fixed.cfg` fails too, on the `stale_detached` finding, which has no proposed fix yet.

| Config | `DetachTellsServer` | Result | Distinct states |
|---|---|---|---|
| `attach_race.cfg` | no | passes, with no faults | 34 |
| `detach_offline.cfg` | no | **fails `AgreeAtRest`** (7-state trace) | |
| `stale_detached.cfg` | yes | fails `NoSpuriousAttachFailure` (10-state trace) | |
| `fixed.cfg` | yes | **fails `NoSpuriousAttachFailure`**: the `stale_detached` finding | |

`fixed.cfg` allows five user calls, three faults, failed resumes and connection SUSPENDED.

## Finding: `detach()` while DISCONNECTED leaves the channel attached on the server

`detach_offline.cfg` fails `AgreeAtRest` in 7 states:

1. The channel is ATTACHED.
2. The transport drops, and the connection is DISCONNECTED.
3. The user calls `detach()`. RTL5l moves the channel straight to DETACHED without telling the server.
4. The connection resumes. The server still holds the attachment, and RTL3d only reattaches channels that are ATTACHING, ATTACHED or SUSPENDED, so nothing is sent for this one.

The server keeps sending messages on a channel the client has detached. The client drops them (RTL17), but they are still delivered and counted, and any presence member this connection entered stays present. This lasts until the connection closes. TLC also finds the same gap through RTL5j: a channel can be SUSPENDED while the server still holds the attachment (after an attach timeout, with the attachment kept by a resume), and `detach()` then moves it straight to DETACHED.

The fix is `DetachTellsServer`: while the server might still hold the attachment, `detach()` goes through DETACHING and sends DETACH, now or on reconnect (RTN19b). RTL5l can still go straight to DETACHED while the connection is SUSPENDED, or before it was ever CONNECTED. With the change, `AgreeAtRest` holds: `fixed.cfg` passed, including liveness, over 19,843 distinct states before it checked `NoSpuriousAttachFailure`.

## Observation: a server DETACHED can be taken as the reply to DETACH

`stale_detached.cfg` fails `NoSpuriousAttachFailure` in 10 states, with one fault:

1. The server detaches the channel (RTL13) just as the user calls `detach()`.
2. The client takes the server's DETACHED as the reply to its DETACH, and the user's next `attach()` goes ahead.
3. The real reply then arrives while ATTACHING. RTL13b treats it as a failed attach: the channel goes SUSPENDED and `attach()` rejects.

DETACHED carries no request id, so the client can't tell the two apart. This needs a server DETACHED to coincide with a user detach, and the channel recovers by itself, so it is recorded rather than proposed for a fix.

## Found while reading, not modelled

- RTL4h, deferring an `attach()` until a pending detach completes, conflicts with RTL4d, which fails the callback on the next DETACHED. The model takes the callback to belong to the deferred attach.

## Limits

- One channel. No channel ERROR (RTL14), connection CLOSED or FAILED, `setOptions` (RTL16), or decode-failure recovery (RTL18).
- Only the latest `attach()` and `detach()` results are tracked.
- Timeouts are bounded faults rather than timers, so the model does not check RTL4f's timing guarantee.
