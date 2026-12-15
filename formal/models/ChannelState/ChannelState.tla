---------------------------- MODULE ChannelState ----------------------------
(***************************************************************************)
(* The RealtimeChannel state machine for one channel: the user's attach() *)
(* and detach() calls, the ATTACH/DETACH exchange with the server, and the *)
(* faults that disturb it: request timeouts, a server-initiated DETACHED,  *)
(* transport loss with a successful or failed resume, and the connection   *)
(* going SUSPENDED.                                                        *)
(*                                                                         *)
(* The client follows specifications/features.md. A proposed spec change *)
(* is a constant, so it can be checked against the spec as written.       *)
(*                                                                         *)
(* The server is modelled on how Ably's realtime service behaves today:   *)
(* ATTACH is answered with ATTACHED, DETACH                                *)
(* with DETACHED, including a DETACH for a channel that is not attached.   *)
(* A successful resume keeps the server's attachments and replays what it  *)
(* had sent; a failed resume, or a connection that went SUSPENDED, starts  *)
(* a new connection with no attachments.                                   *)
(*                                                                         *)
(* Simplifications:                                                        *)
(*  - one channel, no channel ERROR (RTL14) and no connection CLOSED or    *)
(*    FAILED;                                                              *)
(*  - timers are nondeterministic actions: a request timeout (RTL4f,       *)
(*    RTL5f) counts as a fault; the channel retry timer (RTL13b) and       *)
(*    reconnection are fair;                                               *)
(*  - each call's result is tracked for the most recent attach() and the   *)
(*    most recent detach() only.                                           *)
(*                                                                         *)
(* CASE arms are written in the spec's order of precedence and their      *)
(* guards overlap; TLC takes the first arm whose guard holds.             *)
(***************************************************************************)
EXTENDS Integers, Sequences

CONSTANTS
    MaxOps,            \* bound on the user's attach()/detach() calls
    MaxFaults,         \* bound on timeouts, server DETACHEDs, transport losses
    AllowFailedResume, \* can a reconnect fail to resume (RTN15c7)?
    AllowConnSuspend,  \* can the connection go SUSPENDED (RTL3c)?
    \* --- a proposed spec change (FALSE is the spec as written) ---
    DetachTellsServer  \* detach() from SUSPENDED (RTL5j) or while the
                       \* connection is DISCONNECTED (RTL5l) moves to
                       \* DETACHING and sends DETACH, at once or on reconnect
                       \* (RTN19b), instead of moving straight to DETACHED.
                       \* Not while the connection is SUSPENDED: the server
                       \* has dropped the attachment by then.

States == {"initialized", "attaching", "attached", "detaching", "detached", "suspended"}
Results == {"none", "pending", "ok", "err", "superseded"}

VARIABLES
    cs,        \* RealtimeChannel.state
    pend,      \* "none" | "attach" | "detach": a call deferred by RTL4h/RTL5i
    conn,      \* "connected" | "disconnected" | "suspended"
    toSrv,     \* ATTACH/DETACH in flight on the current transport
    toCli,     \* ATTACHED/DETACHED in flight from the server
    srvAtt,    \* does the server hold an attachment for this connection?
    intent,    \* the user's last successful request: "none" | "attach" | "detach"
    attRes,    \* result of the latest attach() call
    detRes,    \* result of the latest detach() call
    attFault,  \* has a fault happened since the latest attach() call?
    detFault,  \* has a fault happened since the latest detach() call?
    ops, faults

vars == <<cs, pend, conn, toSrv, toCli, srvAtt, intent, attRes, detRes,
          attFault, detFault, ops, faults>>

TypeOK ==
    /\ cs \in States /\ pend \in {"none", "attach", "detach"}
    /\ conn \in {"connected", "disconnected", "suspended"}
    /\ toSrv \in Seq({"ATTACH", "DETACH"}) /\ toCli \in Seq({"ATTACHED", "DETACHED"})
    /\ srvAtt \in BOOLEAN /\ intent \in {"none", "attach", "detach"}
    /\ attRes \in Results /\ detRes \in Results
    /\ attFault \in BOOLEAN /\ detFault \in BOOLEAN

Init ==
    /\ cs = "initialized" /\ pend = "none" /\ conn = "connected"
    /\ toSrv = <<>> /\ toCli = <<>> /\ srvAtt = FALSE /\ intent = "none"
    /\ attRes = "none" /\ detRes = "none" /\ attFault = FALSE /\ detFault = FALSE
    /\ ops = 0 /\ faults = 0

(* How a state change settles a pending call. RTL4d: attach() succeeds on *)
(* ATTACHED and fails on DETACHED, SUSPENDED or FAILED; a move to          *)
(* DETACHING supersedes it. RTL5e likewise for detach().                  *)
AttOut(r, s) ==
    IF r # "pending" THEN r
    ELSE CASE s = "attached" -> "ok"
           [] s \in {"detached", "suspended"} -> "err"
           [] s = "detaching" -> "superseded"
           [] OTHER -> r
DetOut(r, s) ==
    IF r # "pending" THEN r
    ELSE CASE s = "detached" -> "ok"
           [] s \in {"attached", "suspended"} -> "err"
           [] s = "attaching" -> "superseded"
           [] OTHER -> r

(* Move to state s, settling pending calls. *)
Go(s) ==
    /\ cs' = s
    /\ attRes' = IF s # cs THEN AttOut(attRes, s) ELSE attRes
    /\ detRes' = IF s # cs THEN DetOut(detRes, s) ELSE detRes

Send(m) == toSrv' = IF conn = "connected" THEN Append(toSrv, m) ELSE toSrv

Fault == /\ faults < MaxFaults /\ faults' = faults + 1
         /\ attFault' = TRUE /\ detFault' = TRUE

-----------------------------------------------------------------------------
(* The user *)

(* RTL4 *)
UserAttach ==
    /\ ops < MaxOps /\ ops' = ops + 1 /\ attFault' = (conn = "suspended")
    /\ UNCHANGED <<conn, toCli, srvAtt, detFault, faults>>
    /\ CASE cs = "attached" ->                                   \* RTL4a
              /\ attRes' = "ok" /\ intent' = "attach"
              /\ UNCHANGED <<cs, pend, toSrv, detRes>>
         [] conn = "suspended" ->                                \* RTL4b
              /\ attRes' = "err" /\ intent' = "none"
              /\ UNCHANGED <<cs, pend, toSrv, detRes>>
         [] cs = "detaching" ->                                  \* RTL4h
              /\ attRes' = "pending" /\ pend' = "attach" /\ intent' = "attach"
              /\ UNCHANGED <<cs, toSrv, detRes>>
         [] cs = "attaching" ->                                  \* RTL4h
              /\ attRes' = "pending" /\ pend' = "none" /\ intent' = "attach"
              /\ detRes' = IF pend = "detach" THEN "superseded" ELSE detRes
              /\ UNCHANGED <<cs, toSrv>>
         [] OTHER ->                                             \* RTL4c, RTL4i
              /\ cs' = "attaching" /\ attRes' = "pending"
              /\ detRes' = DetOut(detRes, "attaching")
              /\ pend' = "none" /\ intent' = "attach"
              /\ Send("ATTACH")

(* RTL5 *)
UserDetach ==
    /\ ops < MaxOps /\ ops' = ops + 1 /\ detFault' = FALSE
    /\ UNCHANGED <<conn, toCli, srvAtt, attFault, faults>>
    /\ CASE cs \in {"initialized", "detached"} ->                \* RTL5a
              /\ detRes' = "ok" /\ intent' = "detach"
              /\ UNCHANGED <<cs, pend, toSrv, attRes>>
         [] cs = "attaching" ->                                  \* RTL5i
              /\ detRes' = "pending" /\ pend' = "detach" /\ intent' = "detach"
              /\ UNCHANGED <<cs, toSrv, attRes>>
         [] cs = "detaching" ->                                  \* RTL5i
              /\ detRes' = "pending" /\ pend' = "none" /\ intent' = "detach"
              /\ attRes' = IF pend = "attach" THEN "superseded" ELSE attRes
              /\ UNCHANGED <<cs, toSrv>>
         [] \/ conn = "suspended"                                \* RTL5l
            \/ (cs = "suspended" \/ conn = "disconnected")       \* RTL5j, RTL5l
               /\ ~DetachTellsServer ->
              /\ cs' = "detached" /\ detRes' = "ok"
              /\ attRes' = IF attRes = "pending" THEN "superseded" ELSE attRes
              /\ pend' = "none" /\ intent' = "detach"
              /\ UNCHANGED toSrv
         [] OTHER ->                                             \* RTL5d
              \* (with DetachTellsServer, also from SUSPENDED, and while
              \* DISCONNECTED, when DETACH goes on reconnect: RTN19b)
              /\ cs' = "detaching" /\ detRes' = "pending"
              /\ attRes' = AttOut(attRes, "detaching")
              /\ pend' = "none" /\ intent' = "detach"
              /\ Send("DETACH")

-----------------------------------------------------------------------------
(* The server *)

ServerRecv ==
    /\ toSrv # <<>>
    /\ toSrv' = Tail(toSrv)
    /\ IF Head(toSrv) = "ATTACH"
       THEN srvAtt' = TRUE /\ toCli' = Append(toCli, "ATTACHED")
       ELSE srvAtt' = FALSE /\ toCli' = Append(toCli, "DETACHED")
    /\ UNCHANGED <<cs, pend, conn, intent, attRes, detRes, attFault, detFault, ops, faults>>

(* RTL13: the server detaches the channel unprompted. *)
ServerDetach ==
    /\ srvAtt /\ conn = "connected" /\ Fault
    /\ srvAtt' = FALSE /\ toCli' = Append(toCli, "DETACHED")
    /\ UNCHANGED <<cs, pend, conn, toSrv, intent, attRes, detRes, ops>>

-----------------------------------------------------------------------------
(* The client receiving *)

RecvAttached ==
    /\ CASE cs = "attached" ->                                   \* RTL12
              UNCHANGED <<cs, pend, toSrv, attRes, detRes>>
         [] cs = "detaching" ->                                  \* RTL5k
              /\ Send("DETACH") /\ UNCHANGED <<cs, pend, attRes, detRes>>
         [] cs = "detached" ->                                   \* RTL5k
              /\ Go("detaching") /\ Send("DETACH") /\ UNCHANGED pend
         [] cs = "attaching" /\ pend = "detach" ->               \* RTL5i
              /\ cs' = "detaching" /\ attRes' = AttOut(attRes, "attached")
              /\ pend' = "none" /\ detRes' = detRes /\ Send("DETACH")
         [] OTHER ->                                             \* RTL4c
              /\ Go("attached") /\ UNCHANGED <<pend, toSrv>>

RecvDetached ==
    /\ CASE cs = "detaching" /\ pend = "attach" ->               \* RTL4h
              /\ cs' = "attaching" /\ detRes' = DetOut(detRes, "detached")
              /\ pend' = "none" /\ attRes' = attRes /\ Send("ATTACH")
         [] cs = "detaching" ->                                  \* RTL5d
              /\ Go("detached") /\ UNCHANGED <<pend, toSrv>>
         [] cs = "attaching" /\ pend = "detach" ->               \* RTL13b, then RTL5i/RTL5j
              /\ cs' = "detached" /\ attRes' = AttOut(attRes, "suspended")
              /\ detRes' = DetOut(detRes, "detached") /\ pend' = "none"
              /\ UNCHANGED toSrv
         [] cs = "attaching" ->                                  \* RTL13b
              /\ Go("suspended") /\ UNCHANGED <<pend, toSrv>>
         [] cs \in {"attached", "suspended"} ->                  \* RTL13a
              /\ Go("attaching") /\ UNCHANGED pend /\ Send("ATTACH")
         [] OTHER -> UNCHANGED <<cs, pend, toSrv, attRes, detRes>>

RecvMsg ==
    /\ conn = "connected" /\ toCli # <<>>
    /\ toCli' = Tail(toCli)
    /\ IF Head(toCli) = "ATTACHED" THEN RecvAttached ELSE RecvDetached
    /\ UNCHANGED <<conn, srvAtt, intent, attFault, detFault, ops, faults>>

-----------------------------------------------------------------------------
(* Timers *)

(* RTL4f, RTL5f: no reply within realtimeRequestTimeout. *)
Timeout ==
    /\ conn = "connected" /\ cs \in {"attaching", "detaching"} /\ Fault
    /\ CASE cs = "attaching" /\ pend = "detach" /\ DetachTellsServer ->
              /\ cs' = "detaching" /\ attRes' = AttOut(attRes, "suspended")
              /\ detRes' = detRes /\ pend' = "none" /\ Send("DETACH")
         [] cs = "attaching" /\ pend = "detach" ->               \* then RTL5j
              /\ cs' = "detached" /\ attRes' = AttOut(attRes, "suspended")
              /\ detRes' = DetOut(detRes, "detached") /\ pend' = "none"
              /\ UNCHANGED toSrv
         [] cs = "attaching" -> Go("suspended") /\ UNCHANGED <<pend, toSrv>>
         [] cs = "detaching" /\ pend = "attach" ->               \* previous state was ATTACHED
              /\ cs' = "attached" /\ detRes' = DetOut(detRes, "attached")
              /\ attRes' = AttOut(attRes, "attached") /\ pend' = "none"
              /\ UNCHANGED toSrv
         [] OTHER -> Go("attached") /\ UNCHANGED <<pend, toSrv>> \* RTL5f
    \* RTL5f gives up on a detach; RTL4f retries an attach (RTL13b).
    /\ intent' = IF cs = "detaching" THEN "none" ELSE intent
    /\ UNCHANGED <<conn, toCli, srvAtt, ops>>

(* RTL13b: the channel retry timer. RTL13c: only while CONNECTED. *)
Retry ==
    /\ cs = "suspended" /\ conn = "connected"
    /\ Go("attaching") /\ Send("ATTACH")
    /\ UNCHANGED <<pend, conn, toCli, srvAtt, intent, attFault, detFault, ops, faults>>

-----------------------------------------------------------------------------
(* The connection *)

(* RTL3e: DISCONNECTED does not change channel states. What was in flight *)
(* to the server is lost; what the server sent is replayed on a resume.   *)
TransportLoss ==
    /\ conn = "connected" /\ Fault
    /\ conn' = "disconnected" /\ toSrv' = <<>>
    /\ UNCHANGED <<cs, pend, toCli, srvAtt, intent, attRes, detRes, ops>>

(* RTL3c. The server's connection state is gone by now. *)
ConnSuspend ==
    /\ AllowConnSuspend /\ conn = "disconnected"
    /\ conn' = "suspended" /\ srvAtt' = FALSE /\ toCli' = <<>>
    /\ IF cs \in {"attaching", "attached"}
       THEN IF pend = "detach"                                   \* RTL5i, then RTL5j
            THEN /\ cs' = "detached" /\ attRes' = AttOut(attRes, "suspended")
                 /\ detRes' = DetOut(detRes, "detached") /\ pend' = "none"
            ELSE Go("suspended") /\ pend' = "none"
       ELSE UNCHANGED <<cs, pend, attRes, detRes>>
    /\ attFault' = TRUE /\ detFault' = TRUE
    /\ UNCHANGED <<toSrv, intent, ops, faults>>

(* RTN15c6/RTN15c7 then RTL3d: ATTACHING, ATTACHED and SUSPENDED channels *)
(* (re)attach. RTN19b: a DETACHING channel resends DETACH.                 *)
Reconnect ==
    /\ conn # "connected"
    /\ \E resumed \in IF conn = "disconnected"
                      THEN (IF AllowFailedResume THEN BOOLEAN ELSE {TRUE})
                      ELSE {FALSE}:
         /\ srvAtt' = (srvAtt /\ resumed)
         /\ LET kept == IF resumed THEN toCli ELSE <<>> IN
            CASE cs \in {"attaching", "attached", "suspended"} ->
                   /\ Go("attaching") /\ toSrv' = <<"ATTACH">> /\ toCli' = kept
              [] cs = "detaching" ->
                   /\ toSrv' = <<"DETACH">> /\ toCli' = kept
                   /\ UNCHANGED <<cs, attRes, detRes>>
              [] OTHER ->
                   /\ toSrv' = <<>> /\ toCli' = kept
                   /\ UNCHANGED <<cs, attRes, detRes>>
         /\ attFault' = (attFault \/ ~resumed) /\ detFault' = (detFault \/ ~resumed)
    /\ conn' = "connected"
    /\ UNCHANGED <<pend, intent, ops, faults>>

-----------------------------------------------------------------------------

Next ==
    \/ UserAttach \/ UserDetach
    \/ ServerRecv \/ ServerDetach \/ RecvMsg
    \/ Timeout \/ Retry
    \/ TransportLoss \/ ConnSuspend \/ Reconnect

Spec == Init /\ [][Next]_vars
        /\ WF_vars(ServerRecv) /\ WF_vars(RecvMsg) /\ WF_vars(Retry) /\ WF_vars(Reconnect)

-----------------------------------------------------------------------------
(* Properties *)

(* An attach() or detach() call fails only if a fault happened while it *)
(* was pending. A call the user superseded is not a failure.           *)
NoSpuriousAttachFailure == attRes = "err" => attFault
NoSpuriousDetachFailure == detRes = "err" => detFault

(* At rest the client and the server agree on whether the channel is *)
(* attached.                                                          *)
Quiet == conn = "connected" /\ toSrv = <<>> /\ toCli = <<>>
         /\ cs \in {"initialized", "attached", "detached"}
AgreeAtRest == Quiet => ((cs = "attached") = srvAtt)

(* The channel ends up where the user last asked, on both sides. *)
Honoured == /\ intent = "attach" => cs = "attached" /\ srvAtt
            /\ intent = "detach" => cs \in {"initialized", "detached"} /\ ~srvAtt
IntentHonoured == <>[]Honoured
=============================================================================
