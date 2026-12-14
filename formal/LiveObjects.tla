------------------------------ MODULE LiveObjects ------------------------------
(***************************************************************************)
(* The LiveObjects objects sync and apply-on-ACK path, for one counter.    *)
(* Spec points are from specifications/objects-features.md.                *)
(*                                                                         *)
(* A counter is the strictest object to model: COUNTER_INC is not          *)
(* idempotent, so applying an op twice or not at all shows up directly.    *)
(* The model tracks how many times the client has applied each op, not    *)
(* the counter's value.                                                    *)
(*                                                                         *)
(* What is modelled:                                                       *)
(*   - this client's increments, published with publishAndApply (RTO20),   *)
(*     and other clients' increments, from another site or the same one;   *)
(*   - the channel stream: live OBJECT messages, OBJECT_SYNC sequences of  *)
(*     one or two messages, and ATTACHED (RTO4, RTO5, RTO8);               *)
(*   - ACKs, which can overtake or trail the op's echo on the stream: the  *)
(*     spec does not order them;                                           *)
(*   - siteTimeserials (RTLO4a, RTLC7b/c), appliedOnAckSerials (RTO7b,     *)
(*     RTO9a3, RTO9a2a4, RTO5c9) and the sync buffer (RTO7a, RTO8a,        *)
(*     RTO4d, RTO5c6);                                                     *)
(*   - in-place ATTACHED from the server, with the stream either           *)
(*     continuing (the server does this when it has lost its own state    *)
(*     for the channel but kept the stream) or restarting;                  *)
(*   - the user detaching and reattaching (RTO27a, RTO20e1).               *)
(*                                                                         *)
(* Server contract assumed (RTO7, and the server's object state, which is  *)
(* built "up until the attach point"): a sync that follows an ATTACHED     *)
(* covers at least every op up to the attach point. A server-initiated     *)
(* resync covers at least every op already delivered on the stream. Any   *)
(* op after that may or may not be in the snapshot.                        *)
(*                                                                         *)
(* Not modelled: maps, tombstones and GC, object creation, partial object  *)
(* state, connection loss (see RealtimePublish.tla), HAS_OBJECTS = 0.      *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    LocalOps,           \* increments this client publishes with publishAndApply
    RemoteOps,          \* increments other clients publish
    RemoteSite,         \* site of the other clients: "A" (this client's) or "B"
    MaxResyncs,         \* optional OBJECT_SYNC sequences: restarts and server resyncs
    MaxReattach,        \* in-place ATTACHED messages from the server
    MaxDetach,          \* user detach()/attach() cycles
    \* Proposed spec changes:
    ClearAckSerialsFirst,      \* RTO5c9 before RTO5c6, not after
    FailWaitIfAlreadyDetached  \* RTO20e1 also while already DETACHED

Ops   == LocalOps \cup RemoteOps
Sites == {"A", RemoteSite}
SiteOf(o) == IF o \in LocalOps THEN "A" ELSE RemoteSite
None  == -1
NoOp  == "none"

VARIABLES
    \* server
    log,         \* ops in the order the channel accepted them; serial = position
    delivered,   \* ops of log already put on the current attachment's stream
    srvAtt,      \* server considers the channel attached
    syncDue,     \* an ATTACHED was sent and its OBJECT_SYNC has not started yet
    syncLo,      \* lowest snapshot point the current sync may use
    srvSeq,      \* open (multi-message) sync sequence id, or 0
    seqs,        \* sync sequence ids used so far
    resyncs, reattaches, detaches,
    acks,        \* ACKs in flight
    down,        \* channel stream, in order
    \* client
    ch,          \* channel state: "attaching" | "attached" | "detached"
    sstate,      \* RTO17 sync state
    data,        \* [Ops -> Nat]: times the client's counter has applied each op
    siteSer,     \* RTLO3b siteTimeserials of the counter
    buf,         \* RTO7a bufferedObjectOperations
    pool,        \* RTO5f SyncObjectsPool: snapshot point received, or None
    curSeq,      \* RTO5a current sync sequence id, or 0
    ackSet,      \* RTO7b appliedOnAckSerials
    waiting,     \* ACKed ops whose publishAndApply has not finished
    failed,      \* ops whose publishAndApply rejected with 92008 (RTO20e1)
    published,
    cleared      \* RTO27a cleared the data and no sync has replaced it since

vars == <<log, delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs, reattaches,
          detaches, acks, down, ch, sstate, data, siteSer, buf, pool, curSeq, ackSet,
          waiting, failed, published, cleared>>

Range(s) == {s[i] : i \in DOMAIN s}
Pos(o)   == CHOOSE i \in DOMAIN log : log[i] = o
Max(S)   == CHOOSE x \in S : \A y \in S : x >= y
Msg(t, o, seq, snap, last) == [t |-> t, o |-> o, seq |-> seq, snap |-> snap, last |-> last]
Zero     == [o \in Ops |-> 0]

\* The counter's state in a snapshot taken after the first P ops (RTLC6).
SnapData(P)  == [o \in Ops |-> IF \E i \in 1..P : log[i] = o THEN 1 ELSE 0]
SnapSites(P) == [s \in Sites |-> Max({0} \cup {i \in 1..P : SiteOf(log[i]) = s})]

\* RTO9 with source CHANNEL, on st = [data, siteSer, ackSet].
ApplyCh(st, o) ==
    IF o \in st.ackSet                                   \* RTO9a3
    THEN [st EXCEPT !.ackSet = @ \ {o}]
    ELSE IF Pos(o) > st.siteSer[SiteOf(o)]               \* RTLO4a, RTLC7b
         THEN [st EXCEPT !.siteSer[SiteOf(o)] = Pos(o),  \* RTLC7c
                         !.data[o] = @ + 1]              \* RTLC9
         ELSE st

RECURSIVE ApplyAll(_, _)
ApplyAll(st, s) == IF s = <<>> THEN st ELSE ApplyAll(ApplyCh(st, Head(s)), Tail(s))

Init ==
    /\ log = <<>>  /\ delivered = 0  /\ srvAtt = TRUE
    /\ syncDue = TRUE  /\ syncLo = 0  /\ srvSeq = 0  /\ seqs = 0
    /\ resyncs = 0  /\ reattaches = 0  /\ detaches = 0
    /\ acks = {}
    /\ down = <<Msg("attached", NoOp, 0, None, FALSE)>>
    /\ ch = "attaching"  /\ sstate = "initialized"
    /\ data = Zero  /\ siteSer = [s \in Sites |-> 0]
    /\ buf = <<>>  /\ pool = None  /\ curSeq = 0  /\ ackSet = {}
    /\ waiting = {}  /\ failed = {}  /\ published = {}  /\ cleared = FALSE

ClientVars == <<ch, sstate, data, siteSer, buf, pool, curSeq, ackSet, waiting, failed,
                published, cleared>>
ServerVars == <<log, delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs,
                reattaches, detaches, acks, down>>

----------------------------------------------------------------------------
(* Server *)

RemotePublish(o) ==
    /\ o \in RemoteOps \ Range(log)
    /\ log' = Append(log, o)
    /\ UNCHANGED <<delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs,
                   reattaches, detaches, acks, down>>
    /\ UNCHANGED ClientVars

\* increment(): the write API preconditions (RTO26) hold, publish (RTO15)
\* reaches the server, and the server ACKs it with the op's serial.
LocalPublish(o) ==
    /\ o \in LocalOps \ published
    /\ ch = "attached"
    /\ log' = Append(log, o)
    /\ acks' = acks \cup {o}
    /\ published' = published \cup {o}
    /\ UNCHANGED <<delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs,
                   reattaches, detaches, down>>
    /\ UNCHANGED <<ch, sstate, data, siteSer, buf, pool, curSeq, ackSet, waiting,
                   failed, cleared>>

Deliver ==
    /\ srvAtt /\ delivered < Len(log)
    /\ down' = Append(down, Msg("op", log[delivered + 1], 0, None, FALSE))
    /\ delivered' = delivered + 1
    /\ UNCHANGED <<log, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs, reattaches,
                   detaches, acks>>
    /\ UNCHANGED ClientVars

\* Start an OBJECT_SYNC sequence with a snapshot after the first P ops, in one
\* message or the first of two. Required after an ATTACHED (syncDue); optional
\* otherwise (RTO5: restart a sequence, or resync at any time).
SyncBegin(P, single) ==
    /\ srvAtt
    /\ \/ syncDue
       \/ ~syncDue /\ resyncs < MaxResyncs
    /\ LET lo == IF syncDue \/ srvSeq # 0 THEN syncLo ELSE delivered
       IN /\ P \in lo..Len(log)
          /\ syncLo' = lo
    /\ resyncs' = IF syncDue THEN resyncs ELSE resyncs + 1
    /\ seqs' = seqs + 1
    /\ srvSeq' = IF single THEN 0 ELSE seqs + 1
    /\ syncDue' = FALSE
    /\ down' = Append(down, Msg("sync", NoOp, seqs + 1, P, single))
    /\ UNCHANGED <<log, delivered, srvAtt, reattaches, detaches, acks>>
    /\ UNCHANGED ClientVars

DueSync == syncDue /\ \E P \in 0..Len(log), single \in BOOLEAN : SyncBegin(P, single)

SyncEnd ==
    /\ srvAtt /\ srvSeq # 0
    /\ down' = Append(down, Msg("sync", NoOp, srvSeq, None, TRUE))
    /\ srvSeq' = 0
    /\ UNCHANGED <<log, delivered, srvAtt, syncDue, syncLo, seqs, resyncs, reattaches,
                   detaches, acks>>
    /\ UNCHANGED ClientVars

\* In-place ATTACHED while attached. With resumed, the stream carries on from
\* where it was (the server sends ATTACHED with the stream's channelSerial);
\* without, it restarts after every op so far.
ServerReattach(resumed) ==
    /\ srvAtt /\ reattaches < MaxReattach
    /\ LET d == IF resumed THEN delivered ELSE Len(log)
       IN /\ delivered' = d
          /\ syncLo' = d
    /\ syncDue' = TRUE
    /\ srvSeq' = 0
    /\ reattaches' = reattaches + 1
    /\ down' = Append(down, Msg("attached", NoOp, 0, None, FALSE))
    /\ UNCHANGED <<log, srvAtt, seqs, resyncs, detaches, acks>>
    /\ UNCHANGED ClientVars

----------------------------------------------------------------------------
(* User *)

\* channel.detach(), taken as atomic: the server stops the stream, but
\* messages already in flight still arrive (RTO8 does not check the channel
\* state).
ClientDetach ==
    /\ ch = "attached" /\ detaches < MaxDetach
    /\ ch' = "detached"
    /\ data' = Zero                               \* RTO27a1: siteTimeserials kept
    /\ pool' = None                               \* RTO27a2
    /\ cleared' = TRUE
    \* RTO20e1: a publishAndApply parked waiting for SYNCED fails. One that
    \* found SYNCED goes on to apply (taken as atomic).
    /\ failed' = IF sstate # "synced" THEN failed \cup waiting ELSE failed
    /\ waiting' = IF sstate # "synced" THEN {} ELSE waiting
    /\ srvAtt' = FALSE /\ syncDue' = FALSE /\ srvSeq' = 0
    /\ detaches' = detaches + 1
    /\ UNCHANGED <<log, delivered, syncLo, seqs, resyncs, reattaches, acks, down>>
    /\ UNCHANGED <<sstate, siteSer, buf, curSeq, ackSet, published>>

ClientAttach ==
    /\ ch = "detached"
    /\ ch' = "attaching"
    /\ srvAtt' = TRUE
    /\ delivered' = Len(log) /\ syncLo' = Len(log) /\ syncDue' = TRUE
    /\ down' = Append(down, Msg("attached", NoOp, 0, None, FALSE))
    /\ UNCHANGED <<log, srvSeq, seqs, resyncs, reattaches, detaches, acks>>
    /\ UNCHANGED <<sstate, data, siteSer, buf, pool, curSeq, ackSet, waiting, failed,
                   published, cleared>>

----------------------------------------------------------------------------
(* Client *)

\* RTO20b: publish resolves. RTO20e: if not SYNCED, wait for SYNCED. The op
\* stays in waiting until ApplyLocal or a failure takes it out.
RecvAck(o) ==
    /\ o \in acks
    /\ acks' = acks \ {o}
    /\ waiting' = waiting \cup {o}
    /\ UNCHANGED <<log, delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs,
                   reattaches, detaches, down>>
    /\ UNCHANGED <<ch, sstate, data, siteSer, buf, pool, curSeq, ackSet, failed,
                   published, cleared>>

\* Proposed change to RTO20e1: a publishAndApply waiting for SYNCED also fails
\* while the channel is DETACHED, not only when it enters DETACHED during the
\* wait. The spec as written never fails a wait that starts, or restarts,
\* after the channel is already DETACHED.
FailParked(o) ==
    /\ FailWaitIfAlreadyDetached
    /\ o \in waiting /\ sstate # "synced" /\ ch = "detached"
    /\ waiting' = waiting \ {o}
    /\ failed' = failed \cup {o}
    /\ UNCHANGED ServerVars
    /\ UNCHANGED <<ch, sstate, data, siteSer, buf, pool, curSeq, ackSet, published, cleared>>

\* RTO20f: apply the synthetic message with source LOCAL. RTLC7c: LOCAL does
\* not update siteTimeserials. RTO9a2a4: record the serial if applied.
ApplyLocal(o) ==
    /\ o \in waiting /\ sstate = "synced"
    /\ waiting' = waiting \ {o}
    /\ IF Pos(o) > siteSer[SiteOf(o)]
       THEN data' = [data EXCEPT ![o] = @ + 1] /\ ackSet' = ackSet \cup {o}
       ELSE UNCHANGED <<data, ackSet>>
    /\ UNCHANGED ServerVars
    /\ UNCHANGED <<ch, sstate, siteSer, buf, pool, curSeq, failed, published, cleared>>

\* RTO5c, with P the snapshot point in the SyncObjectsPool.
EndSync(P) ==
    LET st0 == [data    |-> IF P # None THEN SnapData(P) ELSE Zero,      \* RTO5c1 / RTO5c2
                siteSer |-> IF P # None THEN SnapSites(P) ELSE [s \in Sites |-> 0],
                ackSet  |-> IF ClearAckSerialsFirst THEN {} ELSE ackSet]
        st1 == ApplyAll(st0, buf)                                       \* RTO5c6
    IN /\ data' = st1.data
       /\ siteSer' = st1.siteSer
       /\ ackSet' = {}                                                  \* RTO5c9
       /\ buf' = <<>>  /\ pool' = None  /\ curSeq' = 0                 \* RTO5c5, c4, c3
       /\ sstate' = "synced"                                            \* RTO5c8
       /\ cleared' = FALSE

RecvOp(m) ==
    /\ IF sstate # "synced"
       THEN /\ buf' = Append(buf, m.o)                                  \* RTO8a
            /\ UNCHANGED <<data, siteSer, ackSet>>
       ELSE LET st == ApplyCh([data |-> data, siteSer |-> siteSer,
                               ackSet |-> ackSet], m.o)                 \* RTO8b
            IN /\ data' = st.data /\ siteSer' = st.siteSer /\ ackSet' = st.ackSet
               /\ UNCHANGED buf
    /\ UNCHANGED <<ch, sstate, pool, curSeq, cleared>>

\* RTO4 applies to every ATTACHED, including one received while DETACHED.
RecvAttached(m) ==
    /\ ch' = IF ch = "detached" THEN "detached" ELSE "attached"         \* RTL5k
    /\ sstate' = "syncing"                                               \* RTO4c
    /\ buf' = <<>>                                                       \* RTO4d
    /\ pool' = None /\ curSeq' = 0
    /\ UNCHANGED <<data, siteSer, ackSet, cleared>>

RecvSync(m) ==
    LET p1 == IF m.seq # curSeq THEN None ELSE pool                     \* RTO5a2a
        p2 == IF m.snap # None THEN m.snap ELSE p1                      \* RTO5f
    IN IF m.last
       THEN EndSync(p2) /\ UNCHANGED ch                                 \* RTO5a4
       ELSE /\ sstate' = "syncing"                                      \* RTO5e
            /\ pool' = p2 /\ curSeq' = m.seq
            /\ UNCHANGED <<ch, data, siteSer, buf, ackSet, cleared>>

RecvMsg ==
    /\ down # <<>>
    /\ down' = Tail(down)
    /\ LET m == Head(down) IN
       CASE m.t = "op"       -> RecvOp(m)
         [] m.t = "attached" -> RecvAttached(m)
         [] m.t = "sync"     -> RecvSync(m)
    /\ UNCHANGED <<log, delivered, srvAtt, syncDue, syncLo, srvSeq, seqs, resyncs,
                   reattaches, detaches, acks>>
    /\ UNCHANGED <<waiting, failed, published>>

----------------------------------------------------------------------------

Next ==
    \/ \E o \in Ops : RemotePublish(o) \/ LocalPublish(o) \/ RecvAck(o) \/ ApplyLocal(o)
                    \/ FailParked(o)
    \/ Deliver \/ SyncEnd \/ RecvMsg
    \/ \E P \in 0..Len(log), single \in BOOLEAN : SyncBegin(P, single)
    \/ \E resumed \in BOOLEAN : ServerReattach(resumed)
    \/ ClientDetach \/ ClientAttach

\* The server and the client keep going; the user may stay detached.
Fairness ==
    /\ WF_vars(RecvMsg) /\ WF_vars(Deliver) /\ WF_vars(SyncEnd) /\ WF_vars(DueSync)
    /\ \A o \in Ops : WF_vars(RecvAck(o)) /\ WF_vars(ApplyLocal(o)) /\ WF_vars(FailParked(o))

Spec == Init /\ [][Next]_vars /\ Fairness

----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ ch \in {"attaching", "attached", "detached"}
    /\ sstate \in {"initialized", "syncing", "synced"}
    /\ data \in [Ops -> 0..3]
    /\ waiting \subseteq LocalOps /\ failed \subseteq LocalOps

\* COUNTER_INC is never applied twice.
NoDoubleApply == \A o \in Ops : data[o] <= 1

\* Once everything has been delivered and the channel is attached and
\* synced, the client's counter holds every op exactly once.
Quiescent ==
    /\ down = <<>> /\ acks = {} /\ waiting = {}
    /\ ch = "attached" /\ sstate = "synced"
    /\ srvAtt /\ ~syncDue /\ srvSeq = 0 /\ delivered = Len(log)
Converges == Quiescent => \A o \in Ops : data[o] = IF o \in Range(log) THEN 1 ELSE 0

\* RTO27a clears the data but leaves the sync state SYNCED, so reads while
\* the channel reattaches see an empty counter. Expected to fail: it shows
\* the window, not a convergence bug.
ReadsNotCleared == (sstate = "synced" /\ ch \in {"attaching", "attached"}) => ~cleared

\* Every increment() that has been ACKed eventually settles.
PublishSettles == \A o \in LocalOps : (o \in waiting) ~> (o \notin waiting)

=============================================================================
