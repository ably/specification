# PresenceSync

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

## Results

Every config expects its properties to hold. `rtp19_literal.cfg`, `late_start.cfg`, `ghost.cfg` and `leave_lost.cfg` reproduce the findings below, so they fail until the spec is fixed.

| Config | Changes | Result | Distinct states |
|---|---|---|---|
| `rtp19_literal.cfg` | all but `Rtp19Seen` | **fails `Converges`** (9-state trace) | |
| `late_start.cfg` | all but `SyncFromAttached` | **fails `Converges`** (7-state trace) | |
| `ghost.cfg` | all but `AbsentForUnknown` | **fails `Converges`** (8-state trace) | |
| `leave_lost.cfg` | all but `LeaveFix` | **fails `ViewMatches`** (9-state trace) | |
| `fixed.cfg` | all four | passes | 183,657 |

The configs use two members. `fixed.cfg` allows four presence changes and two reattachments, and the rest allow three and one.

## Finding: a member who enters as the client attaches can be dropped

`late_start.cfg` fails `Converges` in 7 states:

1. The client attaches to a channel that has had presence before, so ATTACHED has `HAS_PRESENCE` and the sync's snapshot is empty.
2. A member enters after the snapshot was read. The live ENTER arrives before the SYNC page, and is added to the set.
3. The empty SYNC page arrives. Under RTP18a, the sync starts here, so RTP19 counts the new member as residual, removes it and emits LEAVE.

The member is present on the server but missing from the client until the next sync. The fix is for ATTACHED with `HAS_PRESENCE` to start the sync. Then the live ENTER arrives during the sync and takes the member out of the residual set.

## Finding: a member who leaves as the client attaches can become a ghost

`ghost.cfg` fails `Converges` in 8 states:

1. A member is present when the snapshot is read, and leaves straight after.
2. The live LEAVE arrives before the snapshot's PRESENT. RTP2h discards a LEAVE for a member not in the set.
3. The stale PRESENT then adds the member, and it stays in the set after it has left.

This happens whether the sync started on ATTACHED or not. The fix is to store such a LEAVE as ABSENT during a sync, so the newness check rejects the stale PRESENT.

## Finding: RTP19 read literally drops members that did not change

`rtp19_literal.cfg` fails `Converges` in 9 states. A resync's page carries the same entry the set already has. That entry is not newer, so the sync has not "added or updated" the member, and RTP19 removes it with a LEAVE. Read this way, every member that did not change during a reattach would be removed, which contradicts RTP5f's test description. The fix is to word RTP19 as "members not seen during the sync".

## Finding: the spec never emits LEAVE for a member a sync added

`leave_lost.cfg` fails `ViewMatches` in 9 states:

1. A member is added during a sync, which emits its ENTER or PRESENT.
2. The member leaves before the sync ends. RTP2h2 stores the LEAVE as ABSENT without emitting it.
3. The member was not present when the sync started, so it isn't residual, and RTP19 doesn't emit a LEAVE either.

Subscribers are never told it left. `LeaveFix` fixes this: emit the LEAVE once when it arrives, and take the member out of the residual set.

## Found while reading, not modelled

- RTP18b ends a sync by its cursor, not its contents, but does not say what to do with a SYNC that has no `presence` field. The server always sends `presence: []` for an empty sync, so this doesn't happen today.

## Limits

- Other clients' members only: no RTP17 re-entry, no synthesized leaves (RTP2b1), and no DETACHED or FAILED (RTP5a).
- Each SYNC page carries one member, and the server cancels an unfinished sync when it reattaches.
- The SYNC a client sends to resume a sync (RTL4c) is not modelled.
