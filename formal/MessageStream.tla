--------------------------- MODULE MessageStream ---------------------------
(***************************************************************************)
(* A MessageStream (RTL34, RTL35, RTMS1 to RTMS18) writing appends,        *)
(* updates, a delete and ephemeral writes to one message, and repairing   *)
(* the message when a write fails.                                         *)
(*                                                                         *)
(* The client follows the MessageStream clauses of features.md, and each  *)
(* action cites the clauses it follows. The server follows RTMS2: a write *)
(* whose version.sequence is one more than the stored one applies; one    *)
(* not more than it is acknowledged without applying; one further ahead   *)
(* is refused with 40901, which may report the stored sequence; a write   *)
(* with no sequence applies whatever the stored one is.                   *)
(*                                                                         *)
(* Faults, bounded by MaxFaults:                                           *)
(*  - Ably NACKs a write without reporting a sequence (a timeout, a rate  *)
(*    limit, or the connection failing with the write in flight). With   *)
(*    LateApply, such a write may still apply later, at any moment, under *)
(*    the RTMS2 rules (RTMS2g: "Ably may NACK a write that timed out, and *)
(*    then apply it").                                                     *)
(*  - with Reorder, Ably processes a write ahead of the one sent before   *)
(*    it, and still sends their outcomes in the order they were sent. Ably *)
(*    gives up publish order on a channel with a before-publish rule.      *)
(*  - Ably applies a write but its ACK is lost, so the write is resent    *)
(*    after a resume (RTN19a) and Ably sees it twice.                      *)
(*                                                                         *)
(* Simplifications:                                                        *)
(*  - the message's data is a sequence of tokens, so an append            *)
(*    concatenates; name and extras are left out, and a patch behaves as  *)
(*    an update would for the properties checked;                          *)
(*  - writes come from a fixed script, made in order at any moment;        *)
(*  - flush and close are not actions: flush resolves once _confirmedCount_ *)
(*    reaches its target (RTMS16c), so the properties are stated over      *)
(*    _confirmedCount_, and close is the end of the script;                *)
(*  - outcomes arrive in the order the writes were sent, so RTMS12a's     *)
(*    buffering of out-of-order outcomes is not needed;                    *)
(*  - argument checks, encoding and cipher checks (RTMS6b3) are left out. *)
(*                                                                         *)
(* With Subs > 0, subscribers read the message as AI Transport's chunk    *)
(* reader does (src/core/client/event-reader.ts in ably-ai-transport-js). *)
(* Ably delivers each write it stores, in the order it stores them, under *)
(* a version that grows with each. It delivers an append as the text it   *)
(* adds, or, at any time, as the whole message at that version; anything *)
(* else, a repair included, as the whole message. A subscriber that joins *)
(* late may read the message from history, and its first delivery is the *)
(* whole message. The reader drops a delivery whose version is not newer *)
(* than the one it has read, and a patch to a message it does not hold.   *)
(* It hands on the text a delivery adds. A whole message whose text does  *)
(* not begin with the text it has read replaces that text with a warning, *)
(* and hands on nothing.                                                   *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    \* --- the scenario ---
    Script,          \* the writes the user makes, in order:
                     \* a sequence of [act |-> "append" | "update" | "delete",
                     \*                val |-> a token, eph |-> BOOLEAN]
    MaxFaults,       \* bound on server faults
    AllowAbort,      \* can the user call abort (RTMS18)?
    AbortSends,      \* does abort send a message (RTMS18d)? AI Transport's
                     \* writer calls abort without one
    AdoptLag,        \* how far Ably's stored sequence is ahead of the
                     \* version.sequence the stream was adopted at (RTL35e);
                     \* 0 for a stream that is up to date
    \* --- the server ---
    LateApply,       \* can a write that Ably NACKed without a sequence still apply?
    MayOmitSequence, \* can a 40901 leave out detail.sequence (RTMS2d "may")?
    Reorder,         \* can Ably process a write ahead of the one sent before it,
                     \* while still sending their outcomes in the order sent?
    \* --- proposed changes ---
    Fix,             \* "none": the spec as written;
                     \* "dupack": Ably's ACK says when a write was a duplicate
                     \*   (RTMS2c) and reports the stored sequence, and the
                     \*   stream treats a duplicate repair attempt as a 40901;
                     \* "jump": Ably applies a repair attempt or an abort whose
                     \*   sequence is more than the stored one, not only one
                     \*   more, and the stream numbers every attempt and the
                     \*   abort one more than _lastSentSequence_;
                     \* "monotonic": the stream never lowers _storedSequence_
                     \*   to a sequence that a 40901 reports
    \* --- subscribers ---
    Subs             \* how many subscribers read the message: subscriber 1
                     \* from its create, the others joining at any moment;
                     \* 0 for none

ASSUME Fix \in {"none", "dupack", "jump", "monotonic"}
ASSUME LateApply \in BOOLEAN /\ MayOmitSequence \in BOOLEAN /\ AllowAbort \in BOOLEAN
ASSUME Reorder \in BOOLEAN /\ AbortSends \in BOOLEAN /\ Subs \in Nat

MaxAttempts == 3   \* RTMS13a
None == -1         \* no sequence reported
AbortVal == "x"    \* the data of the message abort sends

VARIABLES
    \* --- client: the RTMS4 state ---
    content,      \* RTMS4a _content_ (data only): Seq of tokens
    deleted,      \* RTMS4l _deleted_
    storedSeq,    \* RTMS4b _storedSequence_
    lastSent,     \* RTMS4c _lastSentSequence_
    unknown,      \* RTMS4d _storedSequenceUnknown_
    writeCount,   \* RTMS4e _writeCount_
    confirmed,    \* RTMS4f _confirmedCount_
    pending,      \* RTMS4g _pendingWrites_: Seq of [i (index), q (sequence, 0 for none)]
    held,         \* RTMS4h _heldWrites_: Seq of indices
    repairNeeded, \* RTMS4i
    repairing,    \* RTMS4j
    stopped,      \* RTMS4o _stopError_ is present
    aborted,      \* RTMS4n
    attempts,     \* attempts made in the current repair (RTMS13a)
    attemptId,    \* id of the latest attempt
    attemptSeq,   \* its sequence
    covers,       \* the _writeCount_ it covers (RTMS13b1)
    \* --- network: one connection, in order in each direction ---
    toServer,     \* Seq of [kind |-> "w" | "r" | "a", id, q, content, del, covers]
    toClient,     \* Seq of [kind, id, res |-> "ack" | "dup" | "nack", rep]
    \* --- server ---
    srv,          \* the stored message and ghost state, see InitSrv
    limbo,        \* writes NACKed without a sequence that may still apply
    faults,
    \* --- subscribers ---
    sub           \* each subscriber's reader, see InitSub

clientVars == <<content, deleted, storedSeq, lastSent, unknown, writeCount,
                confirmed, pending, held, repairNeeded, repairing, stopped,
                aborted, attempts, attemptId, attemptSeq, covers>>
vars == <<clientVars, toServer, toClient, srv, limbo, faults, sub>>

ApplyOp(c, op) ==
    CASE op.act = "append" -> c \o <<op.val>>
      [] op.act = "update" -> <<op.val>>
      [] op.act = "delete" -> c          \* a delete keeps the content (RTMS10b)

Max(a, b) == IF a > b THEN a ELSE b

(* The _storedSequence_ to take from a 40901 that reports rep (RTMS12e, RTMS13e) *)
Reported(rep) == IF Fix = "monotonic" THEN Max(storedSeq, rep) ELSE rep

-----------------------------------------------------------------------------
(* The server (RTMS2) *)

InitSrv ==
    [S         |-> AdoptLag,  \* the stored sequence (RTMS2a)
     content   |-> <<>>,
     del       |-> FALSE,
     appliedW  |-> {},        \* ghost: writes whose effect was stored, by
                              \* themselves or in a repair that covered them
     appliedR  |-> {},        \* ghost: repair attempts that applied
     swallowed |-> FALSE,     \* ghost: an attempt was acknowledged without
                              \* ever having applied, before any abort
     abortDone |-> FALSE,     \* ghost: the abort's message applied
     \* kept only when Subs > 0:
     V         |-> 0,         \* the version of the stored message; the
                              \* create is version 0
     out       |-> <<>>]      \* the deliveries to subscribers, in order:
                              \* [v, kind |-> "patch" | "whole" | "delete",
                              \*  tail (the text an append adds),
                              \*  text (the whole message at version v)]

(* Does Ably apply m to the stored message s? (RTMS2b, RTMS2e) *)
Applies(s, m) ==
    \/ m.q = 0
    \/ m.q = s.S + 1
    \/ Fix = "jump" /\ m.kind \in {"r", "a"} /\ m.q > s.S

StoredOnly(s, m) ==
    CASE m.kind = "w" ->
            [s EXCEPT !.content  = ApplyOp(@, Script[m.id]),
                      !.del      = @ \/ Script[m.id].act = "delete",
                      !.appliedW = @ \cup {m.id}]
      [] m.kind = "r" ->
            [s EXCEPT !.content  = m.content,
                      !.del      = m.del,
                      !.appliedW = @ \cup {i \in 1..m.covers : ~Script[i].eph},
                      !.appliedR = @ \cup {m.id}]
      [] m.kind = "a" ->
            [s EXCEPT !.content = <<AbortVal>>, !.abortDone = TRUE]

Stored(s, m) ==
    LET t == StoredOnly(s, m)
        k == CASE m.kind = "w" /\ Script[m.id].act = "append" -> "patch"
               [] m.kind = "w" /\ Script[m.id].act = "delete" -> "delete"
               [] OTHER                                       -> "whole"
    IN IF Subs = 0 THEN t
       ELSE [t EXCEPT !.V   = s.V + 1,
                      !.out = Append(s.out,
                                [v    |-> s.V + 1,
                                 kind |-> k,
                                 tail |-> IF k = "patch" THEN <<Script[m.id].val>>
                                          ELSE <<>>,
                                 text |-> t.content])]

(* Ably's handling of m: the new stored message, and the outcome. track
   records a repair attempt acknowledged without having applied. *)
Process(s, m, track) ==
    IF m.kind = "w" /\ Script[m.id].eph
    THEN [srv |-> s, res |-> "ack", rep |-> None]          \* RTMS2f: not stored
    ELSE IF Applies(s, m)
    THEN [srv |-> [Stored(s, m) EXCEPT !.S = IF m.q = 0 THEN @ ELSE m.q],
          res |-> "ack", rep |-> None]
    ELSE IF m.q <= s.S                                      \* RTMS2c
    THEN [srv |-> [s EXCEPT !.swallowed =
                     @ \/ (track /\ m.kind = "r" /\ m.id \notin s.appliedR
                           /\ ~s.abortDone)],
          res |-> IF Fix = "dupack" THEN "dup" ELSE "ack",
          rep |-> IF Fix = "dupack" THEN s.S ELSE None]
    ELSE [srv |-> s, res |-> "nack", rep |-> s.S]           \* RTMS2d: 40901

-----------------------------------------------------------------------------
(* Sending *)

WriteMsg(i, q) ==
    [kind |-> "w", id |-> i, q |-> q, content |-> <<>>, del |-> FALSE, covers |-> 0]

(* RTMS11: send writes in order, numbering each that is not ephemeral from
   ls. Returns the messages, the _pendingWrites_ entries and the new
   _lastSentSequence_. *)
RECURSIVE SendSeq(_, _)
SendSeq(ids, ls) ==
    IF ids = <<>> THEN [msgs |-> <<>>, pend |-> <<>>, ls |-> ls]
    ELSE LET i    == Head(ids)
             q    == IF Script[i].eph THEN 0 ELSE ls + 1   \* RTMS11a
             rest == SendSeq(Tail(ids), IF Script[i].eph THEN ls ELSE ls + 1)
         IN [msgs |-> <<WriteMsg(i, q)>> \o rest.msgs,
             pend |-> <<[i |-> i, q |-> q]>> \o rest.pend,
             ls   |-> rest.ls]

(* RTMS13b: make repair attempt number n, given the _storedSequence_ and
   _storedSequenceUnknown_ just set. Sets every attempt variable, held,
   lastSent, toServer, repairing and repairNeeded. *)
Attempt(ss, unk, n) ==
    LET q == IF Fix = "jump" \/ unk THEN lastSent + 1 ELSE ss + 1   \* RTMS13b3
    IN /\ attempts' = n
       /\ attemptId' = attemptId + 1
       /\ attemptSeq' = q
       /\ lastSent' = q
       /\ covers' = writeCount                                    \* RTMS13b1
       /\ held' = <<>>                                            \* RTMS13b2
       /\ toServer' = Append(toServer,                            \* RTMS13b4
            [kind |-> "r", id |-> attemptId + 1, q |-> q,
             content |-> content, del |-> deleted, covers |-> writeCount])
       /\ repairNeeded' = FALSE                                   \* RTMS13a
       /\ repairing' = TRUE

(* A subscriber's reader. One that reads from the create holds the message
   at version 0, as its first delivery. *)
InitSub(fromCreate) ==
    [joined |-> fromCreate,   \* attached to the channel
     has    |-> fromCreate,   \* holds the message
     text   |-> <<>>,         \* the text it has read
     ver    |-> 0,            \* the version it has read up to
     shown  |-> <<>>,         \* the text it has handed on: what the reply shows
     pos    |-> 1,            \* the next delivery it receives
     first  |-> FALSE,        \* its next delivery is the first on its attachment
     warned |-> FALSE]        \* a whole message did not begin with its text

IsPrefix(p, t) == Len(p) <= Len(t) /\ SubSeq(t, 1, Len(p)) = p

(* The reader's handling of a whole message at version v holding t *)
ReadWhole(st, v, t) ==
    IF ~st.has
    THEN [st EXCEPT !.has = TRUE, !.text = t, !.ver = v, !.shown = t]
    ELSE IF v <= st.ver THEN st
    ELSE IF IsPrefix(st.text, t)
    THEN [st EXCEPT !.text = t, !.ver = v,
                    !.shown = @ \o SubSeq(t, Len(st.text) + 1, Len(t))]
    ELSE [st EXCEPT !.text = t, !.ver = v, !.warned = TRUE]

(* The reader's handling of a patch at version v that appends x *)
ReadPatch(st, v, x) ==
    IF ~st.has \/ v <= st.ver THEN st
    ELSE [st EXCEPT !.text = @ \o x, !.ver = v, !.shown = @ \o x]

(* RTMS14 *)
Stop ==
    /\ stopped' = TRUE
    /\ repairing' = FALSE
    /\ held' = <<>>

Init ==
    /\ content = <<>> /\ deleted = FALSE
    /\ storedSeq = 0 /\ lastSent = 0 /\ unknown = FALSE   \* RTL34e, RTL35e, RTMS4c
    /\ writeCount = 0 /\ confirmed = 0
    /\ pending = <<>> /\ held = <<>>
    /\ repairNeeded = FALSE /\ repairing = FALSE
    /\ stopped = FALSE /\ aborted = FALSE
    /\ attempts = 0 /\ attemptId = 0 /\ attemptSeq = 0 /\ covers = 0
    /\ toServer = <<>> /\ toClient = <<>>
    /\ srv = InitSrv /\ limbo = {} /\ faults = 0
    /\ sub = [r \in 1..Subs |-> InitSub(r = 1)]

-----------------------------------------------------------------------------
(* The user *)

(* RTMS6 to RTMS10: append, update or delete *)
Write ==
    /\ writeCount < Len(Script)
    /\ ~stopped /\ ~aborted /\ ~deleted                     \* RTMS6b1, RTMS6b2
    /\ LET i  == writeCount + 1
           op == Script[i]
       IN /\ writeCount' = i                                \* RTMS6d
          /\ content' = IF op.eph THEN content ELSE ApplyOp(content, op)
          /\ deleted' = (deleted \/ (~op.eph /\ op.act = "delete"))
          /\ IF repairNeeded \/ repairing                   \* RTMS6e
             THEN /\ held' = Append(held, i)
                  /\ UNCHANGED <<toServer, pending, lastSent>>
             ELSE LET r == SendSeq(<<i>>, lastSent)
                  IN /\ toServer' = toServer \o r.msgs
                     /\ pending' = pending \o r.pend
                     /\ lastSent' = r.ls
                     /\ UNCHANGED held
    /\ UNCHANGED <<storedSeq, unknown, confirmed, repairNeeded, repairing,
                   stopped, aborted, attempts, attemptId, attemptSeq, covers,
                   toClient, srv, limbo, faults>>

(* RTMS18: abort, sending a message with no sequence (RTMS18d, RTMS18f) *)
Abort ==
    /\ AllowAbort /\ ~aborted
    /\ aborted' = TRUE
    /\ held' = <<>>                                          \* RTMS18c
    /\ LET q == IF Fix = "jump" THEN lastSent + 1 ELSE 0 IN
       IF AbortSends
       THEN /\ toServer' = Append(toServer,
                 [kind |-> "a", id |-> 0, q |-> q,
                  content |-> <<>>, del |-> FALSE, covers |-> 0])
            /\ lastSent' = IF Fix = "jump" THEN q ELSE lastSent
       ELSE UNCHANGED <<toServer, lastSent>>
    /\ UNCHANGED <<content, deleted, storedSeq, unknown, writeCount,
                   confirmed, pending, repairNeeded, repairing, stopped,
                   attempts, attemptId, attemptSeq, covers, toClient, srv,
                   limbo, faults>>

-----------------------------------------------------------------------------
(* The client processes outcomes *)

(* RTMS12: the outcome of the first write in _pendingWrites_ *)
RecvWrite ==
    /\ toClient # <<>> /\ Head(toClient).kind = "w"
    /\ LET o   == Head(toClient)
           p   == Head(pending)
           eph == Script[p.i].eph
           ok  == o.res \in {"ack", "dup"}
           \* RTMS12c, RTMS12e
           ss  == IF ok /\ p.q # 0 THEN p.q
                  ELSE IF ~ok /\ ~eph /\ o.rep # None THEN Reported(o.rep)
                  ELSE storedSeq
           unk == IF ok /\ p.q # 0 THEN FALSE
                  ELSE IF ~ok /\ ~eph THEN o.rep = None
                  ELSE unknown
           rn  == repairNeeded \/ (~ok /\ ~eph)
       IN /\ toClient' = Tail(toClient)
          /\ pending' = Tail(pending)
          /\ IF stopped \/ aborted                          \* RTMS12a
             THEN UNCHANGED <<storedSeq, unknown, confirmed, repairNeeded,
                              repairing, held, lastSent, attempts, attemptId,
                              attemptSeq, covers, toServer>>
             ELSE /\ storedSeq' = ss
                  /\ unknown' = unk
                  /\ confirmed' = IF rn THEN confirmed ELSE Max(confirmed, p.i)
                  /\ IF rn /\ ~repairing /\ Len(pending) = 1  \* RTMS12g
                     THEN Attempt(ss, unk, 1)
                     ELSE /\ repairNeeded' = rn
                          /\ UNCHANGED <<repairing, held, lastSent, attempts,
                                         attemptId, attemptSeq, covers, toServer>>
    /\ UNCHANGED <<content, deleted, writeCount, stopped, aborted, srv, limbo, faults>>

(* RTMS13d to RTMS13f: the outcome of a repair attempt *)
RecvRepair ==
    /\ toClient # <<>> /\ Head(toClient).kind = "r"
    /\ LET o == Head(toClient) IN
       /\ toClient' = Tail(toClient)
       /\ IF stopped \/ aborted                              \* RTMS13f
          THEN UNCHANGED <<storedSeq, unknown, confirmed, repairNeeded,
                           repairing, held, lastSent, attempts, attemptId,
                           attemptSeq, covers, toServer, pending, stopped>>
          ELSE IF o.res = "ack"                              \* RTMS13d
          THEN LET r == SendSeq(held, attemptSeq)
               IN /\ storedSeq' = attemptSeq
                  /\ unknown' = FALSE
                  /\ repairing' = FALSE
                  /\ confirmed' = Max(confirmed, covers)
                  /\ toServer' = toServer \o r.msgs
                  /\ pending' = pending \o r.pend
                  /\ lastSent' = r.ls
                  /\ held' = <<>>
                  /\ UNCHANGED <<repairNeeded, attempts, attemptId, attemptSeq,
                                 covers, stopped>>
          ELSE IF o.rep # None /\ attempts < MaxAttempts     \* RTMS13e
          THEN /\ storedSeq' = Reported(o.rep)
               /\ unknown' = FALSE
               /\ Attempt(Reported(o.rep), FALSE, attempts + 1)
               /\ UNCHANGED <<confirmed, pending, stopped>>
          ELSE /\ Stop
               /\ UNCHANGED <<storedSeq, unknown, confirmed, repairNeeded,
                              lastSent, attempts, attemptId, attemptSeq,
                              covers, toServer, pending>>
    /\ UNCHANGED <<content, deleted, writeCount, aborted, srv, limbo, faults>>

(* RTMS18d: the outcome of the abort's message is not waited for *)
RecvAbort ==
    /\ toClient # <<>> /\ Head(toClient).kind = "a"
    /\ toClient' = Tail(toClient)
    /\ UNCHANGED <<clientVars, toServer, srv, limbo, faults>>

-----------------------------------------------------------------------------
(* The server *)

ServerProcess ==
    /\ toServer # <<>>
    /\ LET m == Head(toServer)
           r == Process(srv, m, TRUE)
       IN /\ toServer' = Tail(toServer)
          /\ srv' = r.srv
          /\ \E rep \in IF r.res = "nack" /\ MayOmitSequence
                        THEN {r.rep, None} ELSE {r.rep}:
                toClient' = Append(toClient,
                              [kind |-> m.kind, id |-> m.id, res |-> r.res, rep |-> rep])
    /\ UNCHANGED <<clientVars, limbo, faults>>

(* Ably processes the second message ahead of the first, but sends their
   outcomes in the order they were sent. *)
ServerReorder ==
    /\ Reorder /\ Len(toServer) >= 2 /\ faults < MaxFaults
    /\ LET m1 == toServer[1]
           m2 == toServer[2]
           r2 == Process(srv, m2, TRUE)
           r1 == Process(r2.srv, m1, TRUE)
       IN /\ toServer' = SubSeq(toServer, 3, Len(toServer))
          /\ srv' = r1.srv
          /\ toClient' = toClient \o
               <<[kind |-> m1.kind, id |-> m1.id, res |-> r1.res, rep |-> r1.rep],
                 [kind |-> m2.kind, id |-> m2.id, res |-> r2.res, rep |-> r2.rep]>>
    /\ faults' = faults + 1
    /\ UNCHANGED <<clientVars, limbo>>

(* A NACK without a sequence. With LateApply the write may still apply. *)
ServerFail ==
    /\ toServer # <<>> /\ faults < MaxFaults
    /\ LET m == Head(toServer) IN
       /\ toServer' = Tail(toServer)
       /\ toClient' = Append(toClient,
                        [kind |-> m.kind, id |-> m.id, res |-> "nack", rep |-> None])
       /\ limbo' = IF LateApply THEN limbo \cup {m} ELSE limbo
    /\ faults' = faults + 1
    /\ UNCHANGED <<clientVars, srv>>

(* Ably processes a message but the ACK is lost: it is resent (RTN19a). *)
LostAck ==
    /\ toServer # <<>> /\ faults < MaxFaults
    /\ srv' = Process(srv, Head(toServer), TRUE).srv
    /\ faults' = faults + 1
    /\ UNCHANGED <<clientVars, toServer, toClient, limbo>>

(* A write NACKed earlier applies now, under the RTMS2 rules. *)
LimboApply ==
    /\ \E m \in limbo:
         /\ limbo' = limbo \ {m}
         /\ srv' = Process(srv, m, FALSE).srv
    /\ UNCHANGED <<clientVars, toServer, toClient, faults>>

-----------------------------------------------------------------------------
(* Subscribers *)

(* Subscriber r, which joined late, attaches. It may read the message from
   history first, which gives the whole message as it is now. *)
Join(r) ==
    /\ ~sub[r].joined
    /\ \E hist \in BOOLEAN:
         LET st == [sub[r] EXCEPT !.joined = TRUE, !.pos = Len(srv.out) + 1,
                                  !.first = TRUE]
         IN sub' = [sub EXCEPT ![r] = IF hist THEN ReadWhole(st, srv.V, srv.content)
                                      ELSE st]
    /\ UNCHANGED <<clientVars, toServer, toClient, srv, limbo, faults>>

(* Subscriber r receives its next delivery. Ably may send an append as the
   whole message at its version, and must on the first delivery on an
   attachment. The reader passes over a delete. *)
Deliver(r) ==
    /\ sub[r].joined /\ sub[r].pos <= Len(srv.out)
    /\ LET e  == srv.out[sub[r].pos]
           st == [sub[r] EXCEPT !.pos = @ + 1, !.first = FALSE]
       IN \E whole \in IF e.kind = "patch" /\ ~sub[r].first THEN BOOLEAN ELSE {TRUE}:
            sub' = [sub EXCEPT ![r] =
                      CASE e.kind = "delete" -> st
                        [] whole             -> ReadWhole(st, e.v, e.text)
                        [] OTHER             -> ReadPatch(st, e.v, e.tail)]
    /\ UNCHANGED <<clientVars, toServer, toClient, srv, limbo, faults>>

StreamNext ==
    \/ Write \/ Abort
    \/ RecvWrite \/ RecvRepair \/ RecvAbort
    \/ ServerProcess \/ ServerReorder \/ ServerFail \/ LostAck \/ LimboApply

Next ==
    \/ StreamNext /\ UNCHANGED sub
    \/ \E r \in 1..Subs : Join(r) \/ Deliver(r)

Fairness ==
    /\ WF_vars(ServerProcess /\ UNCHANGED sub)
    /\ WF_vars(RecvWrite /\ UNCHANGED sub)
    /\ WF_vars(RecvRepair /\ UNCHANGED sub)
    /\ WF_vars(RecvAbort /\ UNCHANGED sub)
    /\ \A r \in 1..Subs : WF_vars(Deliver(r))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
(* Scripts, selected in a config with "Script <- <name>" *)

Ap(v) == [act |-> "append", val |-> v, eph |-> FALSE]
Up(v) == [act |-> "update", val |-> v, eph |-> FALSE]
Del   == [act |-> "delete", val |-> "", eph |-> FALSE]
Eph(v) == [act |-> "append", val |-> v, eph |-> TRUE]

ThreeAppends   == <<Ap("a"), Ap("b"), Ap("a")>>
FourAppends    == <<Ap("a"), Ap("b"), Ap("a"), Ap("b")>>
WithEphemeral  == <<Ap("a"), Eph("b"), Ap("b")>>
Mixed          == <<Ap("a"), Eph("b"), Ap("b"), Up("u")>>
UpdateAppends  == <<Up("u"), Ap("a"), Ap("b")>>
UpdateDelete   == <<Ap("a"), Up("u"), Del>>

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ writeCount \in 0..Len(Script) /\ confirmed \in 0..writeCount
    /\ attempts \in 0..MaxAttempts
    /\ stopped \in BOOLEAN /\ aborted \in BOOLEAN
    /\ Len(pending) + Len(held) <= writeCount

(* RTMS3b1: once every write is confirmed (so flush or close has resolved),
   the stream's message matches the stored message, sequence included. *)
Agreement ==
    (confirmed = writeCount /\ ~stopped /\ ~aborted) =>
        /\ srv.content = content
        /\ srv.del = deleted
        /\ srv.S = storedSeq

(* RTMS15a: a confirmed write that is not ephemeral has applied, by itself
   or as part of a repair. *)
ConfirmedApplied ==
    \A i \in 1..confirmed : ~Script[i].eph => i \in srv.appliedW

(* RTMS13g: "Ably does not acknowledge the attempt without applying it". *)
NoSwallowedRepair == ~srv.swallowed

(* RTMS13g: "the last write sent, which the stored sequence number cannot
   exceed". *)
LastSentBound == srv.S <= lastSent

(* RTMS13e allows 3 attempts, but under RTMS2 only the first can be refused
   with 40901: a later attempt is numbered from a stored sequence that Ably
   reported, which can only have grown since, so it applies or is a
   duplicate. *)
AtMostTwoAttempts == attempts <= 2

(* RTMS18f: once the abort's message applies, the message keeps it. *)
AbortWins == srv.abortDone => srv.content = <<AbortVal>>

(* Every write is eventually confirmed, unless the stream stops or aborts:
   flush and close do not hang (RTMS16c). *)
Settles ==
    \A n \in 1..Len(Script) :
        (writeCount >= n) ~> (confirmed >= n \/ stopped \/ aborted)

(* A subscriber that holds the message and has received every delivery. *)
CaughtUp(r) == sub[r].has /\ sub[r].pos > Len(srv.out)

(* The chunk reader's assumption: "the text a repair carries always begins
   with the text delivered before it". *)
RepairExtends == \A r \in 1..Subs : ~sub[r].warned

(* A subscriber that has caught up shows the stored message. *)
ShowsStored == \A r \in 1..Subs : CaughtUp(r) => sub[r].shown = srv.content

(* Once every write is confirmed (flush or close has resolved), a subscriber
   that has caught up shows what the stream wrote. *)
ShowsWritten ==
    (confirmed = writeCount /\ ~stopped /\ ~aborted) =>
        \A r \in 1..Subs : CaughtUp(r) => sub[r].shown = content

(* Every subscriber that holds the message ends up showing the stored message. *)
SubscribersSettle ==
    \A r \in 1..Subs : <>[](sub[r].has => sub[r].shown = srv.content)
=============================================================================
