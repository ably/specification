---------------------------- MODULE PresenceSync ----------------------------
(***************************************************************************)
(* The presence set of one attached channel: live PRESENCE messages, SYNC  *)
(* sequences (RTP18), the newness check (RTP2), ABSENT members during a    *)
(* sync (RTP2h2), residual members (RTP19), ATTACHED without HAS_PRESENCE  *)
(* (RTP19a), and the events the app's presence subscribers see.            *)
(*                                                                         *)
(* The client follows specifications/features.md. A reading of RTP19 and  *)
(* three proposed spec changes are constants, so each can be checked on   *)
(* its own. With every change FALSE, the client is the spec as written.   *)
(* A LEAVE received during a sync does not count as updating the member,  *)
(* so RTP19 can still emit its LEAVE.                                     *)
(*                                                                         *)
(* The server is modelled on how Ably's realtime service behaves today.  *)
(* ATTACHED can carry HAS_PRESENCE when no member is present: the flag    *)
(* stays set once a channel has had presence. The sync runs after         *)
(* ATTACHED: it reads the presence set at some later point and its SYNC   *)
(* pages are interleaved with live PRESENCE messages, so live messages    *)
(* newer than the snapshot can arrive before it. An empty presence set    *)
(* gives one SYNC page with `presence: []`.                               *)
(*                                                                         *)
(* Other clients' members only, keyed by memberKey. A member's messages   *)
(* are ordered by their position in the server's log, which is what the   *)
(* RTP2b2 id comparison gives for one connection. The server can start a  *)
(* new attachment in place (RTL12, or a reattach after the channel was    *)
(* SUSPENDED, RTP5f): a new ATTACHED and a new sync, with the stream      *)
(* either continuing or resuming after a gap.                             *)
(*                                                                         *)
(* Not modelled: this client's own members and RTP17 re-entry, synthesized *)
(* leaves (RTP2b1), DETACHED and FAILED (RTP5a), and the SYNC a client    *)
(* sends to resume a sync.                                                *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    Members,           \* other clients' memberKeys
    MaxEvents,         \* bound on enter/update/leave on the server
    MaxReattach,       \* bound on in-place reattachments
    \* --- a reading of the spec ---
    Rtp19Seen,         \* TRUE: a member is no longer residual once any
                       \* ENTER/UPDATE/PRESENT for it arrives during the
                       \* sync, even one the newness check discards (RTP5f's
                       \* test description implies it). FALSE: only once the
                       \* sync adds or updates it (RTP19 read literally).
    \* --- proposed spec changes (FALSE is the spec as written) ---
    LeaveFix,          \* a LEAVE during a sync for a member in the map as
                       \* PRESENT is emitted at once, and the member is no
                       \* longer residual. As written, it is stored as
                       \* ABSENT and not emitted (RTP2h2).
    SyncFromAttached,  \* ATTACHED with HAS_PRESENCE starts the sync, which
                       \* adopts the sync id of its first page. As written,
                       \* a sync starts with its first SYNC page, and a page
                       \* with a different sync id starts a new one (RTP18a).
    AbsentForUnknown   \* during a sync, a LEAVE for a member not in the map
                       \* is stored as ABSENT. As written, it is discarded
                       \* (RTP2h).

None == 0
Ser == 0..MaxEvents

VARIABLES
    \* server
    att,       \* has the server attached the channel yet?
    log,       \* sequence of [m, act, ser]: every presence change, in order
    srv,       \* [Members -> Ser]: the present entry's serial, or None
    delivered, \* how much of the log the client has been sent
    attQ,      \* a pending ATTACHED: <<>> or <<hasPresence>>
    syncDue,   \* the server will start a sync
    syncQ,     \* SYNC pages still to send: <<sid, entries, last>>
    sid,       \* the server's latest sync id
    reattaches,
    \* client
    map,       \* [Members -> [st, ser]]: st is "none", "present" or "absent"
    syncing,   \* is a sync in progress?
    curSid,    \* the sync id the client last saw, or 0
    residual,  \* members present when the sync started, not yet seen
    view,      \* the members the app has been told are present
    badLeave   \* has the app been sent LEAVE for a member it saw leave?

vars == <<att, log, srv, delivered, attQ, syncDue, syncQ, sid, reattaches,
          map, syncing, curSid, residual, view, badLeave>>

Entry == [st: {"none", "present", "absent"}, ser: Ser]
NoEntry == [st |-> "none", ser |-> 0]

TypeOK ==
    /\ srv \in [Members -> Ser] /\ delivered \in 0..Len(log)
    /\ map \in [Members -> Entry] /\ syncing \in BOOLEAN
    /\ residual \subseteq Members /\ view \subseteq Members /\ badLeave \in BOOLEAN

Present == {m \in Members : map[m].st = "present"}
SrvPresent == {m \in Members : srv[m] # None}

Init ==
    /\ att = FALSE
    /\ log = <<>> /\ srv = [m \in Members |-> None] /\ delivered = 0
    /\ attQ = <<>> /\ syncDue = FALSE /\ syncQ = <<>> /\ sid = 0
    /\ reattaches = 0
    /\ map = [m \in Members |-> NoEntry] /\ syncing = FALSE /\ curSid = 0
    /\ residual = {} /\ view = {} /\ badLeave = FALSE

-----------------------------------------------------------------------------
(* The server *)

ServerVars == <<att, log, srv, delivered, attQ, syncDue, syncQ, sid, reattaches>>
ClientVars == <<map, syncing, curSid, residual, view, badLeave>>

Change(m, act) ==
    /\ Len(log) < MaxEvents
    /\ CASE act = "enter"  -> srv[m] = None
         [] act = "update" -> srv[m] # None
         [] act = "leave"  -> srv[m] # None
    /\ LET s == Len(log) + 1 IN
         /\ log' = Append(log, [m |-> m, act |-> act, ser |-> s])
         /\ srv' = [srv EXCEPT ![m] = IF act = "leave" THEN None ELSE s]
    /\ UNCHANGED <<att, delivered, attQ, syncDue, syncQ, sid, reattaches>>
    /\ UNCHANGED ClientVars

(* HAS_PRESENCE follows MAY_HAVE_PRESENCE: set whenever a member is      *)
(* present, and possibly when none is.                                   *)
HasPresence == IF SrvPresent # {} THEN {TRUE} ELSE BOOLEAN

(* The client's ATTACH arrives: ATTACHED, then the stream from here, and   *)
(* with HAS_PRESENCE a sync.                                               *)
Attach ==
    /\ ~att /\ att' = TRUE
    /\ \E hp \in HasPresence: attQ' = <<hp>> /\ syncDue' = hp
    /\ delivered' = Len(log)
    /\ UNCHANGED <<log, srv, syncQ, sid, reattaches>> /\ UNCHANGED ClientVars

Seqs(S) == UNION {[1..n -> S] : n \in 0..Cardinality(S)}
Perms(S) == {f \in Seqs(S) : Len(f) = Cardinality(S)
                             /\ \A i, j \in 1..Len(f) : i # j => f[i] # f[j]}

(* The sync goroutine reads the presence map now: one page per member, in *)
(* any order (RTP2c), or a single empty page.                              *)
SyncBegin ==
    /\ syncDue
    /\ \E order \in Perms(SrvPresent):
         syncQ' = IF Len(order) = 0
                  THEN << <<sid + 1, {}, TRUE>> >>
                  ELSE [i \in 1..Len(order) |->
                          <<sid + 1, {<<order[i], srv[order[i]]>>}, i = Len(order)>>]
    /\ sid' = sid + 1 /\ syncDue' = FALSE
    /\ UNCHANGED <<att, log, srv, delivered, attQ, reattaches>> /\ UNCHANGED ClientVars

(* A new attachment in place: ATTACHED, then the stream from d. *)
ServerReattach ==
    /\ att /\ reattaches < MaxReattach /\ attQ = <<>>
    /\ \E d \in {delivered, Len(log)}: delivered' = d
    /\ \E hp \in HasPresence: attQ' = <<hp>> /\ syncDue' = hp
    /\ syncQ' = <<>>
    /\ reattaches' = reattaches + 1
    /\ UNCHANGED <<att, log, srv, sid>> /\ UNCHANGED ClientVars

-----------------------------------------------------------------------------
(* The client *)

Emit(m, leave) ==
    /\ view' = IF leave THEN view \ {m} ELSE view \cup {m}
    /\ badLeave' = (badLeave \/ (leave /\ m \notin view))

StartSync(mp) ==
    /\ syncing' = TRUE
    /\ residual' = {m \in Members : mp[m].st = "present"}

(* RTP2d: ENTER, UPDATE or PRESENT. *)
Put(m, s) ==
    LET e == map[m]
        newer == e.st = "none" \/ s > e.ser
    IN /\ map' = IF newer THEN [map EXCEPT ![m] = [st |-> "present", ser |-> s]] ELSE map
       /\ IF newer THEN Emit(m, FALSE) ELSE UNCHANGED <<view, badLeave>>
       /\ residual' = IF newer \/ Rtp19Seen THEN residual \ {m} ELSE residual

(* RTP2h: LEAVE. *)
Leave(m, s) ==
    LET e == map[m] IN
    IF e.st = "none"
    THEN /\ map' = IF syncing /\ AbsentForUnknown
                   THEN [map EXCEPT ![m] = [st |-> "absent", ser |-> s]] ELSE map
         /\ UNCHANGED <<view, badLeave, residual>>
    ELSE IF s <= e.ser THEN UNCHANGED <<map, view, badLeave, residual>>
    ELSE IF syncing /\ LeaveFix
    THEN /\ map' = [map EXCEPT ![m] = [st |-> "absent", ser |-> s]]
         /\ IF e.st = "present" THEN Emit(m, TRUE) ELSE UNCHANGED <<view, badLeave>>
         /\ residual' = residual \ {m}
    ELSE IF syncing
    THEN /\ map' = [map EXCEPT ![m] = [st |-> "absent", ser |-> s]]     \* RTP2h2a
         /\ UNCHANGED <<view, badLeave>>
         /\ UNCHANGED residual
    ELSE /\ map' = [map EXCEPT ![m] = NoEntry]                         \* RTP2h1
         /\ Emit(m, TRUE)
         /\ UNCHANGED residual

(* RTP2h2b, RTP19: drop ABSENT members; residual members leave. v is the *)
(* app's view before the residual LEAVEs are emitted.                      *)
EndSync(mp, res, v) ==
    /\ map' = [m \in Members |-> IF mp[m].st = "absent" \/ m \in res THEN NoEntry ELSE mp[m]]
    /\ view' = v \ res
    /\ badLeave' = (badLeave \/ (res \ v # {}))
    /\ syncing' = FALSE /\ residual' = {} /\ curSid' = 0

(* ATTACHED: RTP1, RTP19a. *)
RecvAttached ==
    /\ attQ # <<>>
    /\ attQ' = <<>>
    /\ IF Head(attQ)
       THEN IF SyncFromAttached
            THEN /\ StartSync(map) /\ UNCHANGED <<map, view, badLeave>>
                 /\ curSid' = 0
            ELSE UNCHANGED ClientVars
       ELSE /\ view' = view \ Present
            /\ badLeave' = (badLeave \/ (Present \ view # {}))
            /\ map' = [m \in Members |-> NoEntry]
            /\ syncing' = FALSE /\ residual' = {}
            /\ UNCHANGED curSid
    /\ UNCHANGED <<att, log, srv, delivered, syncDue, syncQ, sid, reattaches>>

RecvLive ==
    /\ att /\ attQ = <<>> /\ delivered < Len(log)
    /\ LET e == log[delivered + 1] IN
         IF e.act = "leave" THEN Leave(e.m, e.ser)
         ELSE Put(e.m, e.ser)
    /\ delivered' = delivered + 1
    /\ UNCHANGED <<syncing, curSid>>
    /\ UNCHANGED <<att, log, srv, attQ, syncDue, syncQ, sid, reattaches>>

(* One SYNC page (RTP18). Pages hold at most one member here. *)
RecvSync ==
    /\ att /\ attQ = <<>> /\ syncQ # <<>>
    /\ syncQ' = Tail(syncQ)
    /\ LET p == Head(syncQ)
           psid == p[1]
           entries == p[2]
           last == p[3]
           restart == \/ ~syncing
                      \/ psid # curSid /\ (~SyncFromAttached \/ curSid # 0)
           r0 == IF restart THEN {m \in Members : map[m].st = "present"} ELSE residual
       IN IF entries = {}
          THEN EndSync(map, r0, view)
          ELSE \E en \in entries:
                 LET m == en[1]
                     s == en[2]
                     e == map[m]
                     newer == e.st = "none" \/ s > e.ser
                     mp == IF newer THEN [map EXCEPT ![m] = [st |-> "present", ser |-> s]] ELSE map
                     r1 == IF newer \/ Rtp19Seen THEN r0 \ {m} ELSE r0
                 IN IF last
                    \* the PRESENT is emitted before the residual LEAVEs
                    THEN EndSync(mp, r1, IF newer THEN view \cup {m} ELSE view)
                    ELSE /\ map' = mp /\ residual' = r1 /\ syncing' = TRUE
                         /\ curSid' = psid
                         /\ IF newer THEN Emit(m, FALSE) ELSE UNCHANGED <<view, badLeave>>
    /\ UNCHANGED <<att, log, srv, delivered, attQ, syncDue, sid, reattaches>>

-----------------------------------------------------------------------------

Next ==
    \/ \E m \in Members, act \in {"enter", "update", "leave"}: Change(m, act)
    \/ Attach \/ SyncBegin \/ ServerReattach
    \/ RecvAttached \/ RecvLive \/ RecvSync

Spec == Init /\ [][Next]_vars
        /\ WF_vars(Attach) /\ WF_vars(SyncBegin) /\ WF_vars(RecvAttached) /\ WF_vars(RecvLive)
        /\ WF_vars(RecvSync)

-----------------------------------------------------------------------------
(* Properties *)

Quiet == /\ att /\ attQ = <<>> /\ ~syncDue /\ syncQ = <<>> /\ delivered = Len(log)

(* Once everything is delivered, the map holds exactly the server's set, *)
(* no sync is left open, and the app's view matches the map.             *)
Converges   == Quiet => Present = SrvPresent
SyncEnds    == Quiet => ~syncing
ViewMatches == Quiet => view = Present
NoDoubleLeave == ~badLeave
=============================================================================
