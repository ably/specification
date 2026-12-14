--------------------------- MODULE RealtimePublish ---------------------------
(***************************************************************************)
(* Realtime publishing: channel.publish and presence.enter/update over one *)
(* channel, across transport loss, resume (successful or failed),          *)
(* SUSPENDED, close() and a fatal ERROR.                                   *)
(*                                                                         *)
(* The client follows specifications/features.md, and each action cites  *)
(* the spec points it follows. close() sends CLOSE and waits for CLOSED   *)
(* (RTN12a), and channel messages are processed in the order they arrive. *)
(* Where the spec leaves a choice open, a constant selects it.            *)
(*                                                                         *)
(* The server is modelled on how Ably's realtime service behaves today: a *)
(* message whose msgSerial is not above the last one on the transport is  *)
(* dropped with no ACK or NACK, though its msgSerial is recorded; PRESENCE *)
(* with no attachment gets NACK 90001 then DETACHED; ACKs leave in arrival *)
(* order; a resent message is deduplicated by <<connectionId, msgSerial>>  *)
(* (RTN19a, the message id).                                               *)
(*                                                                         *)
(* Simplifications:                                                        *)
(*  - one channel; every user operation is its own ProtocolMessage; ACK    *)
(*    count is always 1 (server rollups are contiguous ranges, so they are *)
(*    equivalent);                                                         *)
(*  - INITIALIZED/CONNECTING behave like DISCONNECTED for queueing;        *)
(*  - an operation that the server applies, but whose ACK is lost, is      *)
(*    recognised when resent with the same msgSerial; presence is assumed *)
(*    to be deduplicated like messages;                                    *)
(*  - timers are nondeterministic actions (suspend, channel retry);        *)
(*  - no RTP17i re-entry, recovery (RTN16), fallback hosts or detach().    *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    \* --- the scenario ---
    Ops,               \* user operations
    PresenceOps,       \* the subset that are presence.enter/update
    Rejectable,        \* operations the server always NACKs (e.g. no publish capability)
    MaxDrops,          \* bound on faults: transport losses and server DETACHEDs
    AllowFailedResume, \* can a reconnect get a new connectionId (RTN15c7)?
    AllowSuspend,      \* can DISCONNECTED time out into SUSPENDED?
    AllowClose,        \* can the user call connection.close()?
    AllowFatal,        \* can the server send a fatal ERROR?
    AllowServerDetach, \* can the server detach the channel unprompted (RTL13a)?
    QueueMessages,     \* ClientOptions.queueMessages (TO3g)
    \* --- the server ---
    EarlyPresence,     \* PRESENCE before re-ATTACH on a new transport:
                       \* "accept" | "reject" (the server today: NACK 90001 + DETACHED)
    \* --- left open by the spec ---
    MovedPresence      \* RTL3d2 queues presence "at the channel level (per
                       \* RTP16b)" but not where: "back" (behind presence
                       \* already queued) | "front"

ASSUME PresenceOps \subseteq Ops /\ Rejectable \subseteq Ops
ASSUME MovedPresence \in {"back", "front"}
ASSUME EarlyPresence \in {"accept", "reject"}
ASSUME QueueMessages \in BOOLEAN

VARIABLES
    \* --- client ---
    cstate,     \* "connected" | "disconnected" | "suspended" | "closing" | "closed" | "failed"
    chstate,    \* "attached" | "attaching" | "suspended" | "detached" | "failed"
    msgSerial,  \* the next msgSerial (RTN7b)
    connQ,      \* the connection-wide queue (RTL6c2): Seq of [op, serial, attempted]
    inflight,   \* messages awaiting an ACK or NACK (RTN7a): Seq of [op, serial]
    presQ,      \* the channel-level presence queue (RTP16b): Seq of entries (no serial)
    published,  \* operations the user has issued
    pubSeq,     \* ... in the order they were issued
    results,    \* [Ops -> Seq of "ok" | "nack" | "fail" | "rej"]
    strayAck,   \* an ACK or NACK arrived with no message awaiting one
    \* --- network: the current transport, both directions lost on a drop ---
    up, down,
    \* --- server ---
    connId,      \* connectionId epoch
    seen,        \* <<connId, msgSerial>> already processed (dedup)
    lastSerial,  \* the last msgSerial on this transport, -1 on a new one
    srvAttached, \* does the server hold an attachment for this channel?
    applied,     \* [Ops -> Nat]: times each operation took effect
    applyLog,    \* operations in the order they took effect
    silentDrops, \* operations dropped for a non-monotonic msgSerial (no ACK or NACK)
    lateApply,   \* operations that took effect after their callback fired
    drops

