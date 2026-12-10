---
title: Temporal Integration Features
---

## Overview

This document specifies the Ably Temporal integration: the library that lets [Temporal](https://temporal.io/) workflow code call the Ably REST API. It is under development, and is kept separate from the main [features](../features) spec, as the [Objects](../objects-features) and [Chat](../chat-features) specs are.

The key words "must", "must not", "required", "shall", "shall not", "should", "should not", "recommended", "may", and "optional" (whether lowercased or uppercased) in this document are to be interpreted as described in [RFC 2119](https://tools.ietf.org/html/rfc2119).

### Version {#version}

- `(TMP1)` This document defines version `0.1.0` of the Temporal integration specification. It is a draft: spec points may change meaning without the replacement procedure in `CONTRIBUTING.md` until version `1.0.0`.

### How the integration works {#how}

- `(TMP2)` This clause is non-normative. Temporal workflow code must be deterministic, so it cannot make network requests. The integration has two halves, which run in different places and talk to each other only through Temporal activities:
  - `(TMP2a)` The **workflow side** runs inside workflow code. It offers an API that mirrors the Ably REST client ([RSC1](../features#RSC1)), the `TemporalAblyHttpClient` ([TMPC1](#TMPC1)). It makes no request itself: each operation schedules one Temporal activity, called an **Ably activity**, and resolves with the activity's result.
  - `(TMP2b)` The **worker side** runs on a Temporal worker. It registers the Ably activities ([TMPW1](#TMPW1)), each of which performs one operation with a real Ably REST client that the worker owns, so that credentials never enter workflow code.
  - `(TMP2c)` The **activity contract** ([TMPA1](#TMPA1)) fixes each Ably activity's name, input and result. It is the only interface between the two halves.

### Scope and portability {#scope}

- `(TMP3)` This clause is non-normative. This spec describes the behaviour that every Temporal integration must share, whichever Temporal language SDK (TypeScript, Python, Go, Java, …) it is built on:
  - `(TMP3a)` Spec points that only make sense for one language are marked `[JS]`. An implementation in another language must provide the behaviour they protect by that language's own means, or may omit them where they do not apply.
  - `(TMP3b)` Names of types and methods follow the ably-js implementation. Implementations may adapt them to their language's conventions (for example `get_ably_error_details` in Python), as they do for the rest of the Ably API.
  - `(TMP3c)` Names that cross a process boundary, such as activity names, workflow types, signal names, failure types and the fields of activity inputs and results, must not be adapted: they are part of the activity contract, so that a workflow written with one language's integration can use a worker running another's.
  - `(TMP3d)` Temporal behaviour that the integration relies on, such as how a non-retryable failure stops retries, is assumed and not restated.

## Failures {#failures}

- `(TMPF1)` An **Ably failure** is the Temporal application failure (an `ApplicationFailure` in TypeScript, an `ApplicationError` in Python and Go, an `ApplicationFailure` in Java) that the integration raises for an Ably error:
  - `(TMPF1a)` Its `type` is the string `AblyError`, which the integration must export as the constant `ABLY_ERROR_TYPE`.
  - `(TMPF1b)` Its message is the Ably error's `message`.
  - `(TMPF1c)` Its first detail (`details[0]`) is an `AblyErrorDetails` object ([TMPF2](#TMPF2)) with the error's fields.
- `(TMPF2)` `AblyErrorDetails` has the following fields, encoded as a JSON object:
  - `(TMPF2a)` `code` `Integer` or `null` - the Ably error code. It is `null` when the error has no finite numeric code, such as an error response from a proxy that carried no Ably error code.
  - `(TMPF2b)` `statusCode` `Integer` (optional) - the HTTP status code. It is omitted when the error has no status code greater than zero.
  - `(TMPF2c)` `message` `String` - the error message.
  - `(TMPF2d)` `href` `String` (optional) - a link to documentation for the error code.
  - `(TMPF2e)` `remediation` `String` (optional) - how to fix the error, when the SDK provided one.
  - `(TMPF2f)` `detail` `Dict<String, String>` (optional) - additional details, when the error has any.
- `(TMPF3)` An **invalid-argument failure** is an Ably failure that the workflow side raises for an error it detects in workflow code:
  - `(TMPF3a)` Its details have `code` 40003, `statusCode` 400, a `message` that names the method and the argument at fault, a `remediation`, and an `href` of `https://help.ably.io/error/40003`.
  - `(TMPF3b)` It must be non-retryable, so that a workflow retry policy does not retry it.
  - `(TMPF3c)` It must be raised directly to the workflow code that made the call, not wrapped in an activity failure, and before any activity is scheduled for the call.
  - `(TMPF3d)` This clause is non-normative. Raising an application failure fails the workflow rather than the workflow task. Any other error would fail the workflow task, which Temporal retries without end, although the same code would raise the same error each time.
- `(TMPF4)` `getAblyErrorDetails(error)` returns the Ably error details for an error caught in workflow code or by a Temporal client:
  - `(TMPF4a)` It must follow the `cause` chain from `error`, and return the first detail of the first application failure whose `type` is `AblyError`.
  - `(TMPF4b)` It must return `null` (`undefined` in JavaScript) if that detail is not an object with a `code` that is an integer or `null` and a `message` that is a string.
  - `(TMPF4c)` It must return `null` (`undefined` in JavaScript) if no error in the chain is an application failure of type `AblyError`.
  - `(TMPF4d)` It must stop following the chain after at most 32 errors, so that a cyclic chain does not loop forever.
  - `(TMPF4e)` It must be available from both the workflow side and the worker side of the integration.

## Activity contract {#contract}

- `(TMPA1)` The activity contract is the set of Ably activities, with their names and the shapes of their inputs and results:
  - `(TMPA1a)` Each Ably activity takes at most one argument, its **input**, which is a JSON object, and returns one JSON value, its **result**. The fields of each input are given in [TMPA3](#TMPA3).
  - `(TMPA1b)` Inputs and results must be serialisable by Temporal's default JSON payload converter. A field whose value is absent is omitted.
  - `(TMPA1c)` Binary data crosses the boundary only as described in [TMPB1](#TMPB1).
  - `(TMPA1d)` The integration must export the activity names as `ActivityNames`, keyed by the operation.
- `(TMPA2)` Every Ably activity name starts with `ably.`. The names are:
  - `(TMPA2a)` For channel operations: `ably.channel.publish`, `ably.channel.history`, `ably.channel.status`, `ably.channel.getMessage`, `ably.channel.updateMessage`, `ably.channel.deleteMessage`, `ably.channel.appendMessage`, `ably.channel.patchMessage`, `ably.channel.getMessageVersions`, `ably.channel.presence.get`, `ably.channel.presence.history`, `ably.channel.annotations.publish`, `ably.channel.annotations.delete`, `ably.channel.annotations.get`, `ably.channel.object.get` and `ably.channel.object.publish`.
  - `(TMPA2b)` For client operations: `ably.time`, `ably.request`, `ably.batchPublish` and `ably.batchPresence`.
  - `(TMPA2c)` For push admin operations: `ably.push.admin.` followed by the operation's path under `PushAdmin`, which is one of `publish`, `createApnsBroadcast`, `liveActivity.start`, `liveActivity.update`, `liveActivity.end`, `deviceRegistrations.save`, `deviceRegistrations.get`, `deviceRegistrations.list`, `deviceRegistrations.remove`, `deviceRegistrations.removeWhere`, `channelSubscriptions.save`, `channelSubscriptions.list`, `channelSubscriptions.listChannels`, `channelSubscriptions.remove` and `channelSubscriptions.removeWhere`. An implementation whose REST client lacks the `createApnsBroadcast` or `liveActivity` operations omits their activities.
- `(TMPA3)` The input of each Ably activity has these fields:
  - `(TMPA3a)` Every channel activity has a `channel` field, the channel name.
  - `(TMPA3b)` `ably.channel.publish`: `messages`, an array of messages, and `options`, the publish params ([RSL1l](../features#RSL1l)).
  - `(TMPA3c)` `ably.channel.history`, `ably.channel.presence.get` and `ably.channel.presence.history`: `params`, the query params.
  - `(TMPA3d)` `ably.channel.status`: no other field.
  - `(TMPA3e)` `ably.channel.getMessage`: `serialOrMessage`, a message serial or a message.
  - `(TMPA3f)` `ably.channel.updateMessage`, `ably.channel.deleteMessage`, `ably.channel.appendMessage` and `ably.channel.patchMessage`: `message`, `operation` (a `MessageOperation`) and `options` (the publish params).
  - `(TMPA3g)` `ably.channel.getMessageVersions`: `serialOrMessage` and `params`.
  - `(TMPA3h)` `ably.channel.annotations.publish` and `ably.channel.annotations.delete`: `messageOrSerial` and `annotation`.
  - `(TMPA3i)` `ably.channel.annotations.get`: `messageOrSerial`, and `params`, which is `null` when there are none.
  - `(TMPA3j)` `ably.channel.object.get`: `params`. `ably.channel.object.publish`: `operations`, either one operation or an array of operations, as the caller passed them.
  - `(TMPA3k)` `ably.time`: no input.
  - `(TMPA3l)` `ably.request`: `method`, `path`, `version`, `params`, `body` and `headers`, the arguments of [RSC19](../features#RSC19).
  - `(TMPA3m)` `ably.batchPublish`: `specs`, either one `BatchPublishSpec` or an array of them, as the caller passed them.
  - `(TMPA3n)` `ably.batchPresence`: `channels`, an array of channel names.
  - `(TMPA3o)` `ably.push.admin.publish`: `recipient` and `payload`.
  - `(TMPA3p)` `ably.push.admin.deviceRegistrations.list`, `ably.push.admin.channelSubscriptions.list` and `ably.push.admin.channelSubscriptions.listChannels`: `params`.
  - `(TMPA3q)` Every other push admin activity: `argument`, the operation's single argument.
- `(TMPA4)` A message, presence message or annotation in an input or result is a JSON object whose fields have the names of the wire format ([TM2](../features#TM2), [TP3](../features#TP3), [TAN2](../features#TAN2)). Its `data` is the caller's value, not encoded per [RSL4](../features#RSL4), except that binary data is encoded per [TMPB2](#TMPB2).
- `(TMPA5)` A paginated activity returns a **wire page** ([TMPG1](#TMPG1)). For a related page, the workflow side runs the same activity again with the same input, except that `params` is replaced by the parameters of the link to that page.
- `(TMPA6)` The result of every other activity is the result of the matching REST client operation, as the REST client returns it, encoded per [TMPB4](#TMPB4). An operation that returns nothing has no result.
- `(TMPA7)` This clause is non-normative. The activity contract is stored in workflow histories, and an activity scheduled by one release of the workflow side may run on a worker of another. Changes to it must therefore be readable by both the old and the new code, for example by adding an optional field.

## Binary data {#binary}

- `(TMPB1)` Binary data crosses the activity boundary as Ably's JSON protocol carries it, because Temporal's default payload converter is JSON-based:
  - `(TMPB1a)` In an activity input, binary data is allowed only where [TMPB2](#TMPB2) and [TMPB3](#TMPB3) encode it.
  - `(TMPB1b)` If any other part of an activity input holds a binary value, the workflow side must raise an invalid-argument failure ([TMPF3](#TMPF3)) whose message names the method and the location of the value, such as `messages[0].data.image`.
- `(TMPB2)` The workflow side must encode the binary `data` of each message and annotation that it sends, before sending it:
  - `(TMPB2a)` `data` is replaced by its base64 encoding ([RFC 4648 §4](https://datatracker.ietf.org/doc/html/rfc4648#section-4)), and `base64` is appended to the `encoding` as in [RSL4d1](../features#RSL4d1): `encoding` becomes `base64` if it was absent or empty, and `<encoding>/base64` otherwise.
  - `(TMPB2b)` This applies to the messages of `publish()` and `batchPublish()`, the message of `updateMessage()`, `deleteMessage()`, `appendMessage()` and `patchMessage()`, a message without a serial passed in place of a serial ([TMPN4c](#TMPN4c)), and the annotation of `annotations.publish()` and `annotations.delete()`.
  - `(TMPB2c)` The worker side must pass such `data` and `encoding` to the REST client unchanged, so that Ably decodes the data.
- `(TMPB3)` The workflow side must encode the binary `bytes` of each LiveObjects value that `object.publish()` sends as a base64 string: the `value` of a `mapSet`, and the `data` of each entry of a `mapCreate`. The worker side must decode them back to binary before passing the operations to the REST client.
- `(TMPB4)` The worker side must encode binary data in each activity result:
  - `(TMPB4a)` The binary `data` of each message, presence message and annotation in the result of `history`, `getMessage`, `getMessageVersions`, `presence.get`, `presence.history`, `annotations.get` and `batchPresence` is encoded per [TMPB2a](#TMPB2a).
  - `(TMPB4b)` Any other binary value in a result is replaced by its base64 encoding, without an `encoding`.
- `(TMPB5)` The workflow side must decode the messages, presence messages and annotations in the results of the operations listed in [TMPB4a](#TMPB4a):
  - `(TMPB5a)` If `data` is a string and the last component of `encoding` is `base64`, `data` is replaced by the decoded bytes, and that component is removed from `encoding`.
  - `(TMPB5b)` `encoding` is then `null` if no component remains.
  - `(TMPB5c)` Any other message is returned as it is.
- `(TMPB6)` The workflow side must decode the `bytes` of each value in a full-format `object.get()` result ([RSO2b2](../objects-features#RSO2b2)), at any depth, from base64 strings to binary. It must return a compact-format result as the activity returned it, with any `bytes` as base64 strings.
- `(TMPB7)` The workflow side must return binary values in the result of `request()` as base64 strings.
- `(TMPB8)` Neither side may modify an object that the caller passed in. Encoding and decoding produce copies.
- `(TMPB9)` `[JS]` The workflow side must not depend on `Buffer`, `btoa` or `atob`, which the TypeScript workflow sandbox does not guarantee.

## Workflow client {#client}

- `(TMPC1)` `TemporalAblyHttpClient` is the workflow side's entry point:
  - `(TMPC1a)` Its constructor takes an optional `TemporalAblyHttpClientOptions` ([TMPC2](#TMPC2)).
  - `(TMPC1b)` Constructing it must not schedule an activity or call any API that is only available inside a running workflow, so that it may be constructed when a workflow module is loaded.
  - `(TMPC1c)` It has a `channels` attribute ([TMPN1](#TMPN1)) and a `push` attribute ([TMPH1](#TMPH1)).
  - `(TMPC1d)` It does not provide `stats()`, `auth`, or channel options such as `cipher`.
- `(TMPC2)` `TemporalAblyHttpClientOptions` has the following attributes:
  - `(TMPC2a)` `activityOptions` - the Temporal activity options for the Ably activities.
  - `(TMPC2b)` `localActivityOptions` - when set, each Ably activity runs as a local activity with these options.
  - `(TMPC2c)` `idempotentPublishing` `Boolean` (default `true`) - whether the workflow side derives idempotency keys ([TMPI1](#TMPI1)).
  - `(TMPC2d)` If both `activityOptions` and `localActivityOptions` are set, the constructor must throw the language's standard error for an invalid argument (`TypeError` in JavaScript, `ValueError` in Python), and not an Ably failure, so that it fails the workflow task rather than the workflow.
- `(TMPC3)` Each operation schedules exactly one Ably activity, named per [TMPA2](#TMPA2), with its input per [TMPA3](#TMPA3), and resolves with the activity's result, decoded per [TMPB5](#TMPB5):
  - `(TMPC3a)` It schedules a regular activity with `activityOptions` applied over a default `startToCloseTimeout` of 30 seconds, field by field.
  - `(TMPC3b)` When `localActivityOptions` is set, it schedules a local activity instead, with `localActivityOptions` applied over the same default.
  - `(TMPC3c)` It sets the activity's summary per [TMPC4](#TMPC4), and the summary must override any summary in the options.
  - `(TMPC3d)` If the activity fails, the operation must reject with the failure that Temporal raises for it in workflow code: an activity failure whose cause is the activity's failure, or for a local activity in TypeScript, that failure itself.
- `(TMPC4)` The summary of each Ably activity names the operation, so that the Temporal UI shows it:
  - `(TMPC4a)` For a channel operation, it is the operation's name relative to the channel, a space, and the channel name, such as `publish chat:123` or `presence.get chat:123`.
  - `(TMPC4b)` For `time()`, it is `time`.
  - `(TMPC4c)` For `request()`, it is `request`, a space, the request method in upper case, a space, and the path, such as `request POST /keys`. It must not include the params.
  - `(TMPC4d)` For `batchPublish()`, it is `batchPublish (<n> channels)`, where `<n>` is the number of distinct channel names across the specs. For `batchPresence()`, it is `batchPresence (<n> channels)`, where `<n>` is the length of the `channels` argument. `1 channel` is used in place of `1 channels`.
  - `(TMPC4e)` For a push admin operation, it is `push.admin.` followed by the operation's path, such as `push.admin.deviceRegistrations.save`.
  - `(TMPC4f)` For a related page of a paginated result, it is the summary of the query that returned the first page, followed by a space and `(<relation> page)`, where `<relation>` is `first`, `current` or `next`.
- `(TMPC5)` `TemporalAblyHttpClient#time()` runs `ably.time` and resolves with its result.
- `(TMPC6)` `TemporalAblyHttpClient#request(method, path, version, params, body, headers)`:
  - `(TMPC6a)` If `method` or `path` is not a string, it must raise an invalid-argument failure.
  - `(TMPC6b)` It runs `ably.request` with its arguments, and resolves with a `TemporalAblyHttpPaginatedResponse` ([TMPG4](#TMPG4)).
- `(TMPC7)` `TemporalAblyHttpClient#batchPublish(specOrSpecs)` runs `ably.batchPublish` with `specs` set to the argument, after assigning message IDs to each spec per [TMPI3](#TMPI3) and encoding binary data per [TMPB2](#TMPB2). It resolves with the activity's result.
- `(TMPC8)` `TemporalAblyHttpClient#batchPresence(channels)`:
  - `(TMPC8a)` If `channels` is not an array of strings, it must raise an invalid-argument failure.
  - `(TMPC8b)` It runs `ably.batchPresence`, and resolves with its result, with the presence messages of each success result decoded per [TMPB5](#TMPB5).

## Channels {#channels}

- `(TMPN1)` `TemporalAblyHttpClient#channels` mirrors `Channels` ([RSN1](../features#RSN1)):
  - `(TMPN1a)` `get(name)` returns the channel with that name, creating it if it does not exist. It must return the same object for the same name on the same client.
  - `(TMPN1b)` `get()` must not schedule an activity.
  - `(TMPN1c)` If `get()` is passed channel options, it must raise an invalid-argument failure rather than ignore them, since ignoring a `cipher` would publish in plain text.
- `(TMPN2)` A `TemporalAblyHttpChannel` has the attributes `name`, `presence` ([TMPN7](#TMPN7)), `annotations` ([TMPN8](#TMPN8)) and `object` ([TMPO1](#TMPO1)).
- `(TMPN3)` `TemporalAblyHttpChannel#publish` accepts the forms of [RSL1a](../features#RSL1a), and normalises each to an array of messages:
  - `(TMPN3a)` `publish(name, data, options?)`, where `name` is a string or `null`, sends `[{ name, data }]`.
  - `(TMPN3b)` `publish(message, options?)`, where `message` is a message object, sends `[message]`.
  - `(TMPN3c)` `publish(messages, options?)`, where `messages` is an array, sends `messages`.
  - `(TMPN3d)` Any other first argument must raise an invalid-argument failure.
  - `(TMPN3e)` It assigns message IDs per [TMPI2](#TMPI2), encodes binary data per [TMPB2](#TMPB2), and runs `ably.channel.publish`. The input has an `options` field only when publish params were passed. It resolves with the activity's result, the `PublishResult`.
- `(TMPN4)` A method that takes a message serial or a message (`getMessage`, `getMessageVersions`, and the methods of `annotations`) sends the argument as follows:
  - `(TMPN4a)` A string is sent as it is.
  - `(TMPN4b)` A message whose `serial` is a non-empty string is sent as its serial alone, so that only the serial is recorded in the workflow history.
  - `(TMPN4c)` A message without a serial is sent as a message, with its binary data encoded per [TMPB2](#TMPB2), so that the worker's REST client rejects it with its own error.
  - `(TMPN4d)` Any other value must raise an invalid-argument failure.
- `(TMPN5)` `history(params?)`, `status()`, `getMessage(serialOrMessage)` and `getMessageVersions(serialOrMessage, params?)` run their activities. `history` and `getMessageVersions` resolve with a `TemporalAblyPaginatedResult` ([TMPG2](#TMPG2)). `getMessage` resolves with the message, decoded per [TMPB5](#TMPB5).
- `(TMPN6)` `updateMessage`, `deleteMessage`, `appendMessage` and `patchMessage(message, operation?, options?)`:
  - `(TMPN6a)` If `message` is not an object, or is an array, they must raise an invalid-argument failure.
  - `(TMPN6b)` They send `message` with its binary data encoded per [TMPB2](#TMPB2), `operation` as it is, and `options`.
  - `(TMPN6c)` `updateMessage` and `deleteMessage` add an idempotency key to `options` per [TMPI4](#TMPI4). `appendMessage` and `patchMessage` must send `options` unchanged, per [TMPI5](#TMPI5).
  - `(TMPN6d)` They resolve with the activity's result, the `UpdateDeleteResult`.
- `(TMPN7)` `TemporalAblyHttpChannel#presence` has `get(params?)` and `history(params?)`, which run `ably.channel.presence.get` and `ably.channel.presence.history`, and resolve with a `TemporalAblyPaginatedResult` of presence messages, decoded per [TMPB5](#TMPB5).
- `(TMPN8)` `TemporalAblyHttpChannel#annotations` has the following methods:
  - `(TMPN8a)` `publish(messageOrSerial, annotation)` and `delete(messageOrSerial, annotation)` must raise an invalid-argument failure if `annotation` is not an object, or is an array. Otherwise they assign an annotation ID per [TMPI6](#TMPI6), encode binary data per [TMPB2](#TMPB2), run their activities, and resolve with no value once the activity completes.
  - `(TMPN8b)` `get(messageOrSerial, params)` runs `ably.channel.annotations.get`, and resolves with a `TemporalAblyPaginatedResult` of annotations, decoded per [TMPB5](#TMPB5).

## Objects {#objects}

- `(TMPO1)` `TemporalAblyHttpChannel#object` mirrors `RestObject` ([RSO1](../objects-features#RSO1)), without `generateObjectId`.
- `(TMPO2)` `object.get(params?)` runs `ably.channel.object.get` with `params`, and resolves with the result, decoded per [TMPB6](#TMPB6) when `params.compact` is `false`.
- `(TMPO3)` `object.publish(op, options?)` takes one operation or an array of operations, and an optional `TemporalAblyHttpObjectPublishOptions`:
  - `(TMPO3a)` `TemporalAblyHttpObjectPublishOptions` has one attribute, `idempotentPublishing` `Boolean` (optional). When set, it overrides the client's `idempotentPublishing` for this call.
  - `(TMPO3b)` If `op` is not an object, or any element of an array `op` is not an object, it must raise an invalid-argument failure that names the operation, such as `operations[1]`.
  - `(TMPO3c)` It validates the operations per [TMPI7](#TMPI7), assigns operation IDs, and encodes `bytes` per [TMPB3](#TMPB3).
  - `(TMPO3d)` It runs `ably.channel.object.publish` with `operations` in the form the caller passed: a single operation for a single operation, and an array for an array. It resolves with the activity's result.

## Push {#push}

- `(TMPH1)` `TemporalAblyHttpClient#push` has an `admin` attribute that mirrors `PushAdmin` ([RSH1](../features#RSH1)), with `deviceRegistrations`, `channelSubscriptions` and, where the REST client has it, `liveActivity`. Each method runs the push admin activity of the same path ([TMPA2c](#TMPA2c)). It does not need the REST client's Push plugin.
- `(TMPH2)` Methods whose argument must be an object must raise an invalid-argument failure, naming the argument, when it is not an object or is an array:
  - `(TMPH2a)` `publish(recipient, payload)`: both `recipient` and `payload`.
  - `(TMPH2b)` `createApnsBroadcast(options)`, `liveActivity.start(params)`, `liveActivity.update(params)` and `liveActivity.end(params)`: the argument. `liveActivity.start` also requires `params.recipient` to be an object.
  - `(TMPH2c)` `deviceRegistrations.save(device)`, `deviceRegistrations.removeWhere(params)`, `channelSubscriptions.save(subscription)`, `channelSubscriptions.remove(subscription)` and `channelSubscriptions.removeWhere(params)`: the argument.
- `(TMPH3)` `deviceRegistrations.get(deviceIdOrDetails)` and `deviceRegistrations.remove(deviceIdOrDetails)` send their argument as follows:
  - `(TMPH3a)` A string is sent as it is.
  - `(TMPH3b)` A `DeviceDetails` whose `id` is a non-empty string is sent as its `id` alone.
  - `(TMPH3c)` A `DeviceDetails` without an `id` is sent as it is, so that the worker's REST client rejects it with its own error.
  - `(TMPH3d)` Any other value must raise an invalid-argument failure.
- `(TMPH4)` `deviceRegistrations.list(params)`, `channelSubscriptions.list(params)` and `channelSubscriptions.listChannels(params)` resolve with a `TemporalAblyPaginatedResult` ([TMPG2](#TMPG2)). Their items are not decoded.
- `(TMPH5)` The other methods resolve with the activity's result, or with no value for an operation that returns none.

## Pagination {#pagination}

- `(TMPG1)` A **wire page** is the result of a paginated activity. It is a JSON object with these fields:
  - `(TMPG1a)` `items` - the page's items, encoded per [TMPB4](#TMPB4).
  - `(TMPG1b)` `links` - an object with a field for each of the `first`, `current` and `next` links that the response's `Link` header has ([TG1](../features#TG1)). Each field is the link's query parameters, as an object of strings.
  - `(TMPG1c)` The worker side must take the parameters from the `Link` header as the REST client does for `PaginatedResult#first`, `#current` and `#next`, so that running the activity with them requests the same page as those methods would.
- `(TMPG2)` A `TemporalAblyPaginatedResult` mirrors `PaginatedResult` ([TG1](../features#TG1)):
  - `(TMPG2a)` `items` is the page's items. It is empty if the wire page has none.
  - `(TMPG2b)` `hasNext()` returns `true` if the wire page has a `next` link, and `isLast()` returns the opposite. Neither schedules an activity.
  - `(TMPG2c)` `next()` runs the query's activity again for the `next` link ([TMPA5](#TMPA5)), and resolves with the next page. If there is no `next` link, it must resolve with `null` without scheduling an activity.
  - `(TMPG2d)` `first()` and `current()` run the query's activity again for the `first` or `current` link. If the wire page has no such link, they must reject with an Ably failure with `code` 40400 and `statusCode` 404, without scheduling an activity.
- `(TMPG3)` The result of `ably.request` is a wire page with these additional fields: `statusCode`, `success`, `errorCode`, `errorMessage`, `headers`, and `errorDetail` when the response has one, as in `HttpPaginatedResponse` ([HP1](../features#HP1)). The worker side must resolve, not fail, for an error response from Ably, as [RSC19e](../features#RSC19e) does.
- `(TMPG4)` A `TemporalAblyHttpPaginatedResponse` is a `TemporalAblyPaginatedResult` with the additional fields of [TMPG3](#TMPG3):
  - `(TMPG4a)` `errorCode` and `errorMessage` are `null` when the wire page has none. `headers` is empty when the wire page has none.
  - `(TMPG4b)` A related page is fetched with a `GET` request to the same path, with the same `version` and `headers`, the link's parameters as `params`, and no body.

## Idempotency {#idempotency}

- `(TMPI1)` When idempotent publishing is enabled, the workflow side derives an idempotency key for each call that would otherwise have none, so that Ably deduplicates a retried activity:
  - `(TMPI1a)` Each key must be a version 4 UUID drawn from a random source that Temporal makes deterministic for the workflow, so that the key is the same on every replay of the workflow, and so on every attempt of the activity.
  - `(TMPI1b)` Each call that needs a key must draw a new one.
  - `(TMPI1c)` The keys should be drawn from a random source that is separate from the one that workflow code itself uses, so that adding or removing an Ably call does not change the random values that the workflow's own code sees.
  - `(TMPI1d)` `[JS]` The keys are drawn from the named random stream `ably.temporal.messageIds` (`getRandomStream`, `@temporalio/workflow` 1.18.0 or later). On an earlier version, a call that needs a key must throw a `TypeError` that names the version required, which fails the workflow task until the worker is upgraded.
  - `(TMPI1e)` When idempotent publishing is disabled, no key is derived, and every call is sent with the IDs and keys the caller set, if any.
- `(TMPI2)` For `channel.publish()`, if idempotent publishing is enabled, there is at least one message, and no message has a non-empty `id`, each message is sent with the `id` `<base>:<index>`, where `<base>` is the call's key and `<index>` is the message's position from 0. Otherwise the messages are sent with the IDs they have.
- `(TMPI3)` For `batchPublish()`, [TMPI2](#TMPI2) applies to each spec separately, with a key of its own:
  - `(TMPI3a)` A spec whose `messages` is a single message object is treated as an array of that message, and is sent as a single message object.
  - `(TMPI3b)` A spec whose `messages` is neither an array nor an object is sent as it is.
- `(TMPI4)` For `updateMessage()` and `deleteMessage()`, if idempotent publishing is enabled and the publish params have no `idempotencyKey`, the params are sent with the call's key as their `idempotencyKey` ([RSL15f](../features#RSL15f)). A caller's `idempotencyKey` is sent as it is.
- `(TMPI5)` `appendMessage()` and `patchMessage()` must not add an idempotency key, because Ably applies a retried append again even when the retry has the same key.
- `(TMPI6)` For `annotations.publish()` and `annotations.delete()`, if idempotent publishing is enabled and the annotation has no non-empty `id`, the annotation is sent with the `id` `<base>:0`.
- `(TMPI7)` For `object.publish()`, idempotent publishing is enabled when the call's `idempotentPublishing` option is `true`, or when it is unset and the client's is `true`:
  - `(TMPI7a)` If it is enabled and no operation has a non-empty `id`, and any operation cannot be deduplicated, the call must raise an invalid-argument failure that names the first such operation, before any activity is scheduled.
  - `(TMPI7b)` An operation cannot be deduplicated if it has a `mapCreate` or a `counterCreate` field, or if its `path` is a string that contains `*`.
  - `(TMPI7c)` Otherwise, if it is enabled and no operation has a non-empty `id`, each operation is sent with the `id` `<base>:<index>`.
  - `(TMPI7d)` This clause is non-normative. Ably rejects an ID on a create at a path, and on a wildcard path, because it expands such an operation into several object messages. When it discards a retried create as a duplicate, it responds with the ID of an object that it did not create. Ably needs every operation in a call to have an ID, or none, so one such operation applies to the whole call.
- `(TMPI8)` This clause is non-normative. The worker's REST client may also assign IDs ([RSL1k1](../features#RSL1k1)). It assigns them once per attempt, so they deduplicate a retry to a fallback host within one attempt, but not a retried activity.

## Worker {#worker}

- `(TMPW1)` `AblyHttpPlugin` is a Temporal worker plugin that registers the Ably activities:
  - `(TMPW1a)` Its constructor takes an `AblyHttpPluginOptions` with one attribute, `clientOptions` (`ClientOptions`, [TO1](../features#TO1)).
  - `(TMPW1b)` If `clientOptions` is not an object, or is an array, the constructor must throw the language's standard error for an invalid argument.
  - `(TMPW1c)` It creates one REST client from `clientOptions`, which only its activities use, and registers the activities of [TMPW2](#TMPW2) with it.
  - `(TMPW1d)` The client it creates must abandon each request in progress, and try no further host, once Temporal cancels the activity that made the request or times its attempt out ([TMPW6](#TMPW6)).
  - `(TMPW1e)` The plugin's name is `AblyHttpPlugin`.
- `(TMPW2)` `createActivities(client)` returns the Ably activities, keyed by their names, implemented with `client`, so that an application can register them without the plugin:
  - `(TMPW2a)` Each activity performs the REST client operation named by the activity on the channel named by `channel`, if any, with the arguments from its input ([TMPA3](#TMPA3)), and returns the operation's result per [TMPA6](#TMPA6).
  - `(TMPW2b)` A paginated activity returns a wire page ([TMPG1](#TMPG1)). The push admin list activities pass empty params when the input has none.
  - `(TMPW2c)` `ably.channel.object.publish` decodes `bytes` per [TMPB3](#TMPB3) before passing the operations to the REST client.
- `(TMPW3)` The activities should release each channel from the REST client's `Channels` ([RSN4](../features#RSN4)) once no activity on the worker is using it, so that the client does not keep a channel for every name the worker has used.
- `(TMPW4)` When the REST client fails with an Ably `ErrorInfo`, the activity must fail with an Ably failure ([TMPF1](#TMPF1)) for it:
  - `(TMPW4a)` The failure must be retryable if the error has no status code, a status code of 500 or above, a status code of 408 or 429, or the code 40170 (a failed `authUrl` or `authCallback`).
  - `(TMPW4b)` Otherwise the failure must be non-retryable.
  - `(TMPW4c)` An error is an Ably `ErrorInfo` if it has a numeric `code` and a string `message`. The check should be structural, since the error may come from another copy of the SDK.
  - `(TMPW4d)` Any other error must be raised unchanged, so that Temporal retries it per the retry policy.
  - `(TMPW4e)` `[JS]` The original error is kept as the failure's `cause`.
- `(TMPW5)` While an activity waits for its REST client operation, and its activity info has a `heartbeatTimeout` greater than zero, it must heartbeat every half of the `heartbeatTimeout`. An activity without a `heartbeatTimeout` must not heartbeat.
- `(TMPW6)` If Temporal has cancelled the activity, or timed its attempt out, when the operation fails, the activity must fail with the cancellation rather than with an Ably failure.
- `(TMPW7)` On an attempt after the first, the activity must log a warning when Ably may apply the call more than once:
  - `(TMPW7a)` For `ably.channel.appendMessage`, `ably.channel.patchMessage`, `ably.push.admin.publish`, `ably.push.admin.createApnsBroadcast`, `ably.push.admin.liveActivity.start` and `ably.push.admin.liveActivity.update`, it logs a warning with the attribute `reason` set to `operation is not idempotent`.
  - `(TMPW7b)` For `ably.channel.publish`, `ably.batchPublish`, `ably.channel.annotations.publish`, `ably.channel.annotations.delete` and `ably.channel.object.publish`, if any message, annotation or operation in the input lacks a non-empty string `id`, it logs a warning with `reason` set to `no message IDs or idempotencyKey`.
  - `(TMPW7c)` For `ably.channel.updateMessage` and `ably.channel.deleteMessage`, if `options` lacks a non-empty string `idempotencyKey`, it logs a warning with `reason` set to `no message IDs or idempotencyKey`.
  - `(TMPW7d)` For the activities of [TMPW7b](#TMPW7b) and [TMPW7c](#TMPW7c) that have every ID or key, if more than 120000 milliseconds have passed since the activity was first scheduled, it logs a warning with the attribute `elapsedMs`, since Ably's deduplication window may have passed.
  - `(TMPW7e)` Other activities must not log a warning on a retry.
- `(TMPW8)` The activities' log lines must go to the activity context's logger, and each message must start with `Ably: `. They must not include client options, credentials, message or presence data, extras, client IDs, message IDs, idempotency keys, push recipients or payloads, channel names, the message of an Ably error, or the path, params, headers or body of a `request()`.
