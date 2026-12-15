------------------------------ MODULE AITurns ------------------------------
(***************************************************************************)
(* AI Transport turns on one channel: tabs post turns to a backend, agents *)
(* publish each turn's chunks on the channel one turn at a time, a tab's   *)
(* Stop button publishes a cancel, and each tab's chat transport reads the *)
(* channel to hand every reply its turn's chunks.                          *)
(*                                                                         *)
(* There is no spec yet. The model follows the 2.0 draft of                *)
(* ably-ai-transport-js: the Vercel chat transport and its turn reader on  *)
(* the client, the agent adapter's pipe on the agent, and the backend      *)
(* contract the transport documents. The cancel and the backend's queue    *)
(* are the application's, so the model follows the pattern the README and  *)
(* the transport's docs give:                                              *)
(*  - Stop ends the reply in the tab and publishes a cancel on the         *)
(*    channel, without waiting for the publish;                            *)
(*  - an agent runs past its request, subscribes to the channel for        *)
(*    cancels before it publishes anything, and stops its pipe when it     *)
(*    hears one; the pipe then publishes nothing more, and the agent       *)
(*    publishes `abort`;                                                   *)
(*  - the backend starts a turn only once the previous turn has published  *)
(*    its terminal chunk, in the order the requests arrived.               *)
(*                                                                         *)
(* A turn's chunks are `start`, one `text` and `finish`. A stream of       *)
(* deltas is one message on the channel, so `text` stands for it.          *)
(*                                                                         *)
(* Switches:                                                               *)
(*  - Tagged: a reply takes only its own turn's chunks, by an id the       *)
(*    request carries and every chunk repeats, as AG-UI's client does      *)
(*    with runId. Otherwise a reply takes the next `start` (the Vercel     *)
(*    transport today).                                                    *)
(*  - TagCancel: a cancel names its turn, and an agent acts only on its    *)
(*    own. Otherwise any cancel stops whichever agent hears it.            *)
(*  - Rewind: an attaching agent also sees the cancels published before    *)
(*    its attach, as a rewind or a history read would give it.             *)
(*  - EarlyAttach: an agent subscribes as soon as its request arrives,     *)
(*    while an earlier turn may still be running. Otherwise it subscribes  *)
(*    once its turn may run.                                               *)
(*  - CrossOrder: a subscriber may receive two publishers' messages in     *)
(*    an order other than the channel's. Each publisher's own messages     *)
(*    always arrive in order.                                              *)
(*  - MayFail: an agent can fail at any point before its pipe resolves,    *)
(*    and `error` is published for it, by the agent or by whatever runs    *)
(*    it.                                                                  *)
(*  - MayStop: the user can press Stop.                                    *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS NTurns, Tabs, Tagged, TagCancel, Rewind, EarlyAttach, CrossOrder, MayFail, MayStop

Turns == 1..NTurns
Body == <<"start", "text", "finish">>
Terminal == {"finish", "abort", "error"}

VARIABLES
  log,       \* the channel's messages, in channel order
  nextTurn,  \* the id the next turn posted gets
  ag,        \* ag[k]: the request and agent for turn k
  queue,     \* turns in the order their requests reached the backend
  outbox,    \* outbox[t]: the turns of cancels tab t has published, not yet on the channel
  reply,     \* reply[t]: the reply tab t's chat transport is handing to useChat
  latest,    \* latest[t]: the latest turn tab t's turn reader has seen
  dlv        \* dlv[t]: the positions in log delivered to tab t

vars == <<log, nextTurn, ag, queue, outbox, reply, latest, dlv>>

Msg(kind, k, pub) == [kind |-> kind, turn |-> k, pub |-> pub]
\* Agents publish as their turn's id; tab t publishes as -t.

TypeOK ==
  /\ nextTurn \in 1..(NTurns + 1)
  /\ \A k \in Turns : ag[k].ph \in {"none", "posted", "queued", "attached", "done"}
  /\ \A t \in Tabs : reply[t].st \in {"none", "waiting", "reading", "ended"}

Init ==
  /\ log = <<>>
  /\ nextTurn = 1
  /\ ag = [k \in Turns |-> [ph |-> "none", sent |-> 0, sig |-> FALSE, by |-> 0, from |-> 0, out |-> ""]]
  /\ queue = <<>>
  /\ outbox = [t \in Tabs |-> <<>>]
  /\ reply = [t \in Tabs |-> [st |-> "none", want |-> 0, got |-> 0, seen |-> {}]]
  /\ latest = [t \in Tabs |-> [turn |-> 0, ended |-> TRUE]]
  /\ dlv = [t \in Tabs |-> {}]

-----------------------------------------------------------------------------
(* Tabs                                                                    *)

\* sendMessages: open a reply waiting for its turn, then post the turn. The
\* transport is already reading the channel, so it misses no chunk. useChat
\* sends a turn only when no reply is open.
Send(t) ==
  /\ reply[t].st \in {"none", "ended"}
  /\ nextTurn <= NTurns
  /\ reply' = [reply EXCEPT ![t] = [st |-> "waiting", want |-> nextTurn, got |-> 0, seen |-> {}]]
  /\ ag' = [ag EXCEPT ![nextTurn].ph = "posted"]
  /\ nextTurn' = nextTurn + 1
  /\ UNCHANGED <<log, queue, outbox, latest, dlv>>

\* The Stop button: useChat's stop() ends the reply in this tab, and the
\* handler publishes a cancel without waiting for it.
Stop(t) ==
  /\ MayStop
  /\ reply[t].st \in {"waiting", "reading"}
  /\ reply' = [reply EXCEPT ![t].st = "ended"]
  /\ outbox' = [outbox EXCEPT ![t] = Append(@, reply[t].want)]
  /\ UNCHANGED <<log, nextTurn, ag, queue, latest, dlv>>

PublishCancel(t) ==
  /\ outbox[t] # <<>>
  /\ log' = Append(log, Msg("cancel", Head(outbox[t]), -t))
  /\ outbox' = [outbox EXCEPT ![t] = Tail(@)]
  /\ UNCHANGED <<nextTurn, ag, queue, reply, latest, dlv>>

\* Whether tab t can be handed the message at position i next. Tabs read
\* no cancels.
Deliverable(t, i) ==
  /\ i \notin dlv[t]
  /\ log[i].kind # "cancel"
  /\ \A j \in 1..(i - 1) :
        (log[j].kind # "cancel" /\ (~CrossOrder \/ log[j].pub = log[i].pub)) => j \in dlv[t]

\* The turn reader takes one chunk (TurnReader._receive). Without Tagged:
\*  - a `start` ends a reply still reading the previous turn, which ended
\*    without its terminal chunk, and begins a waiting reply;
\*  - any other chunk of the running turn goes to a reading reply, and a
\*    terminal chunk ends the turn and the reply;
\*  - a chunk between turns reaches no reply, except an `error`, which ends
\*    a waiting reply: its agent failed before it streamed anything.
\* With Tagged, a reply takes only chunks of its own turn, and a waiting
\* reply also ends at its own turn's terminal chunk, for a turn stopped
\* before its `start`.
Receive(t, i) ==
  LET m == log[i]
      k == m.turn
      r == reply[t]
      running == ~latest[t].ended
      own == ~Tagged \/ r.want = k
  IN
  /\ Deliverable(t, i)
  /\ dlv' = [dlv EXCEPT ![t] = @ \cup {i}]
  /\ IF m.kind = "start"
       THEN /\ latest' = [latest EXCEPT ![t] = [turn |-> k, ended |-> FALSE]]
            /\ reply' = [reply EXCEPT ![t] =
                 CASE r.st = "reading" /\ running /\ ~Tagged -> [r EXCEPT !.st = "ended"]
                   [] r.st = "waiting" /\ own -> [r EXCEPT !.st = "reading", !.got = k, !.seen = {k}]
                   [] OTHER -> r]
       ELSE /\ latest' = IF running
                           THEN [latest EXCEPT ![t].ended = (m.kind \in Terminal)]
                           ELSE latest
            /\ reply' = [reply EXCEPT ![t] =
                 CASE r.st = "reading" /\ ~Tagged /\ running ->
                        [r EXCEPT !.seen = @ \cup {k}, !.st = IF m.kind \in Terminal THEN "ended" ELSE "reading"]
                   [] r.st = "reading" /\ Tagged /\ r.got = k ->
                        [r EXCEPT !.seen = @ \cup {k}, !.st = IF m.kind \in Terminal THEN "ended" ELSE "reading"]
                   [] r.st = "waiting" /\ Tagged /\ r.want = k /\ m.kind \in Terminal ->
                        [r EXCEPT !.st = "ended"]
                   [] r.st = "waiting" /\ ~Tagged /\ ~running /\ m.kind = "error" ->
                        [r EXCEPT !.st = "ended", !.got = k, !.seen = {k}]
                   [] OTHER -> r]
  /\ UNCHANGED <<log, nextTurn, ag, queue, outbox>>

-----------------------------------------------------------------------------
(* Backend and agents                                                      *)

\* The request for turn k reaches the backend. Requests from different tabs
\* can arrive in either order.
Accept(k) ==
  /\ ag[k].ph = "posted"
  /\ ag' = [ag EXCEPT ![k].ph = "queued"]
  /\ queue' = Append(queue, k)
  /\ UNCHANGED <<log, nextTurn, outbox, reply, latest, dlv>>

Pos(k) == CHOOSE i \in 1..Len(queue) : queue[i] = k

\* The backend runs turns one at a time, in the order their requests arrived.
CanRun(k) == \A i \in 1..(Pos(k) - 1) : ag[queue[i]].ph = "done"

\* A cancel for turn k already on the channel.
EarlierCancel(k) == \E i \in 1..Len(log) : log[i].kind = "cancel" /\ log[i].turn = k

\* The agent subscribes to the channel for cancels, and hears what is
\* published from then on. With Rewind it also reads the cancels published
\* before, before it publishes anything.
Attach(k) ==
  /\ ag[k].ph = "queued"
  /\ EarlyAttach \/ CanRun(k)
  /\ LET rewound == Rewind /\ TagCancel /\ EarlierCancel(k)
     IN ag' = [ag EXCEPT ![k].ph = "attached", ![k].from = Len(log) + 1,
                         ![k].sig = rewound, ![k].by = IF rewound THEN k ELSE 0]
  /\ UNCHANGED <<log, nextTurn, queue, outbox, reply, latest, dlv>>

\* A cancel at position i that agent k hears and acts on.
Hears(k, i) ==
  /\ log[i].kind = "cancel"
  /\ i >= ag[k].from
  /\ ~TagCancel \/ log[i].turn = k

\* The cancel fires the pipe's signal.
Hear(k, i) ==
  /\ ag[k].ph = "attached"
  /\ ~ag[k].sig
  /\ Hears(k, i)
  /\ ag' = [ag EXCEPT ![k].sig = TRUE, ![k].by = log[i].turn]
  /\ UNCHANGED <<log, nextTurn, queue, outbox, reply, latest, dlv>>

\* The pipe publishes the turn's next chunk and waits for its ACK. A
\* publish's position on the channel is fixed by its ACK.
Publish(k) ==
  /\ ag[k].ph = "attached"
  /\ CanRun(k)
  /\ ~ag[k].sig
  /\ ag[k].sent < 3
  /\ log' = Append(log, Msg(Body[ag[k].sent + 1], k, k))
  /\ ag' = [ag EXCEPT ![k].sent = @ + 1]
  /\ UNCHANGED <<nextTurn, queue, outbox, reply, latest, dlv>>

\* The source ends after `finish`, and the pipe resolves.
Finish(k) ==
  /\ ag[k].ph = "attached"
  /\ ag[k].sent = 3
  /\ ~ag[k].sig
  /\ ag' = [ag EXCEPT ![k].ph = "done", ![k].out = "finish"]
  /\ UNCHANGED <<log, nextTurn, queue, outbox, reply, latest, dlv>>

\* The signal fired: the pipe publishes nothing more and rejects, even after
\* `finish`, and the agent publishes `abort`. An agent that heard a cancel
\* before its turn could run starts its pipe once it may, so its `abort`
\* goes out then.
Abort(k) ==
  /\ ag[k].ph = "attached"
  /\ ag[k].sig
  /\ CanRun(k)
  /\ log' = Append(log, Msg("abort", k, k))
  /\ ag' = [ag EXCEPT ![k].ph = "done", ![k].out = "abort"]
  /\ UNCHANGED <<nextTurn, queue, outbox, reply, latest, dlv>>

\* The agent fails, before its pipe has resolved, and `error` is published.
Fail(k) ==
  /\ MayFail
  /\ ag[k].ph = "attached"
  /\ CanRun(k)
  /\ log' = Append(log, Msg("error", k, k))
  /\ ag' = [ag EXCEPT ![k].ph = "done", ![k].out = "error"]
  /\ UNCHANGED <<nextTurn, queue, outbox, reply, latest, dlv>>

-----------------------------------------------------------------------------

Next ==
  \/ \E t \in Tabs : Send(t) \/ Stop(t) \/ PublishCancel(t)
  \/ \E t \in Tabs, i \in 1..Len(log) : Receive(t, i)
  \/ \E k \in Turns : Accept(k) \/ Attach(k) \/ Publish(k) \/ Finish(k) \/ Abort(k) \/ Fail(k)
  \/ \E k \in Turns, i \in 1..Len(log) : Hear(k, i)

Fairness ==
  /\ \A t \in Tabs : WF_vars(PublishCancel(t))
  /\ \A t \in Tabs : WF_vars(\E i \in 1..Len(log) : Receive(t, i))
  /\ \A k \in Turns : WF_vars(Accept(k)) /\ WF_vars(Attach(k)) /\ WF_vars(Publish(k))
                      /\ WF_vars(Finish(k)) /\ WF_vars(Abort(k))
  /\ \A k \in Turns : WF_vars(\E i \in 1..Len(log) : Hear(k, i))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
(* Properties                                                              *)

\* A reply shows the turn its tab posted, not another.
ReplyOwnTurn == \A t \in Tabs : reply[t].got \in {0, reply[t].want}

\* A reply holds the chunks of one turn only.
ReplyPure == \A t \in Tabs : reply[t].seen \subseteq {reply[t].got}

\* A cancel stops only the turn the user stopped.
CancelRightTurn == \A k \in Turns : ag[k].sig => ag[k].by = k

\* A turn the user stopped before its agent subscribed is not run to its end.
NoLostCancel ==
  \A k \in Turns :
    ag[k].out = "finish" =>
      ~\E i \in 1..Len(log) : log[i].kind = "cancel" /\ log[i].turn = k /\ i < ag[k].from

\* Every reply ends: useChat does not stay `submitted` or `streaming`.
RepliesEnd == \A t \in Tabs : reply[t].st \in {"waiting", "reading"} ~> reply[t].st = "ended"

\* Every turn posted ends, with a terminal chunk on the channel.
TurnsEnd == \A k \in Turns : ag[k].ph # "none" ~> ag[k].ph = "done"

=============================================================================