clientVars == <<cstate, chstate, msgSerial, connQ, inflight, presQ,
                published, pubSeq, results, strayAck>>
serverVars == <<connId, seen, lastSerial, srvAttached, applied, applyLog,
                silentDrops, lateApply>>
vars == <<clientVars, up, down, serverVars, drops>>

Entry(o, s, a) == [op |-> o, serial |-> s, attempted |-> a]
OpsOf(q) == {q[i].op : i \in 1..Len(q)}
Complete(res, os, r) == [o \in Ops |-> IF o \in os THEN Append(res[o], r) ELSE res[o]]
Ack(s, ok) == [kind |-> "ack", serial |-> s, ok |-> ok]
Attach == [kind |-> "attach"]

\* RTL6c4: publishing is possible unless SUSPENDED, CLOSING, CLOSED or FAILED
Active == cstate \in {"connected", "disconnected"}

(* Send a queue of messages in order (RTN7b): a message that was already
   sent keeps its msgSerial after a successful resume (RTN19a2); any other
   takes the next one. *)
RECURSIVE Flush(_, _, _, _)
Flush(q, s, inf, u) ==
    IF q = <<>> THEN <<s, inf, u>>
    ELSE LET e   == Head(q)
             ser == IF e.attempted THEN e.serial ELSE s
         IN Flush(Tail(q), IF e.attempted THEN s ELSE s + 1,
                  Append(inf, [op |-> e.op, serial |-> ser]),
                  Append(u, [kind |-> "msg", op |-> e.op, serial |-> ser]))

(* RTL6c1/RTL6c2: send now if CONNECTED; queue on the connection-wide queue
   if DISCONNECTED and queueMessages; otherwise fail at once (RTL6c4, TO3g).
   Sets msgSerial, inflight, up, connQ, results. *)
Send(es) ==
    IF cstate = "connected" THEN
        LET f == Flush(es, msgSerial, inflight, up)
        IN /\ msgSerial' = f[1] /\ inflight' = f[2] /\ up' = f[3]
           /\ UNCHANGED <<connQ, results>>
    ELSE IF QueueMessages /\ cstate = "disconnected" THEN
        /\ connQ' = connQ \o es
        /\ UNCHANGED <<msgSerial, inflight, up, results>>
    ELSE
        /\ results' = Complete(results, OpsOf(es), "rej")
        /\ UNCHANGED <<msgSerial, inflight, up, connQ>>

Init ==
    /\ cstate = "connected"
    /\ chstate = "attached"
    /\ msgSerial = 0
    /\ connQ = <<>> /\ inflight = <<>> /\ presQ = <<>>
    /\ published = {} /\ pubSeq = <<>>
    /\ results = [o \in Ops |-> <<>>]
    /\ strayAck = FALSE
    /\ up = <<>> /\ down = <<>>
    /\ connId = 0 /\ seen = {} /\ lastSerial = -1 /\ srvAttached = TRUE
    /\ applied = [o \in Ops |-> 0] /\ applyLog = <<>>
    /\ silentDrops = {} /\ lateApply = {}
    /\ drops = 0

-----------------------------------------------------------------------------
(* User operations *)

(* channel.publish (RTL6c): fails if the connection or channel is SUSPENDED
   or FAILED (RTL6c4), else is sent or queued (RTL6c1, RTL6c2).
   presence.enter/update (RTP16): sent if the channel is ATTACHED (RTP16a);
   queued at the channel level if ATTACHING and queueMessages (RTP16b);
   otherwise fails (RTP16c). *)
