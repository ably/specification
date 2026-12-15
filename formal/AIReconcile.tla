---------------------------- MODULE AIReconcile ----------------------------
(***************************************************************************)
(* How a page joins the conversation an application stores with what its  *)
(* channel holds, in the 2.0 draft of ably-ai-transport-js. The SDK keeps  *)
(* no conversation, so this follows the pattern its README and its         *)
(* minimal demo give:                                                      *)
(*  - The tab publishes the user's prompt on the channel, then posts it    *)
(*    to the backend with the serial the publish returned.                 *)
(*  - The backend records the prompt and an empty placeholder for its      *)
(*    reply when the request arrives, with the prompt's serial. Once the   *)
(*    reply's pipe resolves, it records the reply and the serial of the    *)
(*    reply's last message. The stored serial only moves forward.         *)
(*  - A reply the agent can't finish gets `abort`, and its placeholder     *)
(*    stays empty.                                                         *)
(*  - A page reads the store, shows what it holds, and attaches the        *)
(*    channel with `rewind` set to the stored serial, or with no rewind    *)
(*    when there is none. It reads every message it then receives: a       *)
(*    prompt is put in the list by id, a `start` opens the reply's stream  *)
(*    and resets its place in the list, and the reply's text goes through  *)
(*    that stream.                                                         *)
(*                                                                         *)
(* A reply is `start`, one text message that one patch appends to, and     *)
(* `finish`. Lengths count the text's deltas.                              *)
(*                                                                         *)
(* Switches:                                                               *)
(*  - Wait: when the next prompt can be sent. "stored": once the previous *)
(*    turn has ended and the backend has recorded it. "ended": once the    *)
(*    previous turn's last message is on the channel, as one tab whose     *)
(*    composer is held while a reply streams. "any": at any time, as a     *)
(*    second tab, or one tab before the reply's first chunk arrives.       *)
(*  - MayAbort: an agent can stop before `finish`, and `abort` is          *)
(*    published.                                                           *)
(*  - Ingest: proposed fix. One writer records the channel into the store  *)
(*    in channel order, and the stored serial only marks a point where no  *)
(*    reply is open. Otherwise the backend records as the demo does.       *)
(*  - RewindAll: proposed fix. A page with no stored serial rewinds the    *)
(*    whole channel. Otherwise it attaches with no rewind.                 *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS NTurns, Pages, Wait, MayAbort, Ingest, RewindAll

Turns == 1..NTurns
Kinds == {"prompt", "start", "text", "patch", "finish", "abort"}
Phases == {"none", "sent", "arrived", "started", "text", "patched",
           "finished", "aborted", "recorded"}
Ended == {"finished", "aborted", "recorded"}

VARIABLES
  log,     \* the channel's messages, in channel order; a serial is a position
  ph,      \* ph[k]: how far turn k has got
  pser,    \* pser[k]: the serial of turn k's prompt
  eser,    \* eser[k]: the serial of turn k's `finish`
  store,   \* the application's store: entries and the serial it rewinds to
  ing,     \* with Ingest: how far the writer has read the channel
  pst,     \* pst[p]: page p's state
  view,    \* view[p]: the messages page p shows, in order
  rew,     \* rew[p]: the serial page p rewinds to; 0 for none
  batch,   \* batch[p]: what the rewind delivers on attach, still to read
  pos,     \* pos[p]: the next message page p receives live
  held,    \* held[p][k]: the text page p's chunk reader holds for turn k
  open     \* open[p]: the turns whose reply stream page p has open

vars == <<log, ph, pser, eser, store, ing, pst, view, rew, batch, pos, held, open>>

Msg(kind, k) == [kind |-> kind, turn |-> k]
Entry(kind, k, len) == [kind |-> kind, turn |-> k, len |-> len]

\* Put an entry in a list by kind and turn: replace it in place, or append.
Upsert(v, e) ==
  IF \E i \in 1..Len(v) : v[i].kind = e.kind /\ v[i].turn = e.turn
  THEN [i \in 1..Len(v) |->
          IF v[i].kind = e.kind /\ v[i].turn = e.turn THEN e ELSE v[i]]
  ELSE Append(v, e)

Has(v, kind, k) == \E i \in 1..Len(v) : v[i].kind = kind /\ v[i].turn = k
LenIn(v, k) ==
  LET is == {i \in 1..Len(v) : v[i].kind = "reply" /\ v[i].turn = k}
  IN IF is = {} THEN 0 ELSE v[CHOOSE i \in is : TRUE].len

\* Turn k's text on the channel up to serial n.
TextUpTo(k, n) == Cardinality({i \in 1..n : log[i].turn = k
                                 /\ log[i].kind \in {"text", "patch"}})
Text(k) == TextUpTo(k, Len(log))
Max(a, b) == IF a >= b THEN a ELSE b

\* Where turn k's text message was created, or 0.
TextAt(k) == LET is == {i \in 1..Len(log) : log[i] = Msg("text", k)}
             IN IF is = {} THEN 0 ELSE CHOOSE i \in is : TRUE

(***************************************************************************)
(* What attaching with rewind = s delivers when the channel holds n        *)
(* messages, as Ably's server does it in one region. It starts after the   *)
(* message with serial s, in channel order. It skips the leading run of    *)
(* updates to messages created at or before s. A message that was patched  *)
(* comes once, as one update with its text so far, at the place of its     *)
(* latest version.                                                         *)
(***************************************************************************)
Delivery(kind, k, how, len) == [kind |-> kind, turn |-> k, how |-> how, len |-> len]

PatchedBy(k, i, n) == \E j \in (i+1)..n : log[j] = Msg("patch", k)
Leading(s, i) == \A j \in (s+1)..i : log[j].kind = "patch" /\ TextAt(log[j].turn) <= s

RewindItem(s, n, i) ==
  LET m == log[i] IN
  CASE m.kind = "text" ->
         IF PatchedBy(m.turn, i, n) THEN <<>>
         ELSE <<Delivery("text", m.turn, "whole", TextUpTo(m.turn, n))>>
    [] m.kind = "patch" ->
         IF Leading(s, i) \/ PatchedBy(m.turn, i, n) THEN <<>>
         ELSE <<Delivery("text", m.turn, "whole", TextUpTo(m.turn, n))>>
    [] OTHER -> <<Delivery(m.kind, m.turn, "whole", 0)>>

RECURSIVE Concat(_, _, _)
Concat(s, n, i) == IF i > n THEN <<>> ELSE RewindItem(s, n, i) \o Concat(s, n, i + 1)

RewindBatch(s, n) == Concat(s, n, s + 1)

Init ==
  /\ log = <<>>
  /\ ph = [k \in Turns |-> "none"]
  /\ pser = [k \in Turns |-> 0]
  /\ eser = [k \in Turns |-> 0]
  /\ store = [entries |-> <<>>, serial |-> 0]
  /\ ing = 0
  /\ pst = [p \in Pages |-> "none"]
  /\ view = [p \in Pages |-> <<>>]
  /\ rew = [p \in Pages |-> 0]
  /\ batch = [p \in Pages |-> <<>>]
  /\ pos = [p \in Pages |-> 1]
  /\ held = [p \in Pages |-> [k \in Turns |-> 0]]
  /\ open = [p \in Pages |-> {}]

PageVars == <<pst, view, rew, batch, pos, held, open>>

(* --- The tab and the backend ------------------------------------------ *)

\* A tab publishes turn k's prompt. Prompts are sent in turn order.
Send(k) ==
  /\ ph[k] = "none"
  /\ k > 1 => ph[k-1] # "none"
  /\ k > 1 /\ Wait = "ended" => ph[k-1] \in Ended
  /\ k > 1 /\ Wait = "stored" =>
       /\ ph[k-1] \in Ended
       /\ IF Ingest THEN ing = Len(log) ELSE ph[k-1] # "finished"
  /\ log' = Append(log, Msg("prompt", k))
  /\ pser' = [pser EXCEPT ![k] = Len(log) + 1]
  /\ ph' = [ph EXCEPT ![k] = "sent"]
  /\ UNCHANGED <<eser, store, ing, PageVars>>

\* The request reaches the backend, which records the prompt and a placeholder.
Arrive(k) ==
  /\ ph[k] = "sent"
  /\ ph' = [ph EXCEPT ![k] = "arrived"]
  /\ store' = IF Ingest THEN store
              ELSE [entries |-> Upsert(Upsert(store.entries, Entry("prompt", k, 0)),
                                       Entry("reply", k, 0)),
                    serial |-> Max(store.serial, pser[k])]
  /\ UNCHANGED <<log, pser, eser, ing, PageVars>>

Publish(k, from, to, kind) ==
  /\ ph[k] = from
  /\ ph' = [ph EXCEPT ![k] = to]
  /\ log' = Append(log, Msg(kind, k))
  /\ eser' = IF kind = "finish" THEN [eser EXCEPT ![k] = Len(log) + 1] ELSE eser
  /\ UNCHANGED <<pser, store, ing, PageVars>>

Start(k)  == Publish(k, "arrived", "started", "start")
Write(k)  == Publish(k, "started", "text", "text")
Append1(k) == Publish(k, "text", "patched", "patch")
Finish(k) == Publish(k, "patched", "finished", "finish")

\* The agent stops early, and `abort` is published. The placeholder stays empty.
Abort(k) ==
  /\ MayAbort
  /\ ph[k] \in {"arrived", "started", "text", "patched"}
  /\ ph' = [ph EXCEPT ![k] = "aborted"]
  /\ log' = Append(log, Msg("abort", k))
  /\ UNCHANGED <<pser, eser, store, ing, PageVars>>

\* The pipe resolved: the backend records the reply and its last serial.
Record(k) ==
  /\ ~Ingest
  /\ ph[k] = "finished"
  /\ ph' = [ph EXCEPT ![k] = "recorded"]
  /\ store' = [entries |-> Upsert(store.entries, Entry("reply", k, Text(k))),
               serial |-> Max(store.serial, eser[k])]
  /\ UNCHANGED <<log, pser, eser, ing, PageVars>>

(* --- With Ingest: one writer records the channel in order -------------- *)

\* Turns whose reply is open after the first n messages.
OpenAt(n) == {k \in Turns : \E i \in 1..n : log[i] = Msg("start", k)
                            /\ ~\E j \in 1..n : log[j].turn = k
                                                /\ log[j].kind \in {"finish", "abort"}}

IngestNext ==
  /\ Ingest
  /\ ing < Len(log)
  /\ LET n == ing + 1
         m == log[n]
         es == store.entries
         es2 == CASE m.kind = "prompt" -> Upsert(es, Entry("prompt", m.turn, 0))
                  [] m.kind = "start" -> Upsert(es, Entry("reply", m.turn, 0))
                  [] m.kind \in {"finish", "abort"} ->
                       Upsert(es, Entry("reply", m.turn, TextUpTo(m.turn, n)))
                  [] OTHER -> es
     IN /\ ing' = n
        /\ store' = [entries |-> es2,
                     serial |-> IF OpenAt(n) = {} THEN n ELSE store.serial]
  /\ UNCHANGED <<log, ph, pser, eser, PageVars>>

(* --- A page ------------------------------------------------------------ *)

\* The page reads the store.
Load(p) ==
  /\ pst[p] = "none"
  /\ pst' = [pst EXCEPT ![p] = "loaded"]
  /\ view' = [view EXCEPT ![p] = store.entries]
  /\ rew' = [rew EXCEPT ![p] = store.serial]
  /\ UNCHANGED <<log, ph, pser, eser, store, ing, batch, pos, held, open>>

\* The channel attaches, with rewind set to the stored serial if there is one.
Attach(p) ==
  /\ pst[p] = "loaded"
  /\ pst' = [pst EXCEPT ![p] = "live"]
  /\ batch' = [batch EXCEPT ![p] =
                 IF rew[p] > 0 THEN RewindBatch(rew[p], Len(log))
                 ELSE IF RewindAll THEN RewindBatch(0, Len(log))
                 ELSE <<>>]
  /\ pos' = [pos EXCEPT ![p] = Len(log) + 1]
  /\ UNCHANGED <<log, ph, pser, eser, store, ing, view, rew, held, open>>

\* The demo's handling of one delivery.
Apply(p, d) ==
  LET k == d.turn IN
  CASE d.kind = "prompt" ->
         /\ view' = [view EXCEPT ![p] = Upsert(@, Entry("prompt", k, 0))]
         /\ UNCHANGED <<held, open>>
    [] d.kind = "start" ->
         /\ view' = [view EXCEPT ![p] = Upsert(@, Entry("reply", k, 0))]
         /\ open' = [open EXCEPT ![p] = @ \cup {k}]
         /\ UNCHANGED held
    [] d.kind = "text" ->
         \* The chunk reader drops a patch to a message it never held whole.
         IF d.how = "patch" /\ held[p][k] = 0
         THEN UNCHANGED <<view, held, open>>
         ELSE LET now == IF d.how = "patch" THEN held[p][k] + 1 ELSE d.len
                  new == now - held[p][k]
              IN /\ held' = [held EXCEPT ![p][k] = now]
                 \* Only an open reply stream takes the new text.
                 /\ view' = IF k \in open[p]
                            THEN [view EXCEPT ![p] =
                                    Upsert(@, Entry("reply", k, LenIn(@, k) + new))]
                            ELSE view
                 /\ UNCHANGED open
    [] OTHER ->
         /\ open' = [open EXCEPT ![p] = @ \ {k}]
         /\ UNCHANGED <<view, held>>

ReadRewind(p) ==
  /\ pst[p] = "live"
  /\ batch[p] # <<>>
  /\ Apply(p, Head(batch[p]))
  /\ batch' = [batch EXCEPT ![p] = Tail(@)]
  /\ UNCHANGED <<log, ph, pser, eser, store, ing, pst, rew, pos>>

ReadLive(p) ==
  /\ pst[p] = "live"
  /\ batch[p] = <<>>
  /\ pos[p] <= Len(log)
  /\ LET m == log[pos[p]] IN
       Apply(p, IF m.kind = "patch" THEN Delivery("text", m.turn, "patch", 0)
                ELSE IF m.kind = "text" THEN Delivery("text", m.turn, "whole", 1)
                ELSE Delivery(m.kind, m.turn, "whole", 0))
  /\ pos' = [pos EXCEPT ![p] = @ + 1]
  /\ UNCHANGED <<log, ph, pser, eser, store, ing, pst, rew, batch>>

Next ==
  \/ \E k \in Turns : Send(k) \/ Arrive(k) \/ Start(k) \/ Write(k) \/ Append1(k)
                      \/ Finish(k) \/ Abort(k) \/ Record(k)
  \/ IngestNext
  \/ \E p \in Pages : Load(p) \/ Attach(p) \/ ReadRewind(p) \/ ReadLive(p)

Spec == Init /\ [][Next]_vars

(* --- Properties -------------------------------------------------------- *)

TypeOK ==
  /\ ph \in [Turns -> Phases]
  /\ pst \in [Pages -> {"none", "loaded", "live"}]
  /\ \A i \in 1..Len(log) : log[i].kind \in Kinds /\ log[i].turn \in Turns

\* Page p has read everything on the channel so far.
CaughtUp(p) == pst[p] = "live" /\ batch[p] = <<>> /\ pos[p] = Len(log) + 1

\* Once a page has caught up, it shows every prompt on the channel, and
\* every reply with the text the channel holds for it.
NothingLost ==
  \A p \in Pages : CaughtUp(p) =>
    \A k \in Turns :
      /\ (\E i \in 1..Len(log) : log[i] = Msg("prompt", k)) => Has(view[p], "prompt", k)
      /\ Text(k) > 0 => LenIn(view[p], k) = Text(k)

\* A page never shows more of a reply than the channel holds.
NoExtraText == \A p \in Pages, k \in Turns : LenIn(view[p], k) <= Text(k)

\* A page shows a reply only after the prompt it answers.
ReplyAfterPrompt ==
  \A p \in Pages : \A i \in 1..Len(view[p]) :
    view[p][i].kind = "reply" =>
      \E j \in 1..(i-1) : view[p][j] = Entry("prompt", view[p][i].turn, 0)

=============================================================================
