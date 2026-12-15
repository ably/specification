---------------------------- MODULE AIContinuity ----------------------------
(***************************************************************************)
(* How the `useChat` transport in the 2.0 draft of ably-ai-transport-js    *)
(* reads a conversation's channel: joining history with live delivery, and *)
(* what happens when the channel loses continuity or the page reloads.     *)
(*                                                                         *)
(* The transport keeps one reader per channel. A reader subscribes,        *)
(* attaches the channel if nothing has, reads history back from the attach *)
(* point to the newest `start` chunk, then takes what arrived live         *)
(* meanwhile. It keeps the latest turn. A reply opened by `sendMessages`   *)
(* waits for the next `start`; one opened by `reconnectToStream` replays   *)
(* the latest turn if it is still running, and otherwise the call returns  *)
(* nothing. When the channel loses continuity the reader is marked stale   *)
(* and keeps feeding the replies it has; the next call replaces it,        *)
(* detaching and re-attaching the channel if the reader attached it, and   *)
(* ends the old reader's replies as a stop.                                *)
(*                                                                         *)
(* A turn is `start`, one text message that NApp patches append to, and    *)
(* `finish`. A unit is one delta of a turn's text. The backend runs turns  *)
(* one at a time, and records a finished reply in the application's store  *)
(* before it starts the next turn, since it reads the conversation from    *)
(* there. A page reads the store when it loads, then mounts `useChat` with *)
(* `resume`, which calls `reconnectToStream`. A page sends a turn only once*)
(* the previous turn has started on the channel: AITurns covers the case   *)
(* where it hasn't.                                                        *)
(*                                                                         *)
(* Switches:                                                               *)
(*  - MaxLoss: how many times the channel can lose continuity. It is       *)
(*    SUSPENDED, or attached again without resuming, and some of what was  *)
(*    published meanwhile is never delivered.                              *)
(*  - MaxLoads: how many times the page can reload.                        *)
(*  - AppAttaches: the application attaches the channel itself when the    *)
(*    page mounts, as with a channel provider, so the transport may find   *)
(*    it attached.                                                         *)
(*  - SameAttachment: a loss can also be a discontinuity on the same       *)
(*    attachment, after which the server goes on sending deltas for the    *)
(*    messages it had already delivered. Otherwise every loss ends with a  *)
(*    fresh attachment, whose first delivery of each message is whole.     *)
(*  - FailOnLoss: proposed fix. When the reader goes stale, it ends the    *)
(*    replies it is feeding with an error, as the AG-UI client does.       *)
(*  - RejoinFix: proposed fix. `reconnectToStream` is told which turns the *)
(*    page's stored messages lack. "latest": it replays the latest turn if *)
(*    that is one, even after it ended, and otherwise waits for the next   *)
(*    turn if one is still to start. "all": it reads history back to the   *)
(*    oldest turn the page lacks and hands the page every ended one; it    *)
(*    joins a running turn or waits for the next; and the page resumes     *)
(*    again after that reply ends while it still lacks a turn.             *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS NTurns, NApp, MaxLoss, MaxLoads, AppAttaches, SameAttachment,
          FailOnLoss, RejoinFix

Turns == 1..NTurns
U == NApp + 1                 \* units in a turn's text
T == NApp + 3                 \* entries a turn publishes
\* Entry e of a turn: 1 is `start`, 2 creates the text message with unit 1,
\* 3..NApp+2 append unit e-1, and T is `finish`.
IsStart(e) == e = 1
IsText(e) == e \in 2..(NApp + 2)
IsFinish(e) == e = T

Unit(k, u) == [t |-> k, u |-> u]
Units(k, a, b) == [i \in 1..(b - a + 1) |-> Unit(k, a + i - 1)]

RepStates == {"none", "waiting", "reading", "finished", "stopped", "failed"}
NoTurn == [turn |-> 0, ended |-> TRUE, text |-> <<>>]
NoRep == [st |-> "none", turn |-> 0, want |-> 0, text |-> <<>>]
NoStream == [len |-> 0, ver |-> 0]
NoPast == [ended |-> FALSE, text |-> <<>>]

VARIABLES
  log,     \* the channel's entries in channel order; a serial is a position
  nposted, \* turns posted to the backend so far
  wrote,   \* wrote[k]: entries turn k has published
  stored,  \* turns whose reply the backend has recorded
  chan,    \* the page's channel: "detached", "attached" or "suspended"
  apt,     \* the attach point: entries 1..apt precede it
  dpos,    \* the next entry the channel delivers
  whole,   \* turns whose text message this attachment has delivered
  losses,  \* continuity losses so far
  loads,   \* page reloads so far
  rd,      \* the transport's reader
  held,    \* what arrived while the reader read history
  es,      \* es[k]: the chunk reader's state for turn k's text message
  latest,  \* the latest turn, as the reader keeps it
  rep,     \* the reply `useChat` is reading
  call,    \* the transport call in progress: "none", "send" or "rejoin"
  pg,      \* the page: "loading" or "mounted"
  loaded,  \* the turns whose reply the page read from the store
  known,   \* the turns posted when the page read the store
  shown,   \* shown[k]: how a reply in this page showed turn k
  past     \* past[k]: turn k, if the reader saw it end

vars == <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
          rd, held, es, latest, rep, call, pg, loaded, known, shown, past>>

---------------------------------------------------------------------------
(* The server *)

TextLenAt(k, n) == Cardinality({i \in 1..n : log[i].turn = k /\ IsText(log[i].e)})
VerAt(k, n) ==
  LET is == {i \in 1..n : log[i].turn = k /\ IsText(log[i].e)}
  IN IF is = {} THEN 0 ELSE CHOOSE i \in is : \A j \in is : j <= i

Start(k, v) == [kind |-> "start", turn |-> k, lo |-> 0, hi |-> 0, ver |-> v, whole |-> TRUE]
Finish(k, v) == [kind |-> "finish", turn |-> k, lo |-> 0, hi |-> 0, ver |-> v, whole |-> TRUE]
Text(k, lo, hi, v, w) == [kind |-> "text", turn |-> k, lo |-> lo, hi |-> hi, ver |-> v, whole |-> w]

RECURSIVE Sorted(_)
Sorted(S) ==
  IF S = {} THEN <<>>
  ELSE LET m == CHOOSE x \in S : \A y \in S : x <= y IN <<m>> \o Sorted(S \ {m})

\* What the page's stored messages lack, for RejoinFix.
Missing == {k \in 1..known : k \notin loaded}

\* History from the attach point, inclusive, back to the newest `start`, oldest first,
\* or with RejoinFix = "all" back to the oldest turn the page lacks.
\* A text message comes whole, at its latest version.
History(ch) ==
  LET msgs == {i \in 1..apt : ~IsText(log[i].e) \/ log[i].e = 2}
      starts == {i \in msgs : IsStart(log[i].e)}
      newest == IF starts = {} THEN 1 ELSE CHOOSE i \in starts : \A j \in starts : j <= i
      back == {i \in starts : log[i].turn \in Missing}
      from == IF RejoinFix = "all" /\ back # {}
              THEN CHOOSE i \in back : \A j \in back : i <= j ELSE newest
      \* A text message that was appended to after the attach point can be
      \* left out, or come as of the attach point, or at its latest version.
      late(k) == TextLenAt(k, Len(log)) > TextLenAt(k, apt)
      kept(i) == ~(log[i].e = 2 /\ late(log[i].turn) /\ ch[log[i].turn] = "omit")
      ps == Sorted({i \in msgs : i >= from /\ kept(i)})
      item(i) == LET k == log[i].turn IN
                 IF IsStart(log[i].e) THEN Start(k, i)
                 ELSE IF IsFinish(log[i].e) THEN Finish(k, i)
                 ELSE IF ch[k] = "attach"
                 THEN Text(k, 1, TextLenAt(k, apt), VerAt(k, apt), TRUE)
                 ELSE Text(k, 1, TextLenAt(k, Len(log)), VerAt(k, Len(log)), TRUE)
  IN [j \in 1..Len(ps) |-> item(ps[j])]

\* What the channel delivers for entry dpos. The first delivery of a text
\* message on an attachment is the whole message, and the server can send
\* the whole message at any time; otherwise an append comes as a delta.
Delivery(full) ==
  LET k == log[dpos].turn
      e == log[dpos].e
  IN IF IsStart(e) THEN Start(k, dpos)
     ELSE IF IsFinish(e) THEN Finish(k, dpos)
     ELSE IF e = 2 \/ k \notin whole \/ full THEN Text(k, 1, TextLenAt(k, dpos), dpos, TRUE)
     ELSE Text(k, e - 1, e - 1, dpos, FALSE)

---------------------------------------------------------------------------
(* The reader: its chunk reader, its latest turn and the reply it feeds. *)

Running(s) == s.latest.turn # 0 /\ ~s.latest.ended

\* Hand a text chunk to the latest turn and to a reply reading it.
Deliver2(s, out) ==
  IF out = <<>> \/ ~Running(s) THEN s
  ELSE [s EXCEPT !.latest.text = @ \o out,
                 !.rep = IF @.st = "reading" THEN [@ EXCEPT !.text = @ \o out] ELSE @]

Take(s, d) ==
  CASE d.kind = "start" ->
         LET r1 == IF Running(s) /\ s.rep.st = "reading"
                   THEN [s.rep EXCEPT !.st = "stopped"] ELSE s.rep
             r2 == IF r1.st = "waiting" THEN [r1 EXCEPT !.st = "reading", !.turn = d.turn]
                   ELSE r1
         IN [s EXCEPT !.latest = [turn |-> d.turn, ended |-> FALSE, text |-> <<>>],
                      !.rep = r2]
    [] d.kind = "finish" ->
         IF ~Running(s) THEN s
         ELSE [s EXCEPT !.latest.ended = TRUE,
                        !.past[s.latest.turn] = [ended |-> TRUE, text |-> s.latest.text],
                        !.rep = IF @.st = "reading" THEN [@ EXCEPT !.st = "finished"] ELSE @]
    [] OTHER ->
         LET k == d.turn
             h == s.es[k]
         IN IF h.len = 0
            THEN IF d.whole
                 THEN Deliver2([s EXCEPT !.es[k] = [len |-> d.hi, ver |-> d.ver]],
                               Units(k, 1, d.hi))
                 ELSE s   \* a patch to a message the reader does not hold
            ELSE IF d.ver <= h.ver THEN s
            ELSE IF d.whole
                 THEN Deliver2([s EXCEPT !.es[k] = [len |-> d.hi, ver |-> d.ver]],
                               Units(k, h.len + 1, d.hi))
                 ELSE Deliver2([s EXCEPT !.es[k] = [len |-> h.len + d.hi - d.lo + 1,
                                                      ver |-> d.ver]],
                               Units(k, d.lo, d.hi))

RECURSIVE TakeAll(_, _)
TakeAll(s, ds) == IF ds = <<>> THEN s ELSE TakeAll(Take(s, Head(ds)), Tail(ds))

\* Open a reply on the latest turn, replaying its chunks so far.
Join(l) ==
  [st |-> IF l.ended THEN "finished" ELSE "reading",
   turn |-> l.turn, want |-> 0, text |-> l.text]

---------------------------------------------------------------------------
(* The backend and the agent *)

Publish(k) ==
  /\ k <= nposted
  /\ wrote[k] < T
  /\ k > 1 => (wrote[k - 1] = T /\ (k - 1) \in stored)
  /\ log' = Append(log, [turn |-> k, e |-> wrote[k] + 1])
  /\ wrote' = [wrote EXCEPT ![k] = @ + 1]
  /\ UNCHANGED <<nposted, stored, chan, apt, dpos, whole, losses, loads, rd, held,
                 es, latest, rep, call, pg, loaded, known, shown, past>>

Record(k) ==
  /\ wrote[k] = T
  /\ k \notin stored
  /\ stored' = stored \cup {k}
  /\ UNCHANGED <<log, nposted, wrote, chan, apt, dpos, whole, losses, loads, rd,
                 held, es, latest, rep, call, pg, loaded, known, shown, past>>

---------------------------------------------------------------------------
(* The channel *)

AttachNow ==
  /\ chan' = "attached"
  /\ apt' = Len(log)
  /\ dpos' = Len(log) + 1
  /\ whole' = {}

Deliver ==
  /\ chan = "attached"
  /\ dpos <= Len(log)
  /\ \E full \in BOOLEAN :
       LET d == Delivery(full)
           s == [es |-> es, latest |-> latest, rep |-> rep, past |-> past]
       IN /\ dpos' = dpos + 1
          /\ whole' = IF d.kind = "text" THEN whole \cup {d.turn} ELSE whole
          /\ IF rd.st \in {"sub", "att"}
             THEN /\ held' = Append(held, d)
                  /\ UNCHANGED <<es, latest, rep, past>>
             ELSE IF rd.st = "live"
             THEN LET s2 == Take(s, d) IN
                  /\ es' = s2.es /\ latest' = s2.latest /\ rep' = s2.rep /\ past' = s2.past
                  /\ UNCHANGED held
             ELSE UNCHANGED <<held, es, latest, rep, past>>
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, losses, loads, rd, call,
                 pg, loaded, known, shown>>

\* The channel loses continuity. A reader watching it goes stale.
Lose ==
  /\ chan = "attached"
  /\ losses < MaxLoss
  /\ losses' = losses + 1
  /\ chan' = "suspended"
  /\ rd' = IF rd.st \in {"sub", "att", "live"} THEN [rd EXCEPT !.stale = TRUE] ELSE rd
  /\ rep' = IF FailOnLoss /\ rd.st = "live" /\ rep.st \in {"waiting", "reading"}
            THEN [rep EXCEPT !.st = "failed"] ELSE rep
  /\ UNCHANGED <<log, nposted, wrote, stored, apt, dpos, whole, loads, held, es,
                 latest, call, pg, loaded, known, shown, past>>

\* The channel attaches again without resuming. The server may replay
\* some of what was missed first, so delivery goes on from any later
\* point, which ably-js records as the new attach point. On a fresh
\* attachment the first delivery of each message is whole; after a
\* discontinuity on the same attachment, deltas go on.
Reattach ==
  /\ chan = "suspended"
  /\ \E n \in dpos..(Len(log) + 1), same \in BOOLEAN :
       /\ same => SameAttachment
       /\ chan' = "attached"
       /\ apt' = n - 1
       /\ dpos' = n
       /\ whole' = IF same THEN whole ELSE {}
  /\ UNCHANGED <<log, nposted, wrote, stored, losses, loads, rd, held, es, latest,
                 rep, call, pg, loaded, known, shown, past>>

---------------------------------------------------------------------------
(* The transport *)

\* A call finds no reader, or a stale one: it closes the old one, which
\* ends its replies as a stop and detaches the channel if it attached it.
Ensure ==
  /\ call # "none"
  /\ rd.st = "none" \/ rd.stale
  /\ rd' = [st |-> "new", stale |-> FALSE, own |-> FALSE]
  /\ rep' = IF rep.st \in {"waiting", "reading"} THEN [rep EXCEPT !.st = "stopped"] ELSE rep
  /\ chan' = IF rd.st # "none" /\ rd.own THEN "detached" ELSE chan
  /\ held' = <<>>
  /\ es' = [k \in Turns |-> NoStream]
  /\ latest' = NoTurn
  /\ past' = [k \in Turns |-> NoPast]
  /\ UNCHANGED <<log, nposted, wrote, stored, apt, dpos, whole, losses, loads, call,
                 pg, loaded, known, shown>>

\* The reader subscribes; it owns the channel if nothing has attached it.
Subscribe ==
  /\ rd.st = "new"
  /\ rd' = [rd EXCEPT !.st = "sub", !.own = (chan = "detached")]
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
                 held, es, latest, rep, call, pg, loaded, known, shown, past>>

Attach ==
  /\ rd.st = "sub"
  /\ IF chan = "attached" THEN UNCHANGED <<chan, apt, dpos, whole>> ELSE AttachNow
  /\ rd' = [rd EXCEPT !.st = "att"]
  /\ UNCHANGED <<log, nposted, wrote, stored, losses, loads, held, es, latest, rep,
                 call, pg, loaded, known, shown, past>>

\* History back to the newest `start`, then what arrived meanwhile.
ReadHistory ==
  /\ rd.st = "att"
  /\ chan = "attached"
  /\ \E ch \in [Turns -> {"latest", "attach", "omit"}] :
       LET s == TakeAll(TakeAll([es |-> es, latest |-> latest, rep |-> rep, past |-> past],
                                History(ch)), held)
       IN /\ es' = s.es /\ latest' = s.latest /\ rep' = s.rep /\ past' = s.past
  /\ held' = <<>>
  /\ rd' = [rd EXCEPT !.st = "live"]
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
                 call, pg, loaded, known, shown>>

\* The reader is live: the call opens its reply.
Act ==
  /\ call # "none"
  /\ rd.st = "live" /\ ~rd.stale
  /\ rep.st = "none"
  /\ call' = "none"
  /\ IF call = "send"
     THEN /\ nposted' = nposted + 1
          /\ rep' = [NoRep EXCEPT !.st = "waiting", !.want = nposted + 1]
          /\ UNCHANGED shown
     ELSE \* With RejoinFix = "all", the transport first hands the page every
          \* ended turn it lacks, which it read back to.
          LET sh == IF RejoinFix = "all"
                    THEN [k \in Turns |->
                            IF k \in Missing /\ shown[k] = "no" /\ past[k].ended
                            THEN IF Len(past[k].text) = U THEN "whole" ELSE "partial"
                            ELSE shown[k]]
                    ELSE shown
              lacks == {k \in Missing : sh[k] = "no"}
              pending == {k \in lacks : k > latest.turn}
          IN /\ UNCHANGED nposted
             /\ shown' = sh
             /\ rep' = IF latest.turn # 0 /\ ~latest.ended THEN Join(latest)
                       ELSE IF RejoinFix = "latest" /\ latest.turn \in Missing
                       THEN Join(latest)
                       ELSE IF RejoinFix # "none" /\ pending # {}
                       THEN [NoRep EXCEPT !.st = "waiting",
                                          !.want = CHOOSE k \in pending : \A j \in pending : k <= j]
                       ELSE rep
  /\ UNCHANGED <<log, wrote, stored, chan, apt, dpos, whole, losses, loads, rd, held,
                 es, latest, pg, loaded, known, past>>

---------------------------------------------------------------------------
(* The page *)

Send ==
  /\ pg = "mounted"
  /\ call = "none"
  /\ rep.st = "none"
  /\ nposted < NTurns
  /\ nposted > 0 => wrote[nposted] > 0
  /\ call' = "send"
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
                 rd, held, es, latest, rep, pg, loaded, known, shown, past>>

\* A reply has ended: the page shows it, and `useChat` is ready again.
Settle ==
  /\ rep.st \in {"finished", "stopped", "failed"}
  /\ LET k == IF rep.turn # 0 THEN rep.turn ELSE rep.want
     IN shown' = [shown EXCEPT ![k] =
                    IF rep.st = "finished"
                    THEN IF Len(rep.text) = U THEN "whole" ELSE "partial"
                    ELSE "flagged"]
  /\ rep' = NoRep
  \* With RejoinFix = "all", the page resumes again while its stored
  \* messages lack a turn that no reply has shown.
  /\ call' = IF RejoinFix = "all" /\ call = "none"
               /\ \E k \in Missing : shown'[k] = "no" THEN "rejoin" ELSE call
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
                 rd, held, es, latest, pg, loaded, known, past>>

\* The application attaches the channel when the page mounts.
AppAttach ==
  /\ AppAttaches
  /\ pg = "mounted"
  /\ chan = "detached"
  /\ rd.st \in {"none", "new"}
  /\ AttachNow
  /\ UNCHANGED <<log, nposted, wrote, stored, losses, loads, rd, held, es, latest,
                 rep, call, pg, loaded, known, shown, past>>

Reload ==
  /\ loads < MaxLoads
  /\ pg = "mounted"
  /\ loads' = loads + 1
  /\ pg' = "loading"
  /\ chan' = "detached"
  /\ rd' = [st |-> "none", stale |-> FALSE, own |-> FALSE]
  /\ held' = <<>>
  /\ es' = [k \in Turns |-> NoStream]
  /\ latest' = NoTurn
  /\ rep' = NoRep
  /\ call' = "none"
  /\ shown' = [k \in Turns |-> "no"]
  /\ past' = [k \in Turns |-> NoPast]
  /\ UNCHANGED <<log, nposted, wrote, stored, apt, dpos, whole, losses, loaded, known>>

\* The page reads the store, then mounts `useChat`, which resumes.
Mount ==
  /\ pg = "loading"
  /\ pg' = "mounted"
  /\ loaded' = stored
  /\ known' = nposted
  /\ call' = "rejoin"
  /\ UNCHANGED <<log, nposted, wrote, stored, chan, apt, dpos, whole, losses, loads,
                 rd, held, es, latest, rep, shown, past>>

---------------------------------------------------------------------------

Init ==
  /\ log = <<>>
  /\ nposted = 0
  /\ wrote = [k \in Turns |-> 0]
  /\ stored = {}
  /\ chan = "detached"
  /\ apt = 0
  /\ dpos = 1
  /\ whole = {}
  /\ losses = 0
  /\ loads = 0
  /\ rd = [st |-> "none", stale |-> FALSE, own |-> FALSE]
  /\ held = <<>>
  /\ es = [k \in Turns |-> NoStream]
  /\ latest = NoTurn
  /\ rep = NoRep
  /\ call = "none"
  /\ pg = "loading"
  /\ loaded = {}
  /\ known = 0
  /\ shown = [k \in Turns |-> "no"]
  /\ past = [k \in Turns |-> NoPast]

Next ==
  \/ \E k \in Turns : Publish(k) \/ Record(k)
  \/ Deliver \/ Lose \/ Reattach
  \/ Ensure \/ Subscribe \/ Attach \/ ReadHistory \/ Act
  \/ Send \/ Settle \/ AppAttach \/ Reload \/ Mount

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
(* Properties *)

TypeOK ==
  /\ nposted \in 0..NTurns
  /\ chan \in {"detached", "attached", "suspended"}
  /\ rd.st \in {"none", "new", "sub", "att", "live"}
  /\ rep.st \in RepStates
  /\ call \in {"none", "send", "rejoin"}
  /\ pg \in {"loading", "mounted"}

\* A reply holds one turn's text, in order, with nothing twice or skipped.
TextExact == rep.turn # 0 => rep.text = Units(rep.turn, 1, Len(rep.text))

\* A reply sent for a turn reads that turn. AITurns covers how this fails
\* when a turn is sent before the previous one has started.
RightTurn == (rep.want # 0 /\ rep.turn # 0) => rep.turn = rep.want

\* A reply that ends with its turn's `finish` holds the whole text.
FinishedWhole == rep.st = "finished" => Len(rep.text) = U

\* Once the page is idle and every posted turn has ended, every turn shows
\* on the page: from the store, from a whole reply, or as a reply that
\* visibly stopped or failed.
Quiet ==
  /\ pg = "mounted"
  /\ call = "none"
  /\ rep.st = "none"
  /\ \A k \in 1..nposted : wrote[k] = T

NoSilentLoss ==
  Quiet => \A k \in 1..nposted : k \in loaded \/ shown[k] \in {"whole", "flagged"}

=============================================================================