Publish(o) ==
    /\ o \notin published
    /\ published' = published \cup {o}
    /\ pubSeq' = Append(pubSeq, o)
    /\ LET rejectNow ==
             \/ ~Active
             \/ o \notin PresenceOps /\ chstate \in {"suspended", "failed"}
             \/ o \in PresenceOps /\ chstate \notin {"attached", "attaching"}
             \/ o \in PresenceOps /\ chstate = "attaching" /\ ~QueueMessages
       IN IF rejectNow THEN
              /\ results' = Complete(results, {o}, "rej")
              /\ UNCHANGED <<msgSerial, inflight, up, connQ, presQ>>
          ELSE IF o \in PresenceOps /\ chstate = "attaching" THEN
              /\ presQ' = Append(presQ, Entry(o, -1, FALSE))
              /\ UNCHANGED <<msgSerial, inflight, up, connQ, results>>
          ELSE
              /\ Send(<<Entry(o, -1, FALSE)>>)
              /\ UNCHANGED presQ
    /\ UNCHANGED <<cstate, chstate, strayAck, down, serverVars, drops>>

(* connection.close() (RTN12). Queued messages fail (RTN7e), the channel
   goes DETACHED (RTL3b) and channel-queued presence fails (RTL11).
   From CONNECTED, send CLOSE, go to CLOSING and wait for CLOSED (RTN12a).
   From DISCONNECTED or SUSPENDED, go straight to CLOSED (RTN12d). *)
Close ==
    /\ AllowClose
    /\ cstate \in {"connected", "disconnected", "suspended"}
    /\ chstate' = IF chstate \in {"attaching", "attached", "suspended"} THEN "detached" ELSE chstate
    /\ connQ' = <<>>
    /\ presQ' = <<>>
    /\ IF cstate = "connected" THEN
           /\ cstate' = "closing"
           /\ up' = Append(up, [kind |-> "close"])
           /\ results' = Complete(results, OpsOf(connQ) \cup OpsOf(presQ), "fail")
           /\ UNCHANGED <<inflight, down>>
       ELSE
           /\ cstate' = "closed"
           /\ results' = Complete(results, OpsOf(connQ) \cup OpsOf(presQ), "fail")
           /\ UNCHANGED <<up, down, inflight>>
    /\ UNCHANGED <<msgSerial, published, pubSeq, strayAck, serverVars, drops>>

-----------------------------------------------------------------------------
(* Server *)

ServerRecv ==
    /\ up # <<>>
    /\ up' = Tail(up)
    /\ LET m == Head(up) IN
       CASE m.kind = "attach" ->
              /\ srvAttached' = TRUE
              /\ down' = Append(down, [kind |-> "attached"])
              /\ UNCHANGED <<lastSerial, seen, applied, applyLog, silentDrops, lateApply>>
         [] m.kind = "close" ->
              /\ down' = Append(down, [kind |-> "closed"])
              /\ UNCHANGED <<srvAttached, lastSerial, seen, applied, applyLog,
                             silentDrops, lateApply>>
         [] OTHER ->
              \* the serial is recorded even when the message is dropped
              /\ lastSerial' = m.serial
              /\ IF lastSerial # -1 /\ m.serial <= lastSerial THEN
                     \* non-monotonic: dropped, no ACK or NACK
                     /\ silentDrops' = silentDrops \cup {m.op}
                     /\ UNCHANGED <<down, srvAttached, seen, applied, applyLog, lateApply>>
                 ELSE IF m.op \in PresenceOps /\ ~srvAttached THEN
                     \* NACK 90001 "not currently attached", then DETACHED
                     /\ down' = down \o <<Ack(m.serial, FALSE), [kind |-> "detached"]>>
                     /\ UNCHANGED <<srvAttached, seen, applied, applyLog, silentDrops, lateApply>>
                 ELSE IF <<connId, m.serial>> \in seen THEN
                     /\ down' = Append(down, Ack(m.serial, TRUE))
                     /\ UNCHANGED <<srvAttached, seen, applied, applyLog, silentDrops, lateApply>>
                 ELSE IF m.op \in Rejectable THEN
                         /\ down' = Append(down, Ack(m.serial, FALSE))
                         /\ UNCHANGED <<srvAttached, seen, applied, applyLog, silentDrops, lateApply>>
                 ELSE
                         /\ seen' = seen \cup {<<connId, m.serial>>}
                         /\ applied' = [applied EXCEPT ![m.op] = @ + 1]
                         /\ applyLog' = Append(applyLog, m.op)
                         /\ lateApply' = IF results[m.op] # <<>> THEN lateApply \cup {m.op}
                                         ELSE lateApply
                         /\ down' = Append(down, Ack(m.serial, TRUE))
                         /\ UNCHANGED <<srvAttached, silentDrops>>
    /\ UNCHANGED <<clientVars, connId, drops>>

