---
title: Realtime Channel Pool Features
---

## Overview

This document specifies the realtime channel pool: a pool of publish-only realtime channels, served by a fixed set of realtime clients, for server-side processes that publish from many concurrent operations. Typical users are long-running workers, such as the activity workers of a durable execution framework, that stream output, such as the tokens of a model's response, to Ably channels.

The pool holds several [`RealtimeClient`](../features#RTC1) instances and spreads channel names across them, so that a busy process does not exceed the inbound message rate of one connection. It keeps those clients for the life of the process, so an operation does not wait for a new connection, and client-level state such as the fallback host in use ([RSC15f](../features#RSC15f)) is kept between operations. Every handle on a channel name publishes through the same client while that client is connected, so messages published by consecutive holders of the name keep their order.

The pool is an optional feature. An SDK that provides a realtime client for use on servers may implement it. It is stored separately from the main [features](../features) spec because only server-side SDKs implement it, and because it is built entirely on the public behaviour of `RealtimeClient` and `RealtimeChannel` that the main spec defines.

The key words "must", "must not", "required", "shall", "shall not", "should", "should not", "recommended", "may", and "optional" (whether lowercased or uppercased) in this document are to be interpreted as described in [RFC 2119](https://tools.ietf.org/html/rfc2119).

### Scope {#scope}

- `(RCP1)` This section is non-normative. It summarises what this document does and does not cover.
  - `(RCP1a)` This document specifies the pool object ([RCP4](#RCP4)–[RCP7](#RCP7)), the channel handles it returns ([RCP8](#RCP8)), which client serves each operation ([RCP9](#RCP9)), how the pool reconnects failed clients ([RCP10](#RCP10)), how long the pool keeps its record of a channel name ([RCP11](#RCP11)), and what the pool logs ([RCP12](#RCP12)).
  - `(RCP1b)` A handle can only publish, mutate and read back messages, and publish and delete annotations. It never attaches a channel, so every publish is a transient publish ([RTL6c5](../features#RTL6c5)) and the channel object behind a handle stays in the `INITIALIZED` state. Subscribing, presence, history, LiveObjects and channel options are out of scope; a process that needs them uses a separate client.
  - `(RCP1c)` An SDK may add further methods to the handle, such as methods that create message streams. This document does not specify them. Where such a method holds the channel name beyond the call that creates it, the SDK must count that hold as an operation in flight for the purposes of [RCP11a](#RCP11a), and must document whether [`close`](#RCP6) waits for it.

### Terminology {#terminology}

- `(RCP2)` This section is non-normative. It defines terms used by the rest of this document.
  - `(RCP2a)` A *pool client* is one of the `RealtimeClient` instances that the pool creates and holds. Each pool client has an *index*, its position in the order the pool created it, starting at 0.
  - `(RCP2b)` A *binding* is the pool's record that a channel name is served by a particular pool client. A name with a binding is *bound* to that client. The *bound count* of a pool client is the number of names bound to it.
  - `(RCP2c)` An *operation* is a call to one of the methods of a handle listed in [RCP8b](#RCP8b).
  - `(RCP2d)` An operation is *in flight* from the moment the pool passes it to a channel object until it succeeds or fails.
  - `(RCP2e)` The pool has an internal *pool state*, one of `INITIALIZED`, `OPENING`, `OPEN`, `CLOSING` and `CLOSED`. The pool state is not exposed in the public API. A new pool is `INITIALIZED`.

## Creating a pool {#create}

- `(RCP3)` `createRealtimeChannelPool` function, or an idiomatic constructor for `RealtimeChannelPool`:
  - `(RCP3a)` Takes a first argument of the client options to create every pool client from, in any of the forms that the `RealtimeClient` constructor accepts ([RSC1](../features#RSC1)).
  - `(RCP3b)` Takes an optional second argument of `RealtimeChannelPoolOptions` ([RCP13](#RCP13)).
  - `(RCP3c)` Must validate the `RealtimeChannelPoolOptions` as described in [RCP13](#RCP13), and raise the error described there for an invalid value, before it returns.
  - `(RCP3d)` Must not create a pool client, or open a connection. Pool clients are created by [`open`](#RCP5).
  - `(RCP3e)` Must not modify the client options it is passed.

## RealtimeChannelPool {#realtime-channel-pool}

- `(RCP4)` A `RealtimeChannelPool` exposes the methods `get` ([RCP7](#RCP7)), `open` ([RCP5](#RCP5)) and `close` ([RCP6](#RCP6)). It must not expose its pool clients, their connections, or an aggregate of their connection states.
  - `(RCP4a)` In languages where a method referenced without its receiver loses that receiver, such as JavaScript, `get`, `open` and `close` must be bound to the pool, so that, for example, `const { get } = pool` followed by `get(name)` behaves as `pool.get(name)`.
  - `(RCP4b)` In languages where an asynchronous function does nothing until its result is awaited or scheduled, such as a Python coroutine, `open` and `close` must do the work that [RCP5c2](#RCP5c2) and [RCP6b](#RCP6b) require before they return, rather than when their result is awaited: for example, by starting that work and returning a future or task that is already running. In those clauses, "before `open` first yields to the caller" then means "before `open` returns", and likewise for `close`. An operation ([RCP8b](#RCP8b)) may be such an asynchronous function, in which case it is *called*, for the purposes of [RCP8c](#RCP8c) and [RCP9](#RCP9), when it starts running.
- `(RCP5)` `RealtimeChannelPool#open` function:
  - `(RCP5a)` If `open` has been called before, it must return the outcome of the first call, and take no other action. In SDKs that return a promise or future, it must return the same promise or future as the first call.
  - `(RCP5b)` If the pool state is `CLOSING` or `CLOSED`, `open` must fail with an `ErrorInfo` with `code` 80017 and `statusCode` 400, and take no other action. A pool that has been closed cannot be reopened.
  - `(RCP5c)` Otherwise the pool must transition to the `OPENING` state, then create `RealtimeChannelPoolOptions#size` pool clients, with indexes 0 to `size - 1`, and call `Connection#connect` ([RTN11](../features#RTN11)) on each.
    - `(RCP5c1)` Each pool client must be created from the client options passed to [RCP3a](#RCP3a), as the SDK would create a standalone `RealtimeClient` from them, so that, for example, a pool client declares the same agent ([RSC7d](../features#RSC7d)) as a standalone client of the same SDK. The SDK may add internal options of its own, such as one that tags the client's log lines with its index ([RCP12b](#RCP12b)).
    - `(RCP5c2)` The pool clients must have been created before `open` first yields to the caller, so that an operation called while the pool is `OPENING` has pool clients to resolve ([RCP8d](#RCP8d)). See [RCP4b](#RCP4b) for languages whose asynchronous functions start only when awaited.
  - `(RCP5d)` The pool must then wait until the connection of every pool client is in one of the states `CONNECTED`, `DISCONNECTED`, `SUSPENDED`, `FAILED`, `CLOSING` or `CLOSED`. The state each connection is first seen in, of those states, is that pool client's *opening outcome*.
  - `(RCP5e)` If the pool state is no longer `OPENING` once every pool client has an opening outcome, because `close` was called ([RCP6g](#RCP6g)), `open` must fail with an `ErrorInfo` with `code` 80017 and `statusCode` 400.
  - `(RCP5f)` Otherwise, if the opening outcome of any pool client is `FAILED`, the pool must close itself as `close` does ([RCP6](#RCP6)), wait for that to complete, and then fail `open` with the `Connection#errorReason` of the lowest-indexed pool client whose opening outcome is `FAILED`.
  - `(RCP5g)` Otherwise the pool must transition to the `OPEN` state, and `open` must succeed. A pool client whose opening outcome is `DISCONNECTED` or `SUSPENDED` does not prevent `open` from succeeding; it keeps retrying its connection as a `RealtimeClient` does ([RTN14](../features#RTN14), [RTN15](../features#RTN15)).
  - `(RCP5h)` On transitioning to the `OPEN` state, the pool must schedule a reconnect, as described in [RCP10a](#RCP10a), for every pool client whose connection is then in the `FAILED` state.
- `(RCP6)` `RealtimeChannelPool#close` function:
  - `(RCP6a)` If `close` has been called before, it must return the outcome of the first call, and take no other action. In SDKs that return a promise or future, it must return the same promise or future as the first call.
  - `(RCP6b)` Otherwise the pool must transition to the `CLOSING` state before `close` first yields to the caller, so that an operation called after `close` fails as described in [RCP8c3](#RCP8c3). See [RCP4b](#RCP4b) for languages whose asynchronous functions start only when awaited.
  - `(RCP6c)` The pool must cancel every reconnect it has scheduled ([RCP10](#RCP10)), and must not schedule another, so that a pending reconnect does not keep the process running, or hold resources, once the pool is closed.
  - `(RCP6d)` The pool must wait for every operation in flight to succeed or fail before it closes any pool client.
  - `(RCP6e)` The pool must then call `Connection#close` ([RTN12](../features#RTN12)) on every pool client, and wait until every pool client's connection is in the `CLOSED` or `FAILED` state.
  - `(RCP6f)` The pool must then transition to the `CLOSED` state, and `close` must succeed.
  - `(RCP6g)` `close` may be called in any pool state. If it is called while the pool is `INITIALIZED`, there are no pool clients to wait for or close, and it succeeds once the pool is `CLOSED`. If it is called while the pool is `OPENING`, the pending `open` fails as described in [RCP5e](#RCP5e).
- `(RCP7)` `RealtimeChannelPool#get` function:
  - `(RCP7a)` Takes a single argument, the channel name. It must not accept `ChannelOptions`, since a channel shared by concurrent holders cannot carry options that differ between them.
  - `(RCP7b)` Returns a new `RealtimePublisherChannel` ([RCP8](#RCP8)) for the channel name. Each call returns a distinct handle, which holds the name until it is released ([RCP11](#RCP11)).
  - `(RCP7c)` Must not fail, whatever the pool state. It must not resolve a pool client, create a channel object, or perform any I/O. The pool client that serves a handle is resolved by each operation ([RCP9](#RCP9)).

## RealtimePublisherChannel {#realtime-publisher-channel}

- `(RCP8)` A `RealtimePublisherChannel` is a handle on a channel name obtained from a `RealtimeChannelPool`:
  - `(RCP8a)` `RealtimePublisherChannel#name` attribute: the channel name passed to [`get`](#RCP7).
  - `(RCP8b)` The handle provides the following operations. Each must resolve a pool client as described in [RCP9](#RCP9), call the method of the same name on that client's `RealtimeChannel` for the name, with the arguments the operation was called with, and succeed or fail with that method's outcome:
    - `(RCP8b1)` `publish`, in every form that `RealtimeChannel#publish` accepts ([RTL6i](../features#RTL6i)).
    - `(RCP8b2)` `updateMessage`, `deleteMessage`, `appendMessage` and `patchMessage` ([RTL32](../features#RTL32)).
    - `(RCP8b3)` `getMessage` ([RTL28](../features#RTL28)). Since this makes a REST request ([RSL11](../features#RSL11)), its outcome does not depend on the resolved client's connection state.
    - `(RCP8b4)` `annotations#publish` and `annotations#delete` ([RTAN1](../features#RTAN1), [RTAN2](../features#RTAN2)), on an `annotations` attribute of the handle.
  - `(RCP8c)` An operation must fail, without resolving a pool client or calling any method of a `RealtimeChannel`, in the following cases. The conditions must be checked in this order:
    - `(RCP8c1)` If the handle has been released ([RCP11c](#RCP11c)), with an `ErrorInfo` with `code` 40000 and `statusCode` 400.
    - `(RCP8c2)` If the pool state is `INITIALIZED`, with an `ErrorInfo` with `code` 40000 and `statusCode` 400.
    - `(RCP8c3)` If the pool state is `CLOSING` or `CLOSED`, with an `ErrorInfo` with `code` 80017 and `statusCode` 400.
  - `(RCP8d)` An operation called while the pool is `OPENING` or `OPEN` must proceed as described in [RCP9](#RCP9).
  - `(RCP8e)` In SDKs whose operations return a promise or future, an error raised synchronously by the underlying `RealtimeChannel` method must be surfaced as a failure of the operation's promise or future, rather than raised from the operation call.
  - `(RCP8f)` The handle must not provide any method that attaches or detaches a channel, subscribes to it, or sets its options. The pool must never attach the channel object for a name on any pool client.
  - `(RCP8g)` `RealtimePublisherChannel#release` function: drops this handle's hold on the channel name, as described in [RCP11c](#RCP11c).
  - `(RCP8h)` In languages that provide a protocol for releasing a resource when a scope exits, such as `Symbol.dispose` in JavaScript, `AutoCloseable` in Java or `IDisposable` in .NET, the handle should implement that protocol by calling `RealtimePublisherChannel#release`.

## Client resolution {#client-resolution}

- `(RCP9)` Each operation that proceeds ([RCP8d](#RCP8d)) must resolve the pool client that serves it at the time it is called:
  - `(RCP9a)` If the name is bound to a pool client whose connection state is `CONNECTED`, that client serves the operation. While that client stays connected, every operation on the name, through any handle, goes through the same connection, so messages published by consecutive holders of the name keep their order.
  - `(RCP9b)` Otherwise, if the connection of at least one pool client is `CONNECTED`, the pool must bind the name to the `CONNECTED` pool client with the lowest bound count ([RCP9e](#RCP9e)), and that client serves the operation. If the name was bound to another pool client, it moves as described in [RCP9f](#RCP9f).
  - `(RCP9c)` Otherwise, if the name is bound, the pool client it is bound to serves the operation, and the binding is unchanged.
  - `(RCP9d)` Otherwise the pool must bind the name to the pool client with the lowest bound count among all pool clients ([RCP9e](#RCP9e)), and that client serves the operation.
  - `(RCP9e)` When more than one candidate pool client has the lowest bound count, the pool may choose among them by any means. Choosing at random is recommended.
  - `(RCP9f)` When a name moves from one pool client to another, the pool must decrement the bound count of the client it moves from, and call `Channels#release` ([RTS4](../features#RTS4)) on that client for the name. The channel object is `INITIALIZED` ([RCP8f](#RCP8f)), so it is removed from that client's channels ([RTS4d](../features#RTS4d)). Operations already passed to that client's channel object are unaffected, and succeed or fail according to that client's connection.
  - `(RCP9g)` The pool must not alter how the serving client handles the operation. In particular, the operation meets that client's connection state as described in [RTL6c](../features#RTL6c): it is queued while the connection is `INITIALIZED`, `CONNECTING` or `DISCONNECTED` and `ClientOptions#queueMessages` ([TO3g](../features#TO3g)) is `true`, and otherwise fails as `RealtimeChannel#publish` does in that state.
  - `(RCP9h)` This clause is non-normative. Because every operation resolves its client afresh, an operation that is retried after it failed on a client that was not connected goes to a connected client, if there is one. Messages published on a name either side of a move can arrive out of order, since operations queued on the client the name moved from are sent only once that client reconnects.

## Failed clients {#failed-clients}

- `(RCP10)` A `RealtimeClient` whose connection is `FAILED` does not retry by itself. The pool retries it, so that a long-running process recovers once the cause, such as a revoked key, is fixed:
  - `(RCP10a)` While the pool is `OPEN`, each time the connection of a pool client enters the `FAILED` state, the pool must schedule a reconnect of that client to happen once `RealtimeChannelPoolOptions#failedRetryTimeout` ([RCP13b](#RCP13b)) has elapsed. A reconnect already scheduled for that client must be cancelled and replaced.
  - `(RCP10b)` When a scheduled reconnect is due, if the pool is `OPEN` and the client's connection is still `FAILED`, the pool must call `Connection#connect` ([RTN11](../features#RTN11)) on that client. Otherwise the pool must take no action.
  - `(RCP10c)` The pool must reconnect the existing pool client, and must not replace it with a new `RealtimeClient`.
  - `(RCP10d)` The pool must take no action of its own when a pool client's connection is `DISCONNECTED` or `SUSPENDED`. The client retries its connection as described in [RTN14](../features#RTN14) and [RTN15](../features#RTN15).

## Channel name lifetime {#lifetime}

- `(RCP11)` The pool keeps a record of each channel name that is in use, which holds the name's binding:
  - `(RCP11a)` The record of a name must be kept while any handle on the name is unreleased, or any operation on the name is in flight. So a name used again before an earlier operation on it has completed keeps its binding, and with it the order of its messages.
  - `(RCP11b)` When the record of a name is no longer kept by [RCP11a](#RCP11a), the pool must, if the name is bound, decrement the bound count of the pool client it is bound to and call `Channels#release` ([RTS4](../features#RTS4)) on that client for the name, and then discard the record. A later [`get`](#RCP7) for the name starts a new record, whose operations resolve a client afresh ([RCP9](#RCP9)).
  - `(RCP11c)` `RealtimePublisherChannel#release` ends the hold of the handle it is called on. It must not affect any other handle on the same name. Calling it again on the same handle must take no action.
  - `(RCP11d)` An operation in flight when its handle is released continues, and keeps the record of its name until it succeeds or fails ([RCP11a](#RCP11a)).

## Logging {#logging}

- `(RCP12)` The pool logs its own decisions and transitions, for diagnosis:
  - `(RCP12a)` The pool must log through the log level and log handler of the client options it was created with ([TO3b](../features#TO3b), [TO3c](../features#TO3c)), as its pool clients do.
  - `(RCP12b)` Each line logged by a pool client, and each line the pool logs about one pool client, should identify that client by its index, so that the lines of different pool clients can be told apart.
  - `(RCP12c)` The pool must not include an API key, a token, or a connection key ([RTN9](../features#RTN9)) in any line it logs itself. It should describe an `ErrorInfo` by its `code` and `message` only, since its `cause` may carry content from the application's auth callback.
  - `(RCP12d)` The pool should log, at the level the SDK uses for errors, when the latest connection attempt of every pool client has ended in the `SUSPENDED` or `FAILED` state, so that operations fail, and again when that stops being so. It should judge this on the state each client's latest attempt ended in, so that a reconnect that fails again ([RCP10b](#RCP10b)) does not end the condition.
  - `(RCP12e)` The pool should log when no pool client is `CONNECTED`, so that operations queue, and again when that stops being so.
  - `(RCP12f)` The pool should log the conditions of [RCP12d](#RCP12d) and [RCP12e](#RCP12e) when they change, rather than for each operation they affect.
  - `(RCP12g)` This clause is non-normative. The text of the pool's log lines is SDK-specific, and applications should not parse it.

## Types {#types}

- `(RCP13)` `RealtimeChannelPoolOptions` attributes:
  - `(RCP13a)` `size` integer, default 4: the number of pool clients, and so of connections, that the pool holds.
    - `(RCP13a1)` If `size` is not a whole number of 1 or more, [RCP3](#RCP3) must raise an `ErrorInfo` with `code` 40003 and `statusCode` 400.
  - `(RCP13b)` `failedRetryTimeout` `Duration`, default 30000 milliseconds: how long the pool waits before it reconnects a pool client whose connection has failed ([RCP10a](#RCP10a)).
    - `(RCP13b1)` If `failedRetryTimeout` is not a finite number of 0 or more, [RCP3](#RCP3) must raise an `ErrorInfo` with `code` 40003 and `statusCode` 400.

## Interface Definition {#idl}

The IDL conventions are those of the [main specification](../features#idl).

    createRealtimeChannelPool(ClientOptions | String, RealtimeChannelPoolOptions?) -> RealtimeChannelPool // RCP3

    class RealtimeChannelPoolOptions: // RCP13
      size: Int default 4 // RCP13a
      failedRetryTimeout: Duration default 30000 // RCP13b

    class RealtimeChannelPool: // RCP4
      get(name: String) -> RealtimePublisherChannel // RCP7
      open() => io // RCP5
      close() => io // RCP6

    class RealtimePublisherChannel: // RCP8
      name: String // RCP8a
      annotations: RealtimePublisherAnnotations // RCP8b4
      publish(Message, PublishOptions?) => io PublishResult // RCP8b1
      publish([Message], PublishOptions?) => io PublishResult // RCP8b1
      publish(name: String?, data: Data?, PublishOptions?) => io PublishResult // RCP8b1
      updateMessage(Message, MessageOperation?, PublishOptions?) => io UpdateDeleteResult // RCP8b2
      deleteMessage(Message, MessageOperation?, PublishOptions?) => io UpdateDeleteResult // RCP8b2
      appendMessage(Message, MessageOperation?, PublishOptions?) => io UpdateDeleteResult // RCP8b2
      patchMessage(Message, MessageOperation?, PublishOptions?) => io UpdateDeleteResult // RCP8b2
      getMessage(serialOrMessage: String | Message) => io Message // RCP8b3
      release() // RCP8g, RCP11c

    class RealtimePublisherAnnotations: // RCP8b4
      publish(messageOrSerial: Message | String, OutboundAnnotation) => io // RTAN1
      delete(messageOrSerial: Message | String, OutboundAnnotation) => io // RTAN2