-----------------------------------------------------------------------------
(* Client receive *)

(* ACK/NACK (RTN7a, RTN7b): completes the messages up to msgSerial + count. *)
ClientAck(a) ==
    /\ IF inflight = <<>> THEN
           /\ strayAck' = TRUE
           /\ UNCHANGED <<inflight, results>>
       ELSE LET n == a.serial + 1 - Head(inflight).serial
                k == IF n <= 0 THEN 0 ELSE IF n > Len(inflight) THEN Len(inflight) ELSE n
            IN /\ inflight' = SubSeq(inflight, k + 1, Len(inflight))
               /\ results' = Complete(results, {inflight[i].op : i \in 1..k},
                                      IF a.ok THEN "ok" ELSE "nack")
               /\ UNCHANGED strayAck
    /\ UNCHANGED <<cstate, chstate, msgSerial, connQ, presQ, up>>

(* ATTACHED: the channel is ATTACHED (RTL4c) and sends its channel-queued
   presence (RTP5b, RTP16b). DETACHED: while ATTACHING, go to SUSPENDED and
   fail queued presence (RTL13b, RTL11); while ATTACHED or SUSPENDED,
   re-attach (RTL13a). The channel is only DETACHED here after close(),
   so an ATTACHED received then is ignored. *)
ChanProcess(m) ==
    IF m.kind = "attached" THEN
        IF chstate = "detached" THEN
            UNCHANGED <<chstate, presQ, msgSerial, inflight, up, connQ, results>>
        ELSE /\ chstate' = "attached"
             /\ presQ' = <<>>
             /\ Send(presQ)
    ELSE \* DETACHED
        CASE chstate = "attaching" ->
               \* go to SUSPENDED and fail pending presence; retry later (RTL13b)
               /\ chstate' = "suspended"
               /\ results' = Complete(results, OpsOf(presQ), "fail")
               /\ presQ' = <<>>
               /\ UNCHANGED <<msgSerial, inflight, up, connQ>>
          [] chstate \in {"attached", "suspended"} ->
               \* RTL13a: re-attach (ATTACH sent only if CONNECTED)
               /\ chstate' = "attaching"
               /\ up' = IF cstate = "connected" THEN Append(up, Attach) ELSE up
               /\ UNCHANGED <<presQ, msgSerial, inflight, connQ, results>>
          [] OTHER -> UNCHANGED <<chstate, presQ, msgSerial, inflight, up, connQ, results>>

ClientRecv ==
    /\ cstate \notin {"closed", "failed"}   \* the transport is gone
    /\ down # <<>>
    /\ down' = Tail(down)
    /\ LET m == Head(down) IN
       CASE m.kind = "ack" ->
              ClientAck(m)
         [] m.kind = "closed" ->
              \* CLOSED fails in-flight and queued messages (RTN7c)
              /\ cstate' = "closed"
              /\ results' = Complete(results, OpsOf(inflight) \cup OpsOf(connQ), "fail")
              /\ inflight' = <<>>
              /\ connQ' = <<>>
              /\ UNCHANGED <<chstate, msgSerial, presQ, strayAck, up>>
         [] OTHER ->
              \* a channel message: ATTACHED or DETACHED
              /\ ChanProcess(m)
              /\ UNCHANGED <<cstate, strayAck>>
    /\ UNCHANGED <<published, pubSeq, serverVars, drops>>

(* Channel retry timer from SUSPENDED (RTL13b) while CONNECTED. *)
ChannelRetry ==
    /\ chstate = "suspended"
    /\ cstate = "connected"
    /\ chstate' = "attaching"
    /\ up' = Append(up, Attach)
    /\ UNCHANGED <<cstate, msgSerial, connQ, inflight, presQ, published, pubSeq,
                   results, strayAck, down, serverVars, drops>>

-----------------------------------------------------------------------------
(* Environment: transport loss, timers, fatal errors *)

(* Transport lost (RTN15a). Messages awaiting an ACK go back on the front
   of the connection-wide queue (RTN19a, RTN19a1). DISCONNECTED does not
   change the channel state (RTL3e). From CLOSING, go to CLOSED (RTN12c) and
   fail the messages (RTN7e). *)
Drop ==
    /\ cstate \in {"connected", "closing"}
    /\ drops < MaxDrops
    /\ drops' = drops + 1
    /\ up' = <<>>
    /\ down' = <<>>
    /\ inflight' = <<>>
    /\ IF cstate = "connected" THEN
           /\ cstate' = "disconnected"
           /\ connQ' = [i \in 1..Len(inflight) |->
                          Entry(inflight[i].op, inflight[i].serial, TRUE)] \o connQ
           /\ UNCHANGED results
       ELSE
           /\ cstate' = "closed"
           /\ connQ' = <<>>
           /\ results' = Complete(results, OpsOf(inflight) \cup OpsOf(connQ), "fail")
    /\ UNCHANGED <<chstate, msgSerial, presQ, published, pubSeq, strayAck, serverVars>>

(* connectionStateTtl passes while DISCONNECTED (RTN14e): SUSPENDED fails
   the queued messages (RTN7e), suspends the channel (RTL3c) and fails its
   queued presence (RTL11). *)
Suspend ==
    /\ AllowSuspend
    /\ cstate = "disconnected"
    /\ cstate' = "suspended"
    /\ chstate' = IF chstate \in {"attaching", "attached", "suspended"} THEN "suspended" ELSE chstate
    /\ results' = Complete(results, OpsOf(connQ) \cup OpsOf(presQ), "fail")
    /\ connQ' = <<>>
    /\ presQ' = <<>>
    /\ UNCHANGED <<msgSerial, inflight, published, pubSeq, strayAck, up, down,
                   serverVars, drops>>

(* The server detaches the channel unprompted (e.g. a channel move) and
   sends DETACHED (RTL13a). Shares the fault budget with Drop. *)
ServerDetach ==
    /\ AllowServerDetach
    /\ cstate = "connected"
    /\ srvAttached
    /\ drops < MaxDrops
    /\ drops' = drops + 1
    /\ srvAttached' = FALSE
    /\ down' = Append(down, [kind |-> "detached"])
    /\ UNCHANGED <<clientVars, up, connId, seen, lastSerial, applied, applyLog,
                   silentDrops, lateApply>>

(* A fatal connection ERROR (RTN15j): FAILED fails every pending message
   (RTN7e), the channel goes FAILED (RTL3a) and queued presence fails. *)
Fatal ==
    /\ AllowFatal
    /\ cstate = "connected"
    /\ cstate' = "failed"
    /\ chstate' = IF chstate \in {"attaching", "attached", "suspended"} THEN "failed" ELSE chstate
    /\ results' = Complete(results, OpsOf(inflight) \cup OpsOf(connQ) \cup OpsOf(presQ), "fail")
    /\ inflight' = <<>> /\ connQ' = <<>> /\ presQ' = <<>>
    /\ up' = <<>> /\ down' = <<>>
    /\ UNCHANGED <<msgSerial, published, pubSeq, strayAck, serverVars, drops>>

(* CONNECTED on a new transport, from DISCONNECTED or SUSPENDED (a resume is
   attempted from both, RTN15c). A successful resume (RTN15c6) keeps the
   msgSerials; a failed one (RTN15c7) resets msgSerial to 0 and gives every
   queued message a new one (RTN19a2). The queued messages are sent at once
   except presence for a re-attaching channel, which moves to the channel
   queue (RTL3d, RTL3d2); the channel goes ATTACHING and sends ATTACH (RTL3d).
   All of this is taken as one step. *)
Reconnect(resumed) ==
    /\ cstate \in {"disconnected", "suspended"}
    /\ cstate' = "connected"
    /\ connId' = IF resumed THEN connId ELSE connId + 1
    /\ lastSerial' = -1
    /\ srvAttached' = (EarlyPresence = "accept")
    /\ LET q0 == IF resumed THEN connQ
                 ELSE [i \in 1..Len(connQ) |-> Entry(connQ[i].op, -1, FALSE)]
           \* RTL3d2 applies to the channels RTL3d re-attaches
           Moves(e) == /\ e.op \in PresenceOps
                       /\ chstate \in {"attached", "attaching", "suspended"}
           moved == SelectSeq(q0, LAMBDA e: Moves(e))
           kept  == SelectSeq(q0, LAMBDA e: ~Moves(e))
           f == Flush(kept, IF resumed THEN msgSerial ELSE 0, <<>>, <<>>)
           reattach == chstate \in {"attached", "attaching", "suspended"}
       IN /\ msgSerial' = f[1]
          /\ inflight' = f[2]
          /\ up' = IF reattach THEN Append(f[3], Attach) ELSE f[3]
          /\ chstate' = IF reattach THEN "attaching" ELSE chstate
          /\ LET mv == [i \in 1..Len(moved) |-> Entry(moved[i].op, -1, FALSE)]
             IN presQ' = IF MovedPresence = "front" THEN mv \o presQ ELSE presQ \o mv
    /\ connQ' = <<>>
    /\ UNCHANGED <<published, pubSeq, results, strayAck, down, seen, applied,
                   applyLog, silentDrops, lateApply, drops>>

ReconnectAny == \E r \in (IF AllowFailedResume THEN BOOLEAN ELSE {TRUE}) : Reconnect(r)

Next ==
    \/ \E o \in Ops : Publish(o)
    \/ Close
    \/ ServerRecv
    \/ ClientRecv
    \/ ChannelRetry
    \/ Drop
    \/ Suspend
    \/ Fatal
    \/ ServerDetach
    \/ ReconnectAny

Fairness ==
    /\ WF_vars(ServerRecv) /\ WF_vars(ClientRecv)
    /\ WF_vars(ChannelRetry) /\ WF_vars(ReconnectAny)

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ cstate \in {"connected", "disconnected", "suspended", "closing", "closed", "failed"}
    /\ chstate \in {"attached", "attaching", "suspended", "detached", "failed"}
    /\ msgSerial \in Nat
    /\ published \subseteq Ops

\* Each operation takes effect at most once (RTN19a dedup).
NoDuplicateApply == \A o \in Ops : applied[o] <= 1

\* Each callback fires at most once.
CallbackAtMostOnce == \A o \in Ops : Len(results[o]) <= 1

\* A success callback means the operation took effect.
OkImpliesApplied == \A o \in Ops :
    (\E i \in 1..Len(results[o]) : results[o][i] = "ok") => applied[o] >= 1

\* A NACK or an immediate rejection means the operation did not take effect.
\* (A "fail" from a connection state change is allowed either way: RTN7e
\* says such messages may or may not have been published.)
RejectedImpliesNotApplied == \A o \in Ops :
    (\E i \in 1..Len(results[o]) : results[o][i] \in {"nack", "rej"}) => applied[o] = 0

\* Nothing takes effect after its callback has fired.
NoLateApply == lateApply = {}

\* The server never drops a message for a non-monotonic msgSerial.
NoSilentDrop == silentDrops = {}

\* Every ACK or NACK matches a message awaiting one (RTN7a).
NoStrayAck == ~strayAck

\* channel.publish calls take effect in the order they were made.
FirstApply(o) == CHOOSE i \in 1..Len(applyLog) :
                    applyLog[i] = o /\ \A j \in 1..(i - 1) : applyLog[j] # o
MessageOrder == \A i, j \in 1..Len(pubSeq) :
    LET a == pubSeq[i]  b == pubSeq[j] IN
    (i < j /\ a \notin PresenceOps /\ b \notin PresenceOps
       /\ applied[a] > 0 /\ applied[b] > 0) => FirstApply(a) < FirstApply(b)

\* presence operations take effect in the order they were made.
PresenceOrder == \A i, j \in 1..Len(pubSeq) :
    LET a == pubSeq[i]  b == pubSeq[j] IN
    (i < j /\ a \in PresenceOps /\ b \in PresenceOps
       /\ applied[a] > 0 /\ applied[b] > 0) => FirstApply(a) < FirstApply(b)

\* No callback reports an error (for configs with no failures to report).
NoErrors == \A o \in Ops : \A i \in 1..Len(results[o]) : results[o][i] = "ok"

\* Liveness: every operation issued eventually gets its callback.
EveryOpCompletes == \A o \in Ops : (o \in published) ~> (results[o] # <<>>)

=============================================================================
