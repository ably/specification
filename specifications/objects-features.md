---
title: Objects Features
---

## Overview

This document outlines the feature specification for the Objects feature, including both its Realtime entry point ([RealtimeObject](#realtime-objects)) and its REST entry point ([RestObject](#rest-object)). It is currently under development and stored separately from the main specification to simplify the initial implementation of the feature in other SDKs. Once completed, it will be moved to the main [features](../features) spec.

Objects feature enables clients to store shared data as "objects" on a channel. When an object is updated, changes are automatically propagated to all subscribed clients in realtime, ensuring each client always sees the latest state.

### RestObject {#rest-object}

- `(RSO1)` `RestObject` is the entry point for object operations performed by a REST client:
  - `(RSO1a)` There is one `RestObject` instance per `RestChannel`, accessed via the [`RestChannel#object`](../features#RSL16) attribute.
  - `(RSO1b)` The `LiveObjects` plugin that provides [`RealtimeObject`](#realtime-objects) for realtime channels also provides `RestObject` for REST channels; see [PC5](../features#PC5).
- `(RSO2)` `RestObject#get` function:
  - `(RSO2a)` Expects the following arguments:
    - `(RSO2a1)` `params` `RestObjectGetParams` (optional) - the request parameters, with the following fields:
      - `(RSO2a1a)` `objectId` `String` (optional) - the identifier of the object to fetch. If omitted, the channel object is used as the target
      - `(RSO2a1b)` `path` `String` (optional) - a sub-path within the target, evaluated relative to the channel object or the specified `objectId`. The library must treat the value opaquely; see [RSO6](#RSO6)
      - `(RSO2a1c)` `compact` `Boolean` (optional, default `true`) - selects the response format
  - `(RSO2b)` The return type depends on `params.compact`:
    - `(RSO2b1)` When `params.compact` is `true` or omitted, returns a `RestObjectGetCompactResult` ([RSO8](#RSO8))
    - `(RSO2b2)` When `params.compact` is `false`, returns a `RestObjectGetFullResult` ([RSO9](#RSO9))
  - `(RSO2c)` Sends a `GET` request to `/channels/{channelName}/object`, with `/{objectId}` appended only if `params.objectId` is provided. The `objectId` path segment must be percent-encoded per [RFC 3986 §2.1](https://datatracker.ietf.org/doc/html/rfc3986#section-2.1).
  - `(RSO2d)` The `params.path` and `params.compact` fields, if provided, must be sent as URL query string parameters.
  - `(RSO2e)` The response body must be decoded per [RSC8](../features#RSC8).
  - `(RSO2f)` When `params.compact` is `true` or omitted, the decoded response body must be returned to the caller verbatim. The library must perform no further structural transformation or decoding.
  - `(RSO2g)` When `params.compact` is `false`, the library must decode the response as follows. Let `wireNode` be the decoded response body:
    - `(RSO2g1)` If `wireNode` has a `map` field, return a `RestLiveMap` ([RSO14](#RSO14)). Each `map.entries[key].data` must be recursively decoded by re-applying the rules of [RSO2g](#RSO2g) to the entry value
    - `(RSO2g2)` If `wireNode` has a `counter` field, return a `RestLiveCounter` ([RSO15](#RSO15)) without further decoding
    - `(RSO2g3)` Otherwise, treat `wireNode` as an [`ObjectData`](../features#OD1) leaf and decode it per [OD5](../features#OD5)
    - `(RSO2g4)` Unrecognized object shapes or `ObjectData` fields must be passed through to the caller unmodified, in accordance with [RSF1](../features#RSF1)
  - `(RSO2h)` The library must not perform client-side validation of `params.objectId` or `params.path` content; any server-returned error must be surfaced to the caller as a rejected `ErrorInfo`.
- `(RSO3)` `RestObject#publish` function:
  - `(RSO3a)` Expects the following arguments:
    - `(RSO3a1)` `op` `RestObjectOperation` ([RSO5](#RSO5)) or `RestObjectOperation[]` - a single operation or an array of operations to publish
  - `(RSO3b)` The return type is a `RestObjectPublishResult` ([RSO10](#RSO10)).
  - `(RSO3c)` When `op` is an array, all operations must be sent in a single server request.
  - `(RSO3d)` Constructs the wire payload for each operation as follows:
    - `(RSO3d1)` If the operation includes a `mapCreate.semantics` field, the library must encode the semantics value per [OMP2](../features#OMP2). If the value is unrecognized, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003
    - `(RSO3d2)` Any [`ObjectData`](../features#OD1) values reachable from the operation must be encoded per [OD4](../features#OD4). This applies at least to `mapSet.value` and to the `data` field of each entry in `mapCreate.entries`
    - `(RSO3d3)` The `id`, `objectId`, and `path` fields of the operation, if provided by the caller, must be preserved verbatim in the wire payload
    - `(RSO3d4)` The library must not include an explicit [`ObjectOperationAction`](../features#OOP2) `action` field in the wire payload; the action is inferred from the operation-specific field that is set
  - `(RSO3e)` Sends a `POST` request to `/channels/{channelName}/object` with the encoded operations as a JSON array body, encoded per [RSC8](../features#RSC8).
  - `(RSO3f)` The library must not auto-generate `RestObjectOperation.id` values. The [`idempotentRestPublishing`](../features#TO3n) option ([RSL1k1](../features#RSL1k1)) does not apply to `RestObject#publish`.
  - `(RSO3g)` The library must not perform client-side validation of operation targeting (combinations of `objectId` and `path`); any server-returned error must be surfaced to the caller as a rejected `ErrorInfo`.
  - `(RSO3h)` The library must not enforce a client-side limit on the number of operations in a batch; any size limit is server-enforced and surfaced via the response as a rejected `ErrorInfo`.
- `(RSO4)` `RestObject#generateObjectId` function:
  - `(RSO4a)` Expects the following arguments:
    - `(RSO4a1)` `createBody` `RestObjectGenerateIdBody` ([RSO12](#RSO12)) - a body containing either a `mapCreate` or a `counterCreate` field
  - `(RSO4b)` The return type is a `RestObjectGenerateIdResult` ([RSO11](#RSO11)). The library performs no I/O for this function: the returned values are computed locally and are intended to be supplied by the caller to a subsequent `mapCreateWithObjectId` ([RSO5d](#RSO5d)) or `counterCreateWithObjectId` ([RSO5h](#RSO5h)) operation.
  - `(RSO4c)` If neither `createBody.mapCreate` nor `createBody.counterCreate` is provided, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003.
  - `(RSO4d)` The `type` argument for [RTO14](#RTO14) is `map` if `createBody.mapCreate` was provided, or `counter` if `createBody.counterCreate` was provided.
  - `(RSO4e)` Constructs the JSON-encoded `initialValue` string as follows. The `initialValue` is always carried as a JSON string regardless of the connection's negotiated transport format, so encoding must use the JSON protocol rules from [OD4d](../features#OD4d):
    - `(RSO4e1)` If `createBody.mapCreate` was provided:
      - `(RSO4e1a)` The library must encode `createBody.mapCreate.semantics` per [OMP2](../features#OMP2). If the value is unrecognized, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003
      - `(RSO4e1b)` For each entry in `createBody.mapCreate.entries`, the library must encode the entry's `data` value per [OD4d](../features#OD4d)
      - `(RSO4e1c)` The library must produce a JSON-string representation of the resulting body, equivalent to [RTO11f15](#RTO11f15)
    - `(RSO4e2)` If `createBody.counterCreate` was provided, the library must produce a JSON-string representation of the body, equivalent to [RTO12f13](#RTO12f13)
  - `(RSO4f)` Generates a unique string `nonce`, as described in [RTO11f6](#RTO11f6).
  - `(RSO4g)` Retrieves the current server time as described in [RTO16](#RTO16).
  - `(RSO4h)` Constructs an `objectId` as described in [RTO14](#RTO14), passing the `type` from [RSO4d](#RSO4d), the `initialValue` from [RSO4e](#RSO4e), the `nonce` from [RSO4f](#RSO4f), and the server time from [RSO4g](#RSO4g).
  - `(RSO4i)` Returns a `RestObjectGenerateIdResult` containing the `objectId`, `nonce`, and `initialValue`.
  - `(RSO4j)` Two invocations with the same `createBody` produce different `objectId` and `nonce` values, because `nonce` is freshly generated per call ([RSO4f](#RSO4f)) and feeds into the `objectId` derivation ([RTO14](#RTO14)).
  - `(RSO4k)` The `initialValue` is deterministic for a given `createBody`: identical input produces identical output. This follows from the encoding procedure in [RSO4e](#RSO4e), which depends only on the input.
- `(RSO5)` `RestObjectOperation` is the public input type accepted by [`RestObject#publish`](#RSO3). It is a tagged union of operation payloads:
  - `(RSO5a)` Common fields available on every `RestObjectOperation`:
    - `(RSO5a1)` `id` `String` (optional) - per-operation message ID for idempotent publishing; see [RSO3f](#RSO3f)
    - `(RSO5a2)` `objectId` `String` (optional) - targets a specific object by ID
    - `(RSO5a3)` `path` `String` (optional) - targets one or more objects by their location in the channel object; see [RSO6](#RSO6)
  - `(RSO5b)` Each `RestObjectOperation` must include exactly one of the operation-specific body fields defined in [RSO5c](#RSO5c) through [RSO5i](#RSO5i).
    - `(RSO5b1)` If a caller-supplied `RestObjectOperation` has zero, or more than one, of these body fields set, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003 before sending any HTTP request.
  - `(RSO5c)` `mapCreate` operation - creates a new map. Body type is `RestObjectMapCreate`:
    - `(RSO5c1)` `semantics` `ObjectsMapSemantics` enum ([OMP2](../features#OMP2))
    - `(RSO5c2)` `entries` `Dict<String, RestObjectMapEntry>` ([RSO13](#RSO13)) - the initial entries for the map
    - `(RSO5c3)` The `objectId` common field ([RSO5a2](#RSO5a2)) must not be set; the `path` common field ([RSO5a3](#RSO5a3)) is optional. If `path` is also omitted, the operation creates a standalone object whose identifier is returned in the response.
  - `(RSO5d)` `mapCreateWithObjectId` operation - creates a new map using a client-supplied object ID generated via [`generateObjectId`](#RSO4). Body type is `RestObjectCreateWithObjectId`:
    - `(RSO5d1)` `initialValue` `String` - the JSON-encoded initial value used when generating the `objectId`. The caller must use the value returned by [`generateObjectId`](#RSO4) unchanged
    - `(RSO5d2)` `nonce` `String` - the nonce used when generating the `objectId`. The caller must use the value returned by [`generateObjectId`](#RSO4) unchanged
    - `(RSO5d3)` The `objectId` common field ([RSO5a2](#RSO5a2)) must be set to the `objectId` value returned by the [`generateObjectId`](#RSO4) call that produced `initialValue` and `nonce`; the `path` common field ([RSO5a3](#RSO5a3)) must not be set.
  - `(RSO5e)` `mapSet` operation - sets a key in an existing map. Body type is `RestObjectMapSet`:
    - `(RSO5e1)` `key` `String` - the key to set
    - `(RSO5e2)` `value` `PublishObjectData` ([RSO7](#RSO7)) - the value to assign to the key
    - `(RSO5e3)` Exactly one of the `objectId` ([RSO5a2](#RSO5a2)) or `path` ([RSO5a3](#RSO5a3)) common fields must be set.
  - `(RSO5f)` `mapRemove` operation - removes a key from an existing map. Body type is `RestObjectMapRemove`:
    - `(RSO5f1)` `key` `String` - the key to remove
    - `(RSO5f2)` Exactly one of the `objectId` ([RSO5a2](#RSO5a2)) or `path` ([RSO5a3](#RSO5a3)) common fields must be set.
  - `(RSO5g)` `counterCreate` operation - creates a new counter. Body type is `RestObjectCounterCreate`:
    - `(RSO5g1)` `count` `Number` - the initial value of the counter
    - `(RSO5g2)` The `objectId` common field ([RSO5a2](#RSO5a2)) must not be set; the `path` common field ([RSO5a3](#RSO5a3)) is optional. If `path` is also omitted, the operation creates a standalone object whose identifier is returned in the response.
  - `(RSO5h)` `counterCreateWithObjectId` operation - creates a new counter using a client-supplied object ID generated via [`generateObjectId`](#RSO4). Body type and field constraints (including the targeting rules of [RSO5d3](#RSO5d3)) are the same as [RSO5d](#RSO5d).
  - `(RSO5i)` `counterInc` operation - changes the value of an existing counter by a signed `Number` amount. Body type is `RestObjectCounterInc`:
    - `(RSO5i1)` `number` `Number` - the amount to add to the counter (use a negative value to decrement)
    - `(RSO5i2)` Exactly one of the `objectId` ([RSO5a2](#RSO5a2)) or `path` ([RSO5a3](#RSO5a3)) common fields must be set.
  - `(RSO5j)` For plain `mapCreate` ([RSO5c](#RSO5c)) and `counterCreate` ([RSO5g](#RSO5g)) operations, the server generates the `objectId` and returns it in [`RestObjectPublishResult.objectIds`](#RSO10c). This differs from the realtime client, where the client library generates the `objectId` locally per [RTO14](#RTO14) for objects created from [`LiveMap`](#RTLMV1) and [`LiveCounter`](#RTLCV1) value types before publishing the create operation. The `mapCreateWithObjectId` ([RSO5d](#RSO5d)) and `counterCreateWithObjectId` ([RSO5h](#RSO5h)) operations provide equivalent client-side ID generation for REST callers via [`RestObject#generateObjectId`](#RSO4), which is useful when a batch needs to reference newly-created objects by ID before the server has assigned them.
- `(RSO6)` The library must pass caller-supplied `path` strings (in [`RestObject#get`](#RSO2) `params` and in [`RestObjectOperation`](#RSO5)) to the server without modification or normalization. Path semantics are server-defined.
- `(RSO7)` `PublishObjectData` is the user-facing leaf value type used in [`RestObjectOperation`](#RSO5) fields that carry a leaf value, such as the `value` field of [`mapSet`](#RSO5e) and the `data` field of each entry in `mapCreate.entries` ([RSO5c2](#RSO5c2)). Exactly one of the following typed fields must be set:
  - `(RSO7a)` `string` `String`
  - `(RSO7b)` `number` `Number`
  - `(RSO7c)` `boolean` `Boolean`
  - `(RSO7d)` `bytes` `Binary`
  - `(RSO7e)` `json` `JsonObject | JsonArray`
  - `(RSO7f)` `objectId` `String` - a reference to an existing object by its ID
- `(RSO8)` `RestObjectGetCompactResult` is the return type of [`RestObject#get`](#RSO2) when `params.compact` is `true` or omitted. The library returns the decoded response body verbatim per [RSO2f](#RSO2f); the shape and value formats are server-defined and are not transformed by the library.
- `(RSO9)` `RestObjectGetFullResult` is the return type of [`RestObject#get`](#RSO2) when `params.compact` is `false`. It is one of:
  - `(RSO9a)` `RestLiveMap` ([RSO14](#RSO14)), returned when the response body has a `map` field per [RSO2g1](#RSO2g1)
  - `(RSO9b)` `RestLiveCounter` ([RSO15](#RSO15)), returned when the response body has a `counter` field per [RSO2g2](#RSO2g2)
  - `(RSO9c)` A decoded [`ObjectData`](../features#OD1) leaf, returned when the response is a typed leaf value per [RSO2g3](#RSO2g3). The library must return an `ObjectData` instance with:
    - `(RSO9c1)` The [`objectId`](../features#OD2a) field unset. (If the response carried an object reference, the result would instead be a `RestLiveMap` ([RSO9a](#RSO9a)), `RestLiveCounter` ([RSO9b](#RSO9b)), or unrecognized-object fallback ([RSO9d](#RSO9d)).)
    - `(RSO9c2)` Values decoded per [OD5](../features#OD5): in particular, `bytes` holds a native `Binary` value rather than a Base64-encoded string, and any JSON-encoded payload appears as the parsed `JsonObject` or `JsonArray` rather than as a JSON-encoded string
  - `(RSO9d)` For object types unrecognized by the library, an object containing at minimum `{ objectId: String }`, with additional fields passed through unmodified per [RSF1](../features#RSF1)
- `(RSO10)` `RestObjectPublishResult` is the return type of [`RestObject#publish`](#RSO3). Its attributes are:
  - `(RSO10a)` `messageId` `String`
  - `(RSO10b)` `channel` `String`
  - `(RSO10c)` `objectIds` `Array<String>` - the identifiers of the objects affected by the operations
- `(RSO11)` `RestObjectGenerateIdResult` is the return type of [`RestObject#generateObjectId`](#RSO4). Its attributes are:
  - `(RSO11a)` `objectId` `String` - the generated object identifier
  - `(RSO11b)` `nonce` `String` - the nonce used to derive the `objectId`; the caller passes this verbatim into the matching [RSO5d](#RSO5d) or [RSO5h](#RSO5h) operation
  - `(RSO11c)` `initialValue` `String` - the JSON-encoded initial value used to derive the `objectId`; the caller passes this verbatim into the matching [RSO5d](#RSO5d) or [RSO5h](#RSO5h) operation
- `(RSO12)` `RestObjectGenerateIdBody` is the argument type for [`RestObject#generateObjectId`](#RSO4). Exactly one of the following fields must be set:
  - `(RSO12a)` `mapCreate` `RestObjectMapCreate` ([RSO5c](#RSO5c))
  - `(RSO12b)` `counterCreate` `RestObjectCounterCreate` ([RSO5g](#RSO5g))
- `(RSO13)` `RestObjectMapEntry` is the user-facing entry type used in `RestObjectMapCreate.entries` ([RSO5c2](#RSO5c2)). Its attributes are:
  - `(RSO13a)` `data` `PublishObjectData` ([RSO7](#RSO7))
- `(RSO14)` `RestLiveMap` is the full-format representation of a map object returned by [`RestObject#get`](#RSO2) with `params.compact` set to `false`. Its attributes are:
  - `(RSO14a)` `objectId` `String` - the identifier of the map object
  - `(RSO14b)` `map.semantics` `ObjectsMapSemantics` ([OMP2](../features#OMP2)) - the conflict-resolution semantics. Unrecognized server values must be preserved per [RSF1](../features#RSF1)
  - `(RSO14c)` `map.entries` `Dict<String, RestLiveMapEntry>` ([RSO16](#RSO16))
- `(RSO15)` `RestLiveCounter` is the full-format representation of a counter object returned by [`RestObject#get`](#RSO2) with `params.compact` set to `false`. Its attributes are:
  - `(RSO15a)` `objectId` `String` - the identifier of the counter object
  - `(RSO15b)` `counter.data.number` `Number` - the current value of the counter
- `(RSO16)` `RestLiveMapEntry` is the entry type used in `RestLiveMap.map.entries` ([RSO14c](#RSO14c)). Its attributes are:
  - `(RSO16a)` `data` `RestObjectGetFullResult` ([RSO9](#RSO9)) - recursively decoded per [RSO2g](#RSO2g)

### RealtimeObject {#realtime-objects}

- `(RTO1)` This clause has been replaced by [RTO23](#RTO23).
  - `(RTO1a)` This clause has been replaced by [RTO23a](#RTO23a).
  - `(RTO1b)` This clause has been replaced by [RTO23b](#RTO23b).
  - `(RTO1c)` This clause has been replaced by [RTO23c](#RTO23c).
  - `(RTO1d)` This clause has been replaced by [RTO23d](#RTO23d).
- `(RTO23)` `RealtimeObject#get` function:
  - `(RTO23a)` Requires the `OBJECT_SUBSCRIBE` channel mode to be granted per [RTO2](#RTO2)
  - `(RTO23b)` This clause has been replaced by [RTO23e](#RTO23e)
  - `(RTO23e)` Perform the *ensure-active-channel* procedure ([RTL33](../features#RTL33)) on the underlying `RealtimeChannel`. If the procedure fails, the `get` function must reject with the same `ErrorInfo` that caused the procedure to fail
  - `(RTO23c)` If the [RTO17](#RTO17) sync state is not `SYNCED`, waits for the sync state to transition to `SYNCED`
    - `(RTO23c1)` If the channel enters the `DETACHED`, `SUSPENDED`, or `FAILED` state while waiting for the sync state to transition to `SYNCED`, the `get` operation must fail with an `ErrorInfo` error with `code` `92008`, a `statusCode` of `400`, a `message` stating that the object could not be retrieved due to the channel entering the respective state whilst waiting for objects sync to complete, and `cause` set to the `RealtimeChannel.errorReason` if it is set. This applies regardless of the state the channel transitioned from (for example, a channel that enters `FAILED` from `SUSPENDED` must also fail the waiting `get` operation), and mirrors [RTO20e1](#RTO20e1), the equivalent failure for `publishAndApply`
  - `(RTO23d)` Returns a new `PathObject` ([RTPO1](#RTPO1)) with `path` ([RTPO2a](#RTPO2a)) set to an empty list and `root` ([RTPO2b](#RTPO2b)) set to the `InternalLiveMap` with id `root` from the internal `ObjectsPool`
  - `(RTO23f)` In typed SDKs the returned `PathObject` is of static type `LiveMapPathObject` per [RTTS6d](#RTTS6d)
- `(RTO11)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11a)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11a1)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11b)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11c)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11d)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11e)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11f)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f1)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f2)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f3)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f4)` This clause has been replaced by [RTO11f14](#RTO11f14) as of specification version 6.0.0.
      - `(RTO11f4a)` This clause has been replaced by [RTO11f14a](#RTO11f14a) as of specification version 6.0.0.
      - `(RTO11f4b)` This clause has been replaced by [RTO11f14b](#RTO11f14b) as of specification version 6.0.0.
      - `(RTO11f4c)` This clause has been replaced by [RTO11f14c](#RTO11f14c) as of specification version 6.0.0.
        - `(RTO11f4c1)` This clause has been replaced by [RTO11f14c1](#RTO11f14c1) as of specification version 6.0.0.
          - `(RTO11f4c1a)` This clause has been replaced by [RTO11f14c1a](#RTO11f14c1a) as of specification version 6.0.0.
          - `(RTO11f4c1b)` This clause has been replaced by [RTO11f14c1b](#RTO11f14c1b) as of specification version 6.0.0.
          - `(RTO11f4c1c)` This clause has been replaced by [RTO11f14c1c](#RTO11f14c1c) as of specification version 6.0.0.
          - `(RTO11f4c1d)` This clause has been replaced by [RTO11f14c1d](#RTO11f14c1d) as of specification version 6.0.0.
          - `(RTO11f4c1e)` This clause has been replaced by [RTO11f14c1e](#RTO11f14c1e) as of specification version 6.0.0.
          - `(RTO11f4c1f)` This clause has been replaced by [RTO11f14c1f](#RTO11f14c1f) as of specification version 6.0.0.
        - `(RTO11f4c2)` This clause has been replaced by [RTO11f14c2](#RTO11f14c2) as of specification version 6.0.0.
    - `(RTO11f14)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11f14a)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11f14b)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11f14c)` This clause has been replaced by [RTLMV3](#RTLMV3).
        - `(RTO11f14c1)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1a)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1b)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1c)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1d)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1e)` This clause has been replaced by [RTLMV3](#RTLMV3).
          - `(RTO11f14c1f)` This clause has been replaced by [RTLMV3](#RTLMV3).
        - `(RTO11f14c2)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f5)` This clause has been replaced by [RTO11f15](#RTO11f15) as of specification version 6.0.0.
    - `(RTO11f15)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11f15a)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11f15b)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f6)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f7)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f8)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f9)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f10)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f11)` This clause has been replaced by [RTO11f16](#RTO11f16) as of specification version 6.0.0.
    - `(RTO11f12)` This clause has been replaced by [RTO11f17](#RTO11f17) as of specification version 6.0.0.
    - `(RTO11f13)` This clause has been deleted as of specification version 6.0.0.
    - `(RTO11f16)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f17)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11f18)` This clause has been replaced by [RTLMV4j5](#RTLMV4j5).
  - `(RTO11g)` This clause has been replaced by [RTO11i](#RTO11i)
  - `(RTO11i)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11i1)` This clause has been replaced by [RTLMV3](#RTLMV3).
  - `(RTO11h)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11h1)` This clause has been deleted.
    - `(RTO11h2)` This clause has been replaced by [RTLMV3](#RTLMV3).
    - `(RTO11h3)` This clause has been replaced by [RTLMV3](#RTLMV3).
      - `(RTO11h3a)` This clause has been deleted.
      - `(RTO11h3b)` This clause has been deleted.
      - `(RTO11h3c)` This clause has been deleted.
      - `(RTO11h3d)` This clause has been replaced by [RTLMV3](#RTLMV3).
- `(RTO12)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12a)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12a1)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12b)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12c)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12d)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12e)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12f)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f1)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f2)` This clause has been replaced by [RTO12f12](#RTO12f12) as of specification version 6.0.0.
      - `(RTO12f2a)` This clause has been replaced by [RTO12f12a](#RTO12f12a) as of specification version 6.0.0.
      - `(RTO12f2b)` This clause has been replaced by [RTO12f12b](#RTO12f12b) as of specification version 6.0.0.
    - `(RTO12f12)` This clause has been replaced by [RTLCV3](#RTLCV3).
      - `(RTO12f12a)` This clause has been replaced by [RTLCV3](#RTLCV3).
      - `(RTO12f12b)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f3)` This clause has been replaced by [RTO12f13](#RTO12f13) as of specification version 6.0.0.
    - `(RTO12f13)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f4)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f5)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f6)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f7)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f8)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f9)` This clause has been replaced by [RTO12f14](#RTO12f14) as of specification version 6.0.0.
    - `(RTO12f10)` This clause has been replaced by [RTO12f15](#RTO12f15) as of specification version 6.0.0.
    - `(RTO12f11)` This clause has been deleted as of specification version 6.0.0.
    - `(RTO12f14)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f15)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12f16)` This clause has been replaced by [RTLCV4g5](#RTLCV4g5).
  - `(RTO12g)` This clause has been replaced by [RTO12i](#RTO12i)
  - `(RTO12i)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12i1)` This clause has been replaced by [RTLCV3](#RTLCV3).
  - `(RTO12h)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12h1)` This clause has been deleted.
    - `(RTO12h2)` This clause has been replaced by [RTLCV3](#RTLCV3).
    - `(RTO12h3)` This clause has been replaced by [RTLCV3](#RTLCV3).
      - `(RTO12h3a)` This clause has been deleted.
      - `(RTO12h3b)` This clause has been deleted.
      - `(RTO12h3c)` This clause has been deleted.
      - `(RTO12h3d)` This clause has been replaced by [RTLCV3](#RTLCV3).
- `(RTO2)` Certain object operations may require a specific channel mode to be set on a channel in order to be performed. If a specific channel mode is required by an operation, then:
  - `(RTO2a)` If the channel is in the `ATTACHED` state, the presence of the required channel mode is checked against the set of channel modes granted by the server per [RTL4m](../features#RTL4m) :
    - `(RTO2a1)` If the channel mode is in the set, the operation is allowed
    - `(RTO2a2)` If the channel mode is missing, unless otherwise specified by the operation, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40024, indicating that the operation cannot be performed without the required channel mode
  - `(RTO2b)` Otherwise, a best-effort attempt is made, and the channel mode is checked against the set of channel modes requested by the user per [TB2d](../features#TB2d) :
    - `(RTO2b1)` If the channel mode is in the set, the operation is allowed
    - `(RTO2b2)` If the channel mode is missing, unless otherwise specified by the operation, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40024, indicating that the operation cannot be performed without the required channel mode
- `(RTO25)` Certain object operations may require the *access API preconditions* to be satisfied in order to be performed. If the access API preconditions are required by an operation, then before doing anything else:
  - `(RTO25a)` Require the `OBJECT_SUBSCRIBE` channel mode to be granted per [RTO2](#RTO2)
  - `(RTO25b)` If the channel is in the `DETACHED` or `FAILED` state, throw an `ErrorInfo` error with `statusCode` 400 and `code` 90001
- `(RTO26)` Certain object operations may require the *write API preconditions* to be satisfied in order to be performed. If the write API preconditions are required by an operation, then before doing anything else:
  - `(RTO26a)` Require the `OBJECT_PUBLISH` channel mode to be granted per [RTO2](#RTO2)
  - `(RTO26b)` If the channel is in the `DETACHED`, `FAILED`, or `SUSPENDED` state, throw an `ErrorInfo` error with `statusCode` 400 and `code` 90001
  - `(RTO26c)` If [`echoMessages`](../features#TO3h) client option is `false`, throw an `ErrorInfo` error with `statusCode` 400 and `code` 40000, indicating that `echoMessages` must be enabled for this operation
- `(RTO3)` An internal `ObjectsPool` should be used to maintain the list of objects present on a channel
  - `(RTO3a)` `ObjectsPool` is a `Dict<String, LiveObject>` - a map of `LiveObject`s keyed by [`objectId`](../features#OST2a) string
  - `(RTO3b)` It must always contain an `InternalLiveMap` object with id `root`
    - `(RTO3b1)` Upon initialization of the `ObjectsPool`, create a new `InternalLiveMap` per [RTLM4](#RTLM4) with `objectId` set to `root` and add it to the `ObjectsPool`
- `(RTO4)` When a channel `ATTACHED` `ProtocolMessage` is received, the client library must perform the following actions in order. The `ProtocolMessage` may contain a `HAS_OBJECTS` bit flag (see [TR3](../features#TR3)); note that some of the following actions are conditional on this flag. For transitions to channel states other than `ATTACHED`, see [RTO27](#RTO27).
  - `(RTO4c)` The [RTO17](#RTO17) sync state must transition to `SYNCING` if not already `SYNCING`
  - `(RTO4d)` The `bufferedObjectOperations` list must be cleared without applying any buffered operations
  - `(RTO4a)` If the `HAS_OBJECTS` flag is 1, the server will shortly perform an `OBJECT_SYNC` sequence as described in [RTO5](#RTO5). Note that this does not imply that objects are definitely present on the channel, only that there may be; the `OBJECT_SYNC` message may be empty
  - `(RTO4b)` If the `HAS_OBJECTS` flag is 0 or there is no `flags` field, the sync sequence must be considered complete immediately, and the client library must perform the following actions in order:
    - `(RTO4b1)` All objects except the one with id `root` must be removed from the internal `ObjectsPool`
    - `(RTO4b2)` The data for the `InternalLiveMap` with id `root` must be set to the value described in [RTLM4c](#RTLM4c). Note that the client SDK must not create a new `InternalLiveMap` instance with id `root`; it must only clear the internal data of the existing `InternalLiveMap` with id `root`
      - `(RTO4b2a)` Emit a `LiveMapUpdate` object for the `InternalLiveMap` with ID `root`, with `LiveMapUpdate.update` consisting of entries for the keys that were removed, each set to `removed`, and without populating `LiveMapUpdate.objectMessage`. Only the keys of non-tombstoned entries are reported as `removed`, consistent with the non-tombstoned-visibility rule in [RTLM22b](#RTLM22b): entries that were already tombstoned were not part of the user-visible map data, so their removal is not reported. If no keys were removed (that is, the `root` map was already empty), the computed `LiveMapUpdate.update` contains no changed keys and is therefore a no-op per [RTLM22c](#RTLM22c) ([RTLO4b4b](#RTLO4b4b)), so per [RTLO4b4c1](#RTLO4b4c1) it is not delivered to subscribers.
    - `(RTO4b3)` The `SyncObjectsPool` must be cleared
    - `(RTO4b5)` This clause has been replaced by [RTO4d](#RTO4d)
    - `(RTO4b4)` Perform the actions for objects sync completion as described in [RTO5c](#RTO5c)
- `(RTO5)` The realtime system reserves the right to initiate an objects sync of the objects on a channel at any point once a channel is attached. A server initiated objects sync provides Ably with a means to send a complete list of objects present on the channel at any point
  - `(RTO5d)` If an `OBJECT_SYNC` `ProtocolMessage` is received and [`ObjectMessage.object`](../features#TR4r) is null or omitted, the client library should skip processing that `ProtocolMessage`
  - `(RTO5e)` When an `OBJECT_SYNC` `ProtocolMessage` is received with a `channel` attribute matching the channel name, the [RTO17](#RTO17) sync state must transition to `SYNCING` if not already `SYNCING`. This must occur before performing any [RTO5c](#RTO5c) sync completion actions.
  - `(RTO5a)` When an `OBJECT_SYNC` `ProtocolMessage` is received with a `channel` attribute matching the channel name, the client library must parse the `channelSerial` attribute:
    - `(RTO5a1)` The `channelSerial` is used as the sync cursor and is a two-part identifier: `<sequence id>:<cursor value>`
    - `(RTO5a2)` If a new sequence id is sent from Ably, the client library must treat it as the start of a new objects sync sequence, and any previous in-flight sync must be discarded:
      - `(RTO5a2a)` The `SyncObjectsPool` must be cleared
      - `(RTO5a2b)` This clause has been replaced by [RTO4d](#RTO4d)
    - `(RTO5a3)` If the sequence id matches the previously received sequence id, the client library should continue the sync process
    - `(RTO5a4)` The objects sync sequence for that sequence identifier is considered complete once the cursor is empty; that is when the `channelSerial` looks like `<sequence id>:`
    - `(RTO5a5)` An `OBJECT_SYNC` may also be sent with no `channelSerial` attribute. In this case, the sync data is entirely contained within the `ProtocolMessage`
    - `(RTO5a6)` If the `channelSerial` is present but malformed --- that is, it does not contain the `:` separator required by [RTO5a1](#RTO5a1) and so cannot be split into a `<sequence id>` and a `<cursor value>` --- the client library must handle the `OBJECT_SYNC` as if the `channelSerial` were absent per [RTO5a5](#RTO5a5), and should log a warning
  - `(RTO5b)` This clause has been replaced by [RTO5f](#RTO5f)
  - `(RTO5f)` During the sync sequence, `ObjectMessages` from incoming `OBJECT_SYNC` `ProtocolMessages` must be temporarily stored in the internal `SyncObjectsPool`, keyed by `ObjectMessage.object.objectId`. The `SyncObjectsPool` stores one `ObjectMessage` per `objectId`, which may represent merged state from multiple incoming messages. For each `ObjectMessage` in the incoming `OBJECT_SYNC` `ProtocolMessage`, let `ObjectState` be `ObjectMessage.object`:
    - `(RTO5f3)` If neither `ObjectState.map` nor `ObjectState.counter` is present on the incoming message, log a warning that a state message with an unsupported object type was received and skip the incoming message
    - `(RTO5f1)` If an entry with the given `ObjectState.objectId` does not yet exist in the `SyncObjectsPool`, store the `ObjectMessage`
    - `(RTO5f2)` If an entry with the given `ObjectState.objectId` already exists in the `SyncObjectsPool`, this indicates a partial object state - the server has split a large object across multiple `OBJECT_SYNC` `ProtocolMessages`. The client must merge the partial state into the existing entry based on the object type:
      - `(RTO5f2a)` If `ObjectState.map` is present on the incoming message, merge the map state:
        - `(RTO5f2a1)` If the incoming `ObjectState.tombstone` is `true`, replace the existing entry in the `SyncObjectsPool` with the incoming `ObjectMessage` entirely
        - `(RTO5f2a2)` Otherwise, merge `ObjectState.map.entries` from the incoming message into the existing `ObjectState.map.entries`. During partial sync, no two messages for the same map object contain the same map key, so no conflict resolution is needed
      - `(RTO5f2b)` If `ObjectState.counter` is present on the incoming message, log an error indicating that an unexpected partial object state for a counter was received, and skip the incoming message
  - `(RTO5c)` When the objects sync has completed, the client library must perform the following actions in order:
    - `(RTO5c1)` For each `ObjectMessage` in the `SyncObjectsPool`, let `ObjectState` be `ObjectMessage.object`:
      - `(RTO5c1a)` If an object with `ObjectState.objectId` exists in the internal `ObjectsPool`:
        - `(RTO5c1a1)` Replace the internal data for the object as described in [RTLC6](#RTLC6) or [RTLM6](#RTLM6) depending on the object type, passing in the current `ObjectMessage`
        - `(RTO5c1a2)` Store the `LiveObjectUpdate` object returned by the operation, along with a reference to the updated object
      - `(RTO5c1b)` If an object with `ObjectState.objectId` does not exist in the internal `ObjectsPool`:
        - `(RTO5c1b1)` Create a new `LiveObject` using the data from `ObjectState` and add it to the internal `ObjectsPool`:
          - `(RTO5c1b1a)` If `ObjectState.counter` is present, create a new `InternalLiveCounter` per [RTLC4](#RTLC4) by passing in `ObjectState.objectId` as `objectId`, and then replace its internal data using the current `ObjectMessage` per [RTLC6](#RTLC6)
          - `(RTO5c1b1b)` If `ObjectState.map` is present, create a new `InternalLiveMap` per [RTLM4](#RTLM4) by passing in `ObjectState.objectId` as `objectId`, `ObjectState.map.semantics` as `semantics`, and then replace its internal data using the current `ObjectMessage` per [RTLM6](#RTLM6)
          - `(RTO5c1b1c)` This clause has been deleted (redundant to [RTO5f3](#RTO5f3)).
    - `(RTO5c2)` Remove any objects from the internal `ObjectsPool` for which `objectId`s were not received during the sync sequence
      - `(RTO5c2a)` The object with ID `root` must not be removed from `ObjectsPool`, as per [RTO3b](#RTO3b)
    - `(RTO5c10)` Rebuild every `parentReferences` map ([RTLO3f](#RTLO3f)):
      - `(RTO5c10a)` For each `LiveObject` in the internal `ObjectsPool`, reset its `parentReferences` to the initial value defined in [RTLO3f2](#RTLO3f2)
      - `(RTO5c10b)` For each `InternalLiveMap` in the internal `ObjectsPool`, iterate its `InternalLiveMap#entries` ([RTLM11](#RTLM11)); for each entry whose value is a `LiveObject`, call `addParentReference(parent, key)` on that `LiveObject` per [RTLO4g](#RTLO4g), passing the `InternalLiveMap` as `parent` and the entry's key as `key`
    - `(RTO5c7)` For each previously existing object that was updated as a result of [RTO5c1a](#RTO5c1a), emit the corresponding stored `LiveObjectUpdate` object from [RTO5c1a2](#RTO5c1a2)
    - `(RTO5c6)` `ObjectMessages` stored in the `bufferedObjectOperations` list are applied as described in [RTO9](#RTO9), passing `source` as `CHANNEL`
    - `(RTO5c3)` Clear any stored sync sequence identifiers and cursor values
    - `(RTO5c4)` The `SyncObjectsPool` must be cleared
    - `(RTO5c5)` The `bufferedObjectOperations` list must be cleared
    - `(RTO5c9)` The `appliedOnAckSerials` set ([RTO7b](#RTO7b)) must be cleared. A state sync causes the channel's LiveObjects data to be replaced, so after a state sync the `appliedOnAckSerials` no longer accurately describes which operations have been applied to the channel's LiveObjects data
    - `(RTO5c8)` The [RTO17](#RTO17) sync state must transition to `SYNCED`
- `(RTO27)` When the channel transitions to a state other than `ATTACHED`, the client library must manage the stored objects data as follows (the `ATTACHED` transition is handled by [RTO4](#RTO4); for the effect of these transitions on an in-progress `publishAndApply` or `get`, see [RTO20e1](#RTO20e1) and [RTO23c1](#RTO23c1)):
  - `(RTO27a)` When the channel transitions to the `DETACHED` or `FAILED` state, the current state of the objects data can no longer be known, so the client library must:
    - `(RTO27a1)` For every object in the internal `ObjectsPool`, clear its internal data, resetting it to that of a new empty object of its type (an empty map per [RTLM4c](#RTLM4c), or a counter with `data` `0` per [RTLC4b](#RTLC4b)), without emitting any `LiveObjectUpdate` events. The objects themselves remain in the `ObjectsPool`; only their data is cleared
    - `(RTO27a2)` The `SyncObjectsPool` must be cleared
  - `(RTO27b)` When the channel transitions to any other state (for example `SUSPENDED`, `INITIALIZED`, `ATTACHING`, or `DETACHING`), the client library must retain the stored objects data unchanged. In the `SUSPENDED` case in particular, the connection may still recover and the retained data remains a valid best-effort local copy
- `(RTO6)` Certain object operations may require creating a new object if one does not already exist in the internal `ObjectsPool` for the given `objectId`. This can be done as follows:
  - `(RTO6a)` If an object with `objectId` exists in `ObjectsPool`, do not create a new object
  - `(RTO6b)` The expected type of the object can be inferred from the provided `objectId`:
    - `(RTO6b1)` Split the `objectId` (formatted as `[type]:[hash]&#64;[timestamp]`, see [RTO14c](#RTO14c)) on the separator `:` and parse the first part as the type string
    - `(RTO6b2)` If the parsed type is `map`, create a new `InternalLiveMap` per [RTLM4](#RTLM4) by passing in the `objectId`, and add it to the `ObjectsPool`
    - `(RTO6b3)` If the parsed type is `counter`, create a new `InternalLiveCounter` per [RTLC4](#RTLC4) by passing in the `objectId`, and add it to the `ObjectsPool`
- `(RTO7)` The client library may receive `OBJECT` `ProtocolMessages` in realtime over the channel concurrently with `OBJECT_SYNC` `ProtocolMessages` during the object sync sequence ([RTO5](#RTO5)). Some of the incoming `OBJECT` messages may have already been applied to the objects described in the sync sequence, while others may not. Therefore, the client must buffer `OBJECT` messages during the sync sequence so that it can determine which of them should be applied to the objects once the sync is complete. See [RTO8](#RTO8)
  - `(RTO7a)` The `RealtimeObject` instance has an internal attribute `bufferedObjectOperations`, which is an array of `ObjectMessage` instances. This is used to store the buffered `ObjectMessages`, as described in [RTO8a](#RTO8a).
    - `(RTO7a1)` This array is empty upon `RealtimeObject` initialization
  - `(RTO7b)` The `RealtimeObject` instance has an internal attribute `appliedOnAckSerials`, which is a set of strings. This is used to store the serial values of operations that have been applied upon receipt of an `ACK` but for which the echo has not yet been received.
    - `(RTO7b1)` This set is empty upon `RealtimeObject` initialization
- `(RTO8)` When the library receives a `ProtocolMessage` with an action of `OBJECT`, each member of the `ProtocolMessage.state` array (decoded into `ObjectMessage` objects) is passed to the `RealtimeObject` instance per [RTL1](../features#RTL1). Each `ObjectMessage` from `OBJECT` `ProtocolMessage` (also referred to as an `OBJECT` message) describes an operation to be applied to an object on a channel and must be handled as follows:
  - `(RTO8a)` If the [RTO17](#RTO17) sync state is not `SYNCED`, add the `ObjectMessages` to the internal `bufferedObjectOperations` array
  - `(RTO8b)` Otherwise, apply the `ObjectMessages` as described in [RTO9](#RTO9), passing `source` as `CHANNEL`
- `(RTO9)` `OBJECT` messages can be applied to `RealtimeObject` in the following way:
  - `(RTO9b)` Expects the following arguments:
    - `(RTO9b1)` `ObjectMessage[]` - the list of `ObjectMessages` to apply
    - `(RTO9b2)` `source` `ObjectsOperationSource` - the source of the operation (see [RTO22](#RTO22))
  - `(RTO9a)` For each `ObjectMessage` in the provided list:
    - `(RTO9a1)` If `ObjectMessage.operation` is null or omitted, log a warning indicating that an unsupported object operation message has been received, and discard the current `ObjectMessage` without taking any action
    - `(RTO9a3)` If the `appliedOnAckSerials` set ([RTO7b](#RTO7b)) contains `ObjectMessage.serial`, log a debug or trace message indicating that the operation has already been applied upon receipt of the ACK, remove this value from the set, and discard the current `ObjectMessage` without taking any further action
    - `(RTO9a2)` The `ObjectMessage.operation.action` field (see [`ObjectOperationAction`](../features#OOP2)) determines the type of operation to apply:
      - `(RTO9a2a)` If `ObjectMessage.operation.action` is one of the following: `MAP_CREATE`, `MAP_SET`, `MAP_REMOVE`, `COUNTER_CREATE`, `COUNTER_INC`, `OBJECT_DELETE`, or `MAP_CLEAR`, then:
        - `(RTO9a2a1)` If it does not already exist, create a new `LiveObject` in the internal `ObjectsPool` per [RTO6](#RTO6) using the `objectId` from `ObjectMessage.operation.objectId`
        - `(RTO9a2a2)` Get the `LiveObject` instance from the internal `ObjectsPool` using the `objectId` from `ObjectMessage.operation.objectId`
        - `(RTO9a2a3)` Apply the `ObjectMessage.operation` to the `LiveObject`; see [RTLC7](#RTLC7), [RTLM15](#RTLM15), passing the `source` parameter. The operation returns a boolean indicating whether the operation was successfully applied
        - `(RTO9a2a4)` If `source` is `LOCAL` and [RTO9a2a3](#RTO9a2a3) returned `true`, add `ObjectMessage.serial` to the internal `appliedOnAckSerials` set ([RTO7b](#RTO7b))
      - `(RTO9a2b)` Otherwise, log a warning that an object operation message with an unsupported action has been received, and discard the current `ObjectMessage` without taking any action
- `(RTO10)` The client library must have a process in place to regularly check for objects and map entries that have been tombstoned for a period of time, and release their resources so they can be garbage collected. Tombstoned objects and map entries are retained in memory for a sufficient grace period (at least \>2 minutes) to ensure that no late-arriving operation is mistakenly applied to an object or map entry the client has already "forgotten" about.
  - `(RTO10a)` The check should occur at regular intervals, for example, every 5 minutes
  - `(RTO10b)` The grace period for releasing resources for tombstoned objects and map entries is determined as follows:
    - `(RTO10b1)` It is equal to [`ConnectionDetails.objectsGCGracePeriod`](../features#CD2i) received in the `CONNECTED` `ProtocolMessage`
    - `(RTO10b2)` The grace period value is updated to match the new `ConnectionDetails.objectsGCGracePeriod` value whenever a new `CONNECTED` `ProtocolMessage` is received per [RTN24](../features#RTN24)
    - `(RTO10b3)` A default value of 86,400,000 milliseconds (24 hours) is used if `ConnectionDetails.objectsGCGracePeriod` is not provided
  - `(RTO10c)` On each check interval:
    - `(RTO10c1)` For each `LiveObject` in the `ObjectsPool`:
      - `(RTO10c1a)` Check if the `LiveObject` needs to release any resources, see [RTLM19](#RTLM19)
      - `(RTO10c1b)` If `LiveObject.isTombstone` is `true`, and the difference between the current time and `LiveObject.tombstonedAt` is greater than or equal to the [grace period](#RTO10b), remove the object from the `ObjectsPool` and release resources for the corresponding object entity to allow it to be garbage collected
        - `(RTO10c1b1)` The object with ID `root` must not be removed from `ObjectsPool`, as per [RTO3b](#RTO3b). Note that the `root` object can never become tombstoned per [RTLO4e10](#RTLO4e10), so this exclusion acts as an additional safeguard for the [RTO3b](#RTO3b) invariant
- `(RTO13)` This clause has been deleted (redundant to [RTO11f15](#RTO11f15) and [RTO12f13](#RTO12f13)) as of specification version 6.0.0.
  - `(RTO13a)` This clause has been deleted as of specification version 6.0.0.
    - `(RTO13a1)` This clause has been deleted as of specification version 6.0.0.
  - `(RTO13b)` This clause has been deleted as of specification version 6.0.0.
  - `(RTO13c)` This clause has been deleted as of specification version 6.0.0.
- `(RTO14)` An Object ID can be created in the client library for a new `LiveObject` instance in the following way:
  - `(RTO14a)` Expects the following arguments:
    - `(RTO14a1)` `type` `String` - the type of object this Object ID is generated for. Must be one of `map` or `counter`
    - `(RTO14a2)` `initialValue` `String` - a JSON string representation of the initial value for the object. This protects against Object IDs being reused for create operations with differing content
    - `(RTO14a3)` `nonce` `String` - a random string to ensure uniqueness across clients
    - `(RTO14a4)` `timestamp` `Time` - the current server time. This protects against Object IDs being reused across time
  - `(RTO14b)` Generate a `hash` string for the Object ID:
    - `(RTO14b1)` Generate a SHA-256 digest from a UTF-8 encoded string in the format `[initialValue]:[nonce]`
    - `(RTO14b2)` Base64URL-encode the generated digest. This must follow the URL-safe Base64 encoding as described in [RFC 4648 s.5](https://datatracker.ietf.org/doc/html/rfc4648#section-5), not standard Base64 encoding
  - `(RTO14c)` Return an Object ID in the format `[type]:[hash]&#64;[timestamp]`, where `timestamp` is represented as milliseconds since the epoch
- `(RTO15)` Internal `RealtimeObject#publish` function:
  - `(RTO15a)` Expects the following arguments:
    - `(RTO15a1)` `ObjectMessage[]` - an array of `ObjectMessage` to be published on a channel
  - `(RTO15b)` Must adhere to the same connection and channel state conditions as message publishing, see [RTL6c](../features#RTL6c)
  - `(RTO15c)` Must encode the provided `ObjectMessages` as described in [OM4](../features#OM4)
  - `(RTO15d)` Should validate that the total size of the encoded `ObjectMessages`, calculated as per [OM3](../features#OM3), does not exceed [`maxMessageSize`](#TO3l8). If it does, the client library must reject the publish and throw an `ErrorInfo` error with `statusCode` 400 and `code` 40009
  - `(RTO15e)` Must construct the following `ProtocolMessage`:
    - `(RTO15e1)` Set `ProtocolMessage.action` to `OBJECT`
    - `(RTO15e2)` Set `ProtocolMessage.channel` to the channel name
    - `(RTO15e3)` Set `ProtocolMessage.state` to the encoded `ObjectMessages`
  - `(RTO15f)` Must send the `ProtocolMessage` to the connection
  - `(RTO15g)` Must indicate success or failure of the publish (once `ACKed` or `NACKed`) in the same way as `RealtimeChannel#publish`
  - `(RTO15h)` Upon success, must return the `PublishResult` from the first element of the `ACK`'s `res` array ([TR4s](../features#TR4s)), in the same way as `RealtimeChannel#publish` ([RTL6j](../features#RTL6j))
- `(RTO20)` Internal `RealtimeObject#publishAndApply` function:
  - `(RTO20a)` Expects the following arguments:
    - `(RTO20a1)` `ObjectMessage[]` - an array of `ObjectMessage` to be published on a channel
  - `(RTO20b)` Calls `RealtimeObject#publish` ([RTO15](#RTO15)) with the provided `ObjectMessage[]` and awaits the `PublishResult`. If `publish` fails, rethrow the error and do not proceed
  - `(RTO20c)` If the information needed to apply the operations locally on ACK is not available, this is unexpected incorrect behaviour from the server. Log an error indicating the reason the operations will not be applied locally, and do not proceed with the remaining steps. (The operations have already been published successfully, but cannot be applied locally on ACK; they will instead be applied when the echoed messages are received from the server.) The required information is:
    - `(RTO20c1)` A `siteCode` from [CD2j](../features#CD2j) `ConnectionDetails.siteCode`
    - `(RTO20c2)` A `PublishResult.serials` array with the same length as the provided `ObjectMessage[]` argument
  - `(RTO20d)` Create a list of synthetic inbound `ObjectMessages` as follows. For each `ObjectMessage` in the provided `ObjectMessage[]` argument, paired with the corresponding serial from `PublishResult.serials` at the same index:
    - `(RTO20d1)` If the serial from the `PublishResult` is `null` (indicating that the operation was conflated --- not currently an expected behaviour but we wish to handle it gracefully if the server introduces this behaviour in the future), log a debug or trace message indicating that the operation will not be applied locally because it was not assigned a `serial`, and skip this `ObjectMessage` without adding it to the list
    - `(RTO20d2)` Create a synthetic inbound `ObjectMessage` by copying the outbound `ObjectMessage` and setting:
      - `(RTO20d2a)` `ObjectMessage.serial` to the serial from the `PublishResult`
      - `(RTO20d2b)` `ObjectMessage.siteCode` to the [CD2j](../features#CD2j) `ConnectionDetails.siteCode`
    - `(RTO20d3)` Add the synthetic `ObjectMessage` to the list
    - `(RTO20d4)` Once the iteration over all `ObjectMessages` in the provided argument is complete, if the resulting list of synthetic `ObjectMessages` is empty (for example because every serial from the `PublishResult` was `null` and thus skipped per [RTO20d1](#RTO20d1)), there is nothing to apply locally, so the `publishAndApply` operation completes successfully without performing the [RTO20e](#RTO20e) wait
  - `(RTO20e)` If the [RTO17](#RTO17) sync state is not `SYNCED`, wait for the sync state to transition to `SYNCED`
    - `(RTO20e1)` If the channel enters the `DETACHED`, `SUSPENDED`, or `FAILED` state while waiting for the sync state to transition to `SYNCED`, the `publishAndApply` operation must fail with an `ErrorInfo` error with `code` `92008`, a `statusCode` of `400`, a `message` stating that the operation could not be applied locally due to the channel entering the respective state whilst waiting for objects sync to complete, and `cause` set to the `RealtimeChannel.errorReason` if it is set
  - `(RTO20f)` Apply the synthetic `ObjectMessages` as described in [RTO9](#RTO9), passing `source` as `LOCAL`
- `(RTO16)` Server time can be retrieved using [`RestClient#time`](../features#RSC16)
  - `(RTO16a)` The server time offset can be persisted by the client library and used to calculate the server time without making a request, in a similar way to how it is described in [RSA10k](../features#RSA10k). The persisted offset from either operation can be used interchangeably
- `(RTO17)` The `RealtimeObject` instance must maintain an internal sync state to track the status of synchronising the local objects data with the Ably service.
  - `(RTO17a)` The sync state has type `ObjectsSyncState`, which is an enum with the following cases (note that their descriptions are purely informative; the rules for state transitions are described elsewhere in this specification):
    - `(RTO17a1)` `INITIALIZED` - the initial state when `RealtimeObject` is created
    - `(RTO17a2)` `SYNCING` - in this state, the local copy of objects on the channel is currently being synchronised with the Ably service
    - `(RTO17a3)` `SYNCED` - in this state, the local copy of objects on the channel has been synchronised with the Ably service
  - `(RTO17b)` When the sync state transitions, an event with the `ObjectsEvent` value matching the new state must be emitted to any listeners registered via `RealtimeObject#on` ([RTO18](#RTO18)).
- `(RTO18)` `RealtimeObject#on` function - registers a listener for sync state events
  - `(RTO18a)` Expects the following arguments:
    - `(RTO18a1)` `event` - the event name to listen for, of type `ObjectsEvent` (see [RTO18b](#RTO18b))
    - `(RTO18a2)` `callback` - the event listener function to be called when the event is emitted
  - `(RTO18b)` `ObjectsEvent` is an enum with the following cases:
    - `(RTO18b1)` `SYNCING`: Indicates that the [RTO17](#RTO17) sync state has transitioned to `SYNCING`
    - `(RTO18b2)` `SYNCED`: Indicates that the [RTO17](#RTO17) sync state has transitioned to `SYNCED`
  - `(RTO18c)` Registers the provided listener for the specified event
  - `(RTO18d)` If `on` is called more than once with the same listener and event, the listener is added multiple times to the listener registry. As such, if the same listener is registered twice and an event is emitted once, the listener will be invoked twice
  - `(RTO18e)` When an event is emitted, all registered listeners for that event must be called with no arguments
  - `(RTO18f)` The client library may return a subscription object (or the idiomatic equivalent for the language) as a result of this operation:
    - `(RTO18f1)` The subscription object includes an `off` function
    - `(RTO18f2)` Calling `off` deregisters the listener previously registered by the user via the corresponding `on` call
- `(RTO19)` `RealtimeObject#off` function - deregisters an event listener previously registered via `RealtimeObject#on` ([RTO18](#RTO18)). SDKs whose `on` returns the [RTO18f](#RTO18f) subscription object may omit this function (and any `offAll` variant) in favour of per-subscription deregistration via [RTO18f1](#RTO18f1)
- `(RTO22)` `ObjectsOperationSource` is an internal enum describing the source of an operation being applied:
  - `(RTO22a)` `LOCAL` - an operation that originated locally, being applied upon receipt of the `ACK` from Realtime
  - `(RTO22b)` `CHANNEL` - an operation received over a Realtime channel
- `(RTO24)` Internal `PathObjectSubscriptionRegister` - manages path-based subscriptions for `PathObject#subscribe` ([RTPO19](#RTPO19))
  - `(RTO24a)` The `RealtimeObject` instance maintains a single `PathObjectSubscriptionRegister` that manages all path-based subscriptions for the channel
  - `(RTO24b)` Path-based subscription dispatch: given a `LiveObject` and a `LiveObjectUpdate`, the `PathObjectSubscriptionRegister` must determine which subscriptions should be notified by performing the following actions in order:
    - `(RTO24b1)` Let `pathsToThis` be the set of paths returned by calling `getFullPaths` ([RTLO4f](#RTLO4f)) on the `LiveObject`
    - `(RTO24b2)` For each `pathToThis` in `pathsToThis`:
      - `(RTO24b2a)` Construct an ordered list of candidate paths `candidatePaths`, in order of decreasing preference:
        - `(RTO24b2a1)` The first (most-preferred) candidate is `pathToThis` itself
        - `(RTO24b2a2)` If the `LiveObjectUpdate` is a `LiveMapUpdate`, then for each key in `LiveMapUpdate.update`, append a further candidate consisting of `pathToThis` extended by that key
      - `(RTO24b2b)` For each registered subscription, find the first `eventPath` in `candidatePaths` that the subscription covers per [RTO24c1](#RTO24c1). If no such `eventPath` exists, do nothing for this subscription. Otherwise, call the subscription's listener exactly once with a `PathObjectSubscriptionEvent` that has:
        - `(RTO24b2b1)` `object` - a new `PathObject` ([RTPO1](#RTPO1)) with `path` ([RTPO2a](#RTPO2a)) set to `eventPath` and `root` ([RTPO2b](#RTPO2b)) set to the `InternalLiveMap` with id `root` from the internal `ObjectsPool`
        - `(RTO24b2b2)` `message` - if `LiveObjectUpdate.objectMessage` is populated and its `operation` field is populated, a `PublicAPI::ObjectMessage` derived from `LiveObjectUpdate.objectMessage` per [PAOM3](#PAOM3); otherwise omitted
      - `(RTO24b2c)` If a listener throws an error, the error must be caught and logged without affecting the dispatch to other subscriptions, nor to other `pathToThis` iterations
  - `(RTO24c)` Subscription coverage:
    - `(RTO24c1)` A subscription with subscribed path `subPath` and `depth` option is said to *cover* a path `eventPath` if and only if `subPath` is a prefix of `eventPath` (treating `subPath` as a prefix of itself, so that an exact path match also satisfies this condition), and either `depth` is undefined/null or `eventPath.length - subPath.length + 1 <= depth`
    - `(RTO24c2)` (non-normative) Coverage examples, for a subscription at path `["users"]`:
      - `(RTO24c2a)` With `depth` undefined/null: covers `["users"]`, `["users", "emma"]`, `["users", "emma", "visits"]`, and so on at any depth
      - `(RTO24c2b)` With `depth = 1`: covers `["users"]`; does not cover `["users", "emma"]` or any deeper path
      - `(RTO24c2c)` With `depth = 2`: covers `["users"]` and `["users", "emma"]`; does not cover `["users", "emma", "visits"]` or any deeper path
      - `(RTO24c2d)` With any `depth`: does not cover `["admins"]` or `["userPosts"]`, since the subscription path is not a prefix of either

### LiveObject

- `(RTLO1)` The `LiveObject` represents the common interface and includes shared functionality for concrete object types
- `(RTLO2)` The client library may choose to implement `LiveObject` as an abstract class
- `(RTLO3)` `LiveObject` properties:
  - `(RTLO3a)` protected `objectId` string - an Object ID for this object
    - `(RTLO3a1)` Must be provided and set in the constructor
  - `(RTLO3b)` protected `siteTimeserials` `Dict<String, String>` - a map of [serials](../features#OM2h) keyed by [siteCode](../features#OM2i), representing the last operations applied to this object
    - `(RTLO3b1)` Set to an empty map when the `LiveObject` is initialized, so that any future operation can be applied to this object
  - `(RTLO3c)` protected `createOperationIsMerged` boolean - a flag indicating whether the corresponding `MAP_CREATE` or `COUNTER_CREATE` operation has been applied to this `LiveObject` instance
    - `(RTLO3c1)` Set to `false` when the `LiveObject` is initialized
  - `(RTLO3d)` protected `isTombstone` boolean - a flag indicating whether this object has been tombstoned, i.e. marked for deletion from the objects pool
    - `(RTLO3d1)` Set to `false` when the `LiveObject` is initialized
  - `(RTLO3e)` protected `tombstonedAt` (optional) Time - a timestamp indicating when this object was tombstoned. This property is nullable, and specification points that manipulate this value maintain the invariant that it is non-null if and only if `isTombstone` is `true`
    - `(RTLO3e1)` Set to undefined/null when the `LiveObject` is initialized
  - `(RTLO3f)` protected `parentReferences` `Dict<String, Set<String>>` - tracks which `InternalLiveMap`s in the local `ObjectsPool` currently reference this `LiveObject`, and at which keys they do so. The mapping is keyed by the parent `InternalLiveMap`'s `objectId`, with each value being the set of keys at which that `InternalLiveMap` references this `LiveObject`. Used by `getFullPaths` ([RTLO4f](#RTLO4f)) to determine every path the object currently occupies in the LiveObjects graph
    - `(RTLO3f1)` This mapping is keyed by `objectId` for consistency with the rest of the LiveObjects spec, where references between objects are stored as `objectId`s and resolved via the `ObjectsPool` on demand. Implementations may store a direct reference to the parent `InternalLiveMap` instead — for example to avoid an `ObjectsPool` lookup at each step of `getFullPaths` ([RTLO4f](#RTLO4f)) traversal — provided the observable behaviour is unchanged. Such implementations should be aware that this may introduce reference cycles between `InternalLiveMap`s, and must ensure this does not cause memory leaks
    - `(RTLO3f2)` Set to an empty map when the `LiveObject` is initialized
- `(RTLO4)` `LiveObject` methods:
  - `(RTLO4b)` `subscribe` - subscribes a user to data updates on this `LiveObject` instance
    - `(RTLO4b1)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
    - `(RTLO4b2)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
    - `(RTLO4b3)` A user may provide a listener to subscribe to data updates on this `LiveObject` instance
    - `(RTLO4b4)` An update to `LiveObject` data is communicated by internally emitting a `LiveObjectUpdate` object for this `LiveObject`, or in any other platform-appropriate manner:
      - `(RTLO4b4a)` `LiveObjectUpdate.update` contains the specific information about what was changed on the object. The exact type depends on the object type
      - `(RTLO4b4b)` The `LiveObjectUpdate.noop` internal property can be used to indicate that the update was a no-op
      - `(RTLO4b4d)` `LiveObjectUpdate.objectMessage` is an optional `ObjectMessage` - the source `ObjectMessage` that caused this update, if any
      - `(RTLO4b4e)` The `LiveObjectUpdate.tombstone` internal Boolean property indicates that this update was emitted as a result of this `LiveObject` being tombstoned. It defaults to `false` if not explicitly set
      - `(RTLO4b4c)` When a `LiveObjectUpdate` is emitted:
        - `(RTLO4b4c1)` If `LiveObjectUpdate` is indicated to be a no-op, do nothing
        - `(RTLO4b4c2)` This clause has been replaced by [RTLO4b4c3](#RTLO4b4c3) as of specification version 6.0.0.
        - `(RTLO4b4c3)` Otherwise:
          - `(RTLO4b4c3a)` The registered listener of each subscription created via `LiveObject#subscribe` ([RTLO4b](#RTLO4b)) on this `LiveObject` is called with the `LiveObjectUpdate`
          - `(RTLO4b4c3b)` Perform path-based subscription dispatch as described in [RTO24b](#RTO24b), passing this `LiveObject` and the `LiveObjectUpdate`
          - `(RTLO4b4c3c)` If `LiveObjectUpdate.tombstone` is `true`, after [RTLO4b4c3a](#RTLO4b4c3a) has completed, the library must deregister all listeners on this `LiveObject` that were registered via `LiveObject#subscribe` ([RTLO4b](#RTLO4b))
            - `(RTLO4b4c3c1)` (non-normative) Path-based subscriptions ([RTPO19](#RTPO19)) are unaffected, because their lifetime is tied to the path rather than to this `LiveObject` instance
    - `(RTLO4b5)` This clause has been replaced by [RTLO4b7](#RTLO4b7)
      - `(RTLO4b5a)` This clause has been replaced by [RTLO4b7](#RTLO4b7)
      - `(RTLO4b5b)` This clause has been replaced by [RTLO4b7](#RTLO4b7)
    - `(RTLO4b7)` Returns a [`Subscription`](../features#SUB1) object
    - `(RTLO4b6)` This operation must not have any side effects on `RealtimeObject`, the underlying channel, or their status
  - `(RTLO4c)` This clause has been deleted
    - `(RTLO4c1)` This clause has been deleted
    - `(RTLO4c2)` This clause has been deleted
    - `(RTLO4c3)` This clause has been deleted
    - `(RTLO4c4)` This clause has been deleted
  - `(RTLO4a)` protected `canApplyOperation` - a convenience method used to determine whether the `ObjectMessage.operation` should be applied to this object based on a serial value
    - `(RTLO4a1)` Expects the following arguments:
      - `(RTLO4a1a)` `ObjectMessage`
    - `(RTLO4a2)` Returns a boolean indicating whether the operation should be applied to this object
    - `(RTLO4a3)` Both `ObjectMessage.serial` and `ObjectMessage.siteCode` must be non-empty strings. Otherwise, log a warning that the object operation message has invalid serial values. The client library must not apply this operation to the object
    - `(RTLO4a4)` Get the `siteSerial` value stored for this `LiveObject` in the `siteTimeserials` map using the key `ObjectMessage.siteCode`
    - `(RTLO4a5)` If the `siteSerial` for this `LiveObject` is null or an empty string, return true
    - `(RTLO4a6)` If the `siteSerial` for this `LiveObject` is not an empty string, return true if `ObjectMessage.serial` is greater than `siteSerial` when compared lexicographically
  - `(RTLO4g)` internal `addParentReference(parent, key)` method - records that the `InternalLiveMap` `parent` references this `LiveObject` at `key`
    - `(RTLO4g1)` If `parentReferences` already contains an entry whose key is `parent.objectId`, add `key` to that entry's set
    - `(RTLO4g2)` Otherwise, insert into `parentReferences` a new entry whose key is `parent.objectId` and whose value is a set containing only `key`
  - `(RTLO4h)` internal `removeParentReference(parent, key)` method - removes the recorded reference from `parent` at `key`
    - `(RTLO4h1)` If `parentReferences` does not contain an entry whose key is `parent.objectId`, do nothing
    - `(RTLO4h2)` Otherwise, remove `key` from that entry's set
    - `(RTLO4h3)` If, as a result of [RTLO4h2](#RTLO4h2), that entry's set is empty, remove the entry from `parentReferences`
  - `(RTLO4e)` protected `tombstone` - a convenience method used to tombstone this `LiveObject`. The realtime system reserves the right to tombstone an object (i.e. mark it for deletion from the objects pool) by publishing an `OBJECT_DELETE` operation at any time if the object is orphaned (not a descendant of the root object) or remains uninitialized (no `*_CREATE` operation has been received) for an extended period. Only the realtime system may publish an `OBJECT_DELETE` operation; clients must never send it. This method describes the steps the client library must take when it needs to tombstone an object locally. Eventually, tombstoned objects will be garbage collected following the procedure described in [RTO10](#RTO10)
    - `(RTLO4e1)` Expects the following arguments:
      - `(RTLO4e1a)` `ObjectMessage`
    - `(RTLO4e10)` If `LiveObject.objectId` is `root`, log a warning indicating that an attempt was made to tombstone the `root` object, and return a `LiveObjectUpdate` with `LiveObjectUpdate.noop` set to `true` without performing any of the subsequent steps in this clause. The `root` object must always exist in the `ObjectsPool` per [RTO3b](#RTO3b); it is never orphaned or uninitialized, so the realtime system never publishes an `OBJECT_DELETE` operation or an `ObjectState` with `tombstone` set to `true` targeting it — receiving one indicates a faulty message
    - `(RTLO4e2)` Set `LiveObject.isTombstone` to `true`
    - `(RTLO4e3)` Set `LiveObject.tombstonedAt` to the value calculated per [RTLO6](#RTLO6), using `ObjectMessage.serialTimestamp`
      - `(RTLO4e3a)` This clause has been replaced by [RTLO6a](#RTLO6a)
      - `(RTLO4e3b)` This clause has been replaced by [RTLO6b](#RTLO6b)
        - `(RTLO4e3b1)` This clause has been replaced by [RTLO6b1](#RTLO6b1)
    - `(RTLO4e9)` If the `LiveObject` is an `InternalLiveMap`, then before `InternalLiveMap.data` is reset per [RTLO4e4](#RTLO4e4), for each `ObjectsMapEntry` in `InternalLiveMap.data`:
      - `(RTLO4e9a)` If `ObjectsMapEntry.data.objectId` is populated, fetch the object with this `objectId` from the `ObjectsPool`
      - `(RTLO4e9b)` If the [`RTLO4e9a`](#RTLO4e9a) fetch returned an object, call its [`RTLO4h`](#RTLO4h) `removeParentReference(parent, key)` method, passing this `InternalLiveMap` as `parent` and the iterated entry's key as `key`
    - `(RTLO4e4)` Set the `data` attribute of the `LiveObject` to the value described in [RTLC4b](#RTLC4b) or [RTLM4c](#RTLM4c), depending on the object type
    - `(RTLO4e5)` Compute a `LiveObjectUpdate` representing the data change resulting from this `LiveObject` being tombstoned, by calculating the diff between the `data` value from before [RTLO4e4](#RTLO4e4) was applied (as `previousData`) and the current `data` value (as `newData`), per [RTLC14](#RTLC14) or [RTLM22](#RTLM22), depending on the object type
    - `(RTLO4e6)` Set `LiveObjectUpdate.tombstone` to `true` on the object computed in [RTLO4e5](#RTLO4e5)
    - `(RTLO4e7)` Set `LiveObjectUpdate.objectMessage` on the object computed in [RTLO4e5](#RTLO4e5) to the `ObjectMessage` argument
    - `(RTLO4e8)` Return the `LiveObjectUpdate` object computed in [RTLO4e5](#RTLO4e5)
  - `(RTLO4f)` internal `getFullPaths` function - returns the list of all key-paths from the root `InternalLiveMap` (objectId `root`) to this `LiveObject`. A *key-path* is a list of zero or more keys (the same concept as "path" elsewhere in this spec, e.g. on `PathObject`); we use the term key-path in this clause specifically to distinguish it from the graph-theoretical "simple path" used in [RTLO4f2](#RTLO4f2)
    - `(RTLO4f1)` Which key-paths are returned is determined via a directed graph G defined as follows. The nodes of G are the `LiveObject`s in the `ObjectsPool`. For each `(parent, key)` pair recorded in `child`'s `parentReferences` ([RTLO3f](#RTLO3f)), G has a directed edge from `parent` to `child` labelled `key`
    - `(RTLO4f2)` A *simple path* in G is a sequence of edges visiting each node at most once. Each such path in G from `root` to this `LiveObject` contributes one key-path to the returned list: the list of its edge labels. The empty simple path (which exists only when this `LiveObject` is itself `root`) contributes the empty key-path `[]`
    - `(RTLO4f3)` Each such key-path appears in the returned list exactly once. The order is unspecified
    - `(RTLO4f4)` (non-normative) A typical approach is iterative DFS with an explicit stack: walk upward from this `LiveObject` toward `root` via `parentReferences`, collecting keys along the way and skipping branches that would revisit a node
- `(RTLO5)` An `OBJECT_DELETE` operation can be applied to a `LiveObject` in the following way:
  - `(RTLO5a)` Expects the following arguments:
    - `(RTLO5a1)` `ObjectMessage`
  - `(RTLO5b)` Tombstone the current `LiveObject` using [`LiveObject.tombstone`](#RTLO4e), passing in the `ObjectMessage`
  - `(RTLO5c)` Return the `LiveObjectUpdate` returned by the `LiveObject.tombstone` call performed in [RTLO5b](#RTLO5b)
- `(RTLO6)` A `tombstonedAt` value can be calculated from a provided `serialTimestamp` as follows:
  - `(RTLO6a)` It is equal to `serialTimestamp` if it exists
  - `(RTLO6b)` Otherwise, it is equal to the current time using the local clock
    - `(RTLO6b1)` Log a debug or trace message indicating that `serialTimestamp` was not provided and the local clock is being used instead for the tombstone timestamp

### InternalLiveCounter

- `(RTLC1)` The `InternalLiveCounter` extends `LiveObject`
- `(RTLC2)` Represents the counter object type for Object IDs of type `counter`
- `(RTLC3)` Holds a 64-bit floating-point number as a private `data`
- `(RTLC4)` A new empty `InternalLiveCounter` can be created with the following values:
  - `(RTLC4a)` `objectId` is passed into the constructor and set upon creation
  - `(RTLC4b)` `data` is set to 0
- `(RTLC11)` Data updates for an `InternalLiveCounter` are emitted using the `LiveCounterUpdate` object:
  - `(RTLC11a)` `LiveCounterUpdate` extends `LiveObjectUpdate`
  - `(RTLC11b)` `LiveCounterUpdate.update` has the following properties:
    - `(RTLC11b1)` `amount` number - the value by which the counter was incremented or decremented
- `(RTLC5)` `InternalLiveCounter#value` function:
  - `(RTLC5a)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLC5b)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLC5c)` Returns the current `data` value
- `(RTLC12)` `InternalLiveCounter#increment` function:
  - `(RTLC12a)` Expects the following arguments:
    - `(RTLC12a1)` `amount` `Number` - the amount by which to increment the counter value
  - `(RTLC12b)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLC12c)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLC12d)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLC12e)` Creates an `ObjectMessage` for a `COUNTER_INC` action in the following way:
    - `(RTLC12e1)` If `amount` is null, not of type `Number`, not a finite number, or omitted, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003, indicating that `amount` must be a valid number
    - `(RTLC12e2)` Set `ObjectMessage.operation.action` to `ObjectOperationAction.COUNTER_INC`
    - `(RTLC12e3)` Set `ObjectMessage.operation.objectId` to the Object ID of this `InternalLiveCounter`
    - `(RTLC12e4)` This clause has been replaced by [RTLC12e5](#RTLC12e5) as of specification version 6.0.0.
    - `(RTLC12e5)` Set `ObjectMessage.operation.counterInc.number` to the provided `amount` value
  - `(RTLC12f)` This clause has been replaced by [RTLC12g](#RTLC12g)
  - `(RTLC12g)` Publishes the `ObjectMessage` from [RTLC12e](#RTLC12e) using `RealtimeObject#publishAndApply` ([RTO20](#RTO20)), passing the `ObjectMessage` as a single element in the array
- `(RTLC13)` `InternalLiveCounter#decrement` function:
  - `(RTLC13a)` Expects the following arguments:
    - `(RTLC13a1)` `amount` `Number` - the amount by which to decrement the counter value
  - `(RTLC13b)` This is an alias for calling [`InternalLiveCounter#increment`](#RTLC12) with a negative `amount` and must be implemented with the same behavior
  - `(RTLC13c)` If the client library chooses to delegate to `InternalLiveCounter#increment` with a negated `amount`, then in languages where negating a non-number may result in implicit type coercion, the `amount` argument must first be validated as described in [RTLC12e1](#RTLC12e1) before proceeding
- `(RTLC6)` `InternalLiveCounter`'s internal `data` can be replaced with the `ObjectState` from a provided `ObjectMessage` (which the caller must ensure has its `object` field populated; let `ObjectState` refer to `ObjectMessage.object`) in the following way:
  - `(RTLC6a)` Replace the private `siteTimeserials` of the `InternalLiveCounter` with the value from `ObjectState.siteTimeserials`
  - `(RTLC6e)` If `InternalLiveCounter.isTombstone` is `true`, finish processing the `ObjectState`
    - `(RTLC6e1)` Return a `LiveCounterUpdate` object with `LiveCounterUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLC6f)` If `ObjectState.tombstone` is `true`, tombstone the current `InternalLiveCounter` using [`LiveObject.tombstone`](#RTLO4e), passing in the `ObjectMessage`. Finish processing the `ObjectState`
    - `(RTLC6f1)` This clause has been replaced by [RTLC6f2](#RTLC6f2) as of specification version 6.0.0.
    - `(RTLC6f2)` Return the `LiveCounterUpdate` returned by the `LiveObject.tombstone` call performed in [RTLC6f](#RTLC6f)
  - `(RTLC6g)` Store the current `data` value as `previousData` for use in [RTLC6h](#RTLC6h)
  - `(RTLC6b)` Set the private flag `createOperationIsMerged` to `false`
  - `(RTLC6c)` Set `data` to the value of `ObjectState.counter.count`, or to 0 if it does not exist
  - `(RTLC6d)` If `ObjectState.createOp` is present, merge the initial value into the `InternalLiveCounter` as described in [RTLC16](#RTLC16), passing in the `ObjectState.createOp` instance and the `ObjectMessage`. Discard the `LiveCounterUpdate` object returned by the merge operation
    - `(RTLC6d1)` This clause has been replaced by [RTLC10a](#RTLC10a)
    - `(RTLC6d2)` This clause has been replaced by [RTLC10b](#RTLC10b)
  - `(RTLC6h)` Calculate the diff between `previousData` from [RTLC6g](#RTLC6g) and the current `data` per [RTLC14](#RTLC14), set `LiveCounterUpdate.objectMessage` on the resulting update to the provided `ObjectMessage`, and return the resulting `LiveCounterUpdate` object
- `(RTLC7)` An `ObjectOperation` from `ObjectMessage.operation` can be applied to an `InternalLiveCounter` by performing the following actions in order:
  - `(RTLC7f)` Expects the following arguments:
    - `(RTLC7f1)` `ObjectMessage` - an `ObjectMessage` instance with an existing `ObjectMessage.operation` object, with `ObjectMessage.operation.objectId` matching the Object ID of this `InternalLiveCounter`. This `ObjectMessage` represents the operation to be applied to this `InternalLiveCounter`
    - `(RTLC7f2)` `source` `ObjectsOperationSource` - the source of the operation (see [RTO22](#RTO22))
  - `(RTLC7g)` Returns a boolean indicating whether the operation was successfully applied
  - `(RTLC7a)` A client library may choose to implement this logic as a convenience method named `applyOperation`, which accepts the arguments described in [RTLC7f](#RTLC7f)
  - `(RTLC7b)` If `ObjectMessage.operation` cannot be applied based on the result of [`LiveObject.canApplyOperation`](#RTLO4a), log a debug or trace message indicating that the operation cannot be applied because its serial value is not newer than the object's, and discard the `ObjectMessage` without taking any further action. Return `false`
  - `(RTLC7c)` If `source` is `CHANNEL`, set the entry in the private `siteTimeserials` map at the key `ObjectMessage.siteCode` to equal `ObjectMessage.serial`
  - `(RTLC7e)` If `InternalLiveCounter.isTombstone` is `true`, the operation cannot be applied to the object. Finish processing the `ObjectMessage` without taking any further action. No data update event is emitted. Return `false`
  - `(RTLC7d)` The `ObjectMessage.operation.action` field (see [`ObjectOperationAction`](../features#OOP2)) determines the type of operation to apply:
    - `(RTLC7d1)` If `ObjectMessage.operation.action` is set to `COUNTER_CREATE`, apply the operation as described in [RTLC8](#RTLC8), passing in `ObjectMessage.operation` and `ObjectMessage`
      - `(RTLC7d1a)` Emit the `LiveCounterUpdate` object returned as a result of applying the operation
      - `(RTLC7d1b)` Return `true`
    - `(RTLC7d2)` This clause has been replaced by [RTLC7d5](#RTLC7d5) as of specification version 6.0.0.
      - `(RTLC7d2a)` This clause has been replaced by [RTLC7d5a](#RTLC7d5a) as of specification version 6.0.0.
      - `(RTLC7d2b)` This clause has been replaced by [RTLC7d5b](#RTLC7d5b) as of specification version 6.0.0.
    - `(RTLC7d5)` If `ObjectMessage.operation.action` is set to `COUNTER_INC`, apply the operation as described in [RTLC9](#RTLC9), passing in `ObjectMessage.operation.counterInc` and `ObjectMessage`
      - `(RTLC7d5a)` Emit the `LiveCounterUpdate` object returned as a result of applying the operation
      - `(RTLC7d5b)` Return `true`
    - `(RTLC7d4)` If `ObjectMessage.operation.action` is set to `OBJECT_DELETE`, apply the operation as described in [RTLO5](#RTLO5), passing in `ObjectMessage`
      - `(RTLC7d4a)` This clause has been replaced by [RTLC7d4c](#RTLC7d4c) as of specification version 6.0.0.
      - `(RTLC7d4c)` Emit the `LiveCounterUpdate` object returned as a result of applying the operation
      - `(RTLC7d4b)` Return `true`
    - `(RTLC7d3)` Otherwise, log a warning that an object operation message with an unsupported action has been received, and discard the current `ObjectMessage` without taking any further action. No data update event is emitted. Return `false`
- `(RTLC8)` A `COUNTER_CREATE` operation can be applied to an `InternalLiveCounter` in the following way:
  - `(RTLC8a)` Expects the following arguments:
    - `(RTLC8a1)` `ObjectOperation`
    - `(RTLC8a2)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLC8d)` The return type is a `LiveCounterUpdate` object, which indicates the data update for this `InternalLiveCounter`
  - `(RTLC8b)` If the private flag `createOperationIsMerged` is `true`, log a debug or trace message indicating that the operation will not be applied because a `COUNTER_CREATE` operation has already been applied to this `InternalLiveCounter`. Discard the operation without taking any further action, and return a `LiveCounterUpdate` object with `LiveCounterUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLC8c)` Otherwise merge the initial value into the `InternalLiveCounter` as described in [RTLC16](#RTLC16), passing in the `ObjectOperation` instance and the `ObjectMessage`
  - `(RTLC8e)` Return the `LiveCounterUpdate` object returned by [RTLC16](#RTLC16)
- `(RTLC9)` A `COUNTER_INC` operation can be applied to an `InternalLiveCounter` in the following way:
  - `(RTLC9a)` Expects the following arguments:
    - `(RTLC9a1)` This clause has been replaced by [RTLC9a2](#RTLC9a2) as of specification version 6.0.0.
    - `(RTLC9a2)` `CounterInc`
    - `(RTLC9a3)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLC9c)` The return type is a `LiveCounterUpdate` object, which indicates the data update for this `InternalLiveCounter`
  - `(RTLC9b)` This clause has been replaced by [RTLC9f](#RTLC9f) as of specification version 6.0.0.
  - `(RTLC9d)` This clause has been replaced by [RTLC9g](#RTLC9g) as of specification version 6.0.0.
  - `(RTLC9e)` This clause has been replaced by [RTLC9h](#RTLC9h) as of specification version 6.0.0.
  - `(RTLC9f)` Add `CounterInc.number` to `data`, if it exists
  - `(RTLC9g)` If `CounterInc.number` exists, return a `LiveCounterUpdate` object with `LiveCounterUpdate.update.amount` set to `CounterInc.number` and `LiveCounterUpdate.objectMessage` set to the provided `ObjectMessage`
  - `(RTLC9h)` If `CounterInc.number` does not exist, return a `LiveCounterUpdate` object with `LiveCounterUpdate.noop` set to `true`
- `(RTLC10)` This clause has been replaced by [RTLC16](#RTLC16) as of specification version 6.0.0.
  - `(RTLC10a)` This clause has been replaced by [RTLC16a](#RTLC16a) as of specification version 6.0.0.
  - `(RTLC10b)` This clause has been replaced by [RTLC16b](#RTLC16b) as of specification version 6.0.0.
  - `(RTLC10c)` This clause has been replaced by [RTLC16c](#RTLC16c) as of specification version 6.0.0.
  - `(RTLC10d)` This clause has been replaced by [RTLC16d](#RTLC16d) as of specification version 6.0.0.
- `(RTLC16)` The initial value from an `ObjectOperation` can be merged into this `InternalLiveCounter` in the following way. Expects an `ObjectOperation` and an `ObjectMessage` (the source `ObjectMessage` that contains the operation) as arguments. Let `counterCreate` be `ObjectOperation.counterCreate` if present, else the `CounterCreate` from which `ObjectOperation.counterCreateWithObjectId` was derived (see [RTLCV4g5](#RTLCV4g5)):
  - `(RTLC16a)` Add `counterCreate.count` to `data`, if it exists
  - `(RTLC16b)` Set the private flag `createOperationIsMerged` to `true`
  - `(RTLC16c)` If `counterCreate.count` exists, return a `LiveCounterUpdate` object with `LiveCounterUpdate.update.amount` set to `counterCreate.count` and `LiveCounterUpdate.objectMessage` set to the provided `ObjectMessage`
  - `(RTLC16d)` If `counterCreate.count` does not exist, return a `LiveCounterUpdate` object with `LiveCounterUpdate.noop` set to `true`
- `(RTLC14)` The diff between two `InternalLiveCounter` data values can be calculated in the following way:
  - `(RTLC14a)` Expects the following arguments:
    - `(RTLC14a1)` `previousData` `Number` - the previous `data` value
    - `(RTLC14a2)` `newData` `Number` - the new `data` value
  - `(RTLC14b)` Return a `LiveCounterUpdate` object with `LiveCounterUpdate.update.amount` set to `newData - previousData`
  - `(RTLC14c)` As an exception to [RTLC14b](#RTLC14b): if `newData` equals `previousData` (that is, the computed delta is `0`), the counter data did not change, so instead of returning an update return a `LiveCounterUpdate` object with `LiveCounterUpdate.noop` set to `true` ([RTLO4b4b](#RTLO4b4b)), as in [RTLC9h](#RTLC9h). This exception must not be applied when the diff is computed for a tombstone per [RTLO4e5](#RTLO4e5): the resulting tombstone update ([RTLO4b4e](#RTLO4b4e)) must not be marked as a no-op, so that it is still delivered — driving the [RTLO4b4c3c](#RTLO4b4c3c) listener teardown — even when the counter data was already `0`.

### InternalLiveMap

- `(RTLM1)` The `InternalLiveMap` extends `LiveObject`
- `(RTLM2)` Represents the map object type for Object IDs of type `map`
- `(RTLM3)` Holds a `Dict<String, ObjectsMapEntry>` as a private `data` map
  - `(RTLM3a)` `ObjectsMapEntry` entries in an `InternalLiveMap` have the following attributes in addition to those defined in [OME2](../features#OME2):
    - `(RTLM3a1)` `tombstonedAt` (optional) Time - a timestamp indicating when this map entry was tombstoned. This property is nullable, and specification points that manipulate this value maintain the invariant that it is non-null if and only if the corresponding `ObjectsMapEntry.tombstone` is `true`
- `(RTLM25)` Holds a nullable private `clearTimeserial` string, initially `null`
- `(RTLM4)` A new empty `InternalLiveMap` can be created with the following values:
  - `(RTLM4a)` `objectId` is passed into the constructor and set upon creation
  - `(RTLM4b)` `semantics` may be passed into the constructor and set upon creation; if not provided, it defaults to [`ObjectsMapSemantics.LWW`](../features#OMP2)
  - `(RTLM4c)` `data` is set to an empty map
  - `(RTLM4d)` `clearTimeserial` is set to `null`
- `(RTLM18)` Data updates for an `InternalLiveMap` are emitted using the `LiveMapUpdate` object:
  - `(RTLM18a)` `LiveMapUpdate` extends `LiveObjectUpdate`
  - `(RTLM18b)` `LiveMapUpdate.update` is of type `Dict<String, 'updated' | 'removed'>` - a map of `InternalLiveMap` keys that were either updated or removed, with the corresponding value indicating the type of change for each key
- `(RTLM5)` `InternalLiveMap#get` function:
  - `(RTLM5a)` Accepts a key of type String
  - `(RTLM5b)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM5c)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM5e)` If `InternalLiveMap.isTombstone` is `true`, return undefined/null
  - `(RTLM5d)` Returns the value from the current `data` at the specified key, as follows:
    - `(RTLM5d1)` If no `ObjectsMapEntry` exists at the key, return undefined/null
    - `(RTLM5d2)` If an `ObjectsMapEntry` exists at the key:
      - `(RTLM5d2h)` If the `ObjectsMapEntry` is tombstoned (per [RTLM14](#RTLM14)), return undefined/null
      - `(RTLM5d2a)` This clause has been replaced by [RTLM5d2h](#RTLM5d2h)
      - `(RTLM5d2b)` If `ObjectsMapEntry.data.boolean` exists, return it
      - `(RTLM5d2c)` If `ObjectsMapEntry.data.bytes` exists, return it
      - `(RTLM5d2d)` If `ObjectsMapEntry.data.number` exists, return it
      - `(RTLM5d2e)` If `ObjectsMapEntry.data.string` exists, return it
      - `(RTLM5d2f)` If `ObjectsMapEntry.data.objectId` exists, get the object stored at that `objectId` from the internal `ObjectsPool`:
        - `(RTLM5d2f1)` If an object with id `objectId` does not exist, return undefined/null
        - `(RTLM5d2f3)` This clause has been replaced by [RTLM5d2h](#RTLM5d2h)
        - `(RTLM5d2f2)` Otherwise, return the object with id `objectId`
      - `(RTLM5d2g)` Otherwise, return undefined/null
- `(RTLM10)` `InternalLiveMap#size`:
  - `(RTLM10a)` A method or property, depending on what is more idiomatic for the platform to use for a Map/Dictionary interface. For example, in JavaScript, this is a property similar to `Map.size` for the native `Map` class
  - `(RTLM10b)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM10c)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM10d)` Returns the number of non-tombstoned entries (per [RTLM14](#RTLM14)) in the internal `data` map
- `(RTLM11)` `InternalLiveMap#entries`:
  - `(RTLM11a)` A method or property, depending on what is more idiomatic for the platform to use for a Map/Dictionary interface. For example, in JavaScript, this is a method similar to `Map.entries()` for the native `Map` class
  - `(RTLM11b)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM11c)` This clause has been replaced by [RTO25](#RTO25); the access API preconditions are now checked by callers
  - `(RTLM11d)` Returns key-value pairs from the internal `data` map:
    - `(RTLM11d1)` Pairs with tombstoned entries (per [RTLM14](#RTLM14)) are not returned
    - `(RTLM11d3)` `ObjectsMapEntry` values are mapped to user-facing values following the same procedure as in [RTLM5d2](#RTLM5d2)
      - `(RTLM11d3a)` Note that if [RTLM5d2](#RTLM5d2) results in an `ObjectsMapEntry` being mapped to an undefined/null value, the corresponding key-value pair is still returned by this `InternalLiveMap#entries` call
    - `(RTLM11d2)` The return type is idiomatic for the platform's analogous Map/Dictionary interface operation. For example, in JavaScript, it returns a map iterator object like the one returned by `Map.entries()` method for the native `Map` class
- `(RTLM12)` `InternalLiveMap#keys`:
  - `(RTLM12a)` A method or property, depending on what is more idiomatic for the platform to use for a Map/Dictionary interface. For example, in JavaScript, this is a method similar to `Map.keys()` for the native `Map` class
  - `(RTLM12b)` The implementation is identical to `InternalLiveMap#entries`, except that it returns only the keys from the internal `data` map
- `(RTLM13)` `InternalLiveMap#values`:
  - `(RTLM13a)` A method or property, depending on what is more idiomatic for the platform to use for a Map/Dictionary interface. For example, in JavaScript, this is a method similar to `Map.values()` for the native `Map` class
  - `(RTLM13b)` The implementation is identical to `InternalLiveMap#entries`, except that it returns only the values from the internal `data` map
- `(RTLM20)` `InternalLiveMap#set` function:
  - `(RTLM20a)` Expects the following arguments:
    - `(RTLM20a1)` `key` `String` - the key to set the value for
    - `(RTLM20a2)` This clause has been replaced by [RTLM20a3](#RTLM20a3).
    - `(RTLM20a3)` `value` `Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap` - the value to assign to the key. `LiveCounter` and `LiveMap` here are the creation value types per [RTLCV1](#RTLCV1) and [RTLMV1](#RTLMV1)
  - `(RTLM20b)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM20c)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM20d)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM20e)` Creates an `ObjectMessage` for a `MAP_SET` action in the following way:
    - `(RTLM20e1)` Validates the provided `key` and `value` in a similar way as described in [RTLMV4b](#RTLMV4b) and [RTLMV4c](#RTLMV4c)
    - `(RTLM20e2)` Set `ObjectMessage.operation.action` to `ObjectOperationAction.MAP_SET`
    - `(RTLM20e3)` Set `ObjectMessage.operation.objectId` to the Object ID of this `InternalLiveMap`
    - `(RTLM20e4)` This clause has been replaced by [RTLM20e6](#RTLM20e6) as of specification version 6.0.0.
    - `(RTLM20e5)` This clause has been replaced by [RTLM20e7](#RTLM20e7) as of specification version 6.0.0.
      - `(RTLM20e5a)` This clause has been replaced by [RTLM20e7a](#RTLM20e7a) as of specification version 6.0.0.
      - `(RTLM20e5b)` This clause has been replaced by [RTLM20e7b](#RTLM20e7b) as of specification version 6.0.0.
      - `(RTLM20e5c)` This clause has been replaced by [RTLM20e7c](#RTLM20e7c) as of specification version 6.0.0.
      - `(RTLM20e5d)` This clause has been replaced by [RTLM20e7d](#RTLM20e7d) as of specification version 6.0.0.
      - `(RTLM20e5e)` This clause has been replaced by [RTLM20e7e](#RTLM20e7e) as of specification version 6.0.0.
      - `(RTLM20e5f)` This clause has been replaced by [RTLM20e7f](#RTLM20e7f) as of specification version 6.0.0.
    - `(RTLM20e6)` Set `ObjectMessage.operation.mapSet.key` to the provided `key` value
    - `(RTLM20e7)` Set `ObjectMessage.operation.mapSet.value` depending on the type of the provided `value`:
      - `(RTLM20e7a)` This clause has been replaced by [RTLM20e7g](#RTLM20e7g).
      - `(RTLM20e7g)` If the `value` is of type `LiveCounter` or `LiveMap`:
        - `(RTLM20e7g1)` Evaluate the value type per [RTLCV4](#RTLCV4) or [RTLMV4](#RTLMV4) respectively. Collect all generated `ObjectMessages` into an ordered list — for [RTLCV4](#RTLCV4) the list contains the single returned `ObjectMessage`; for [RTLMV4](#RTLMV4) the list is the returned array
        - `(RTLM20e7g2)` Set `ObjectMessage.operation.mapSet.value.objectId` to the `objectId` from the final `ObjectMessage` in the list gathered in [`RTLM20e7g1`](#RTLM20e7g1) (which is the create operation for the `LiveObject` whose creation the value type represents)
      - `(RTLM20e7b)` If the `value` is of type `JsonArray` or `JsonObject`, set `ObjectMessage.operation.mapSet.value.json` to that value
      - `(RTLM20e7c)` If the `value` is of type `String`, set `ObjectMessage.operation.mapSet.value.string` to that value
      - `(RTLM20e7d)` If the `value` is of type `Number`, set `ObjectMessage.operation.mapSet.value.number` to that value
      - `(RTLM20e7e)` If the `value` is of type `Boolean`, set `ObjectMessage.operation.mapSet.value.boolean` to that value
      - `(RTLM20e7f)` If the `value` is of type `Binary`, set `ObjectMessage.operation.mapSet.value.bytes` to that value
  - `(RTLM20f)` This clause has been replaced by [RTLM20g](#RTLM20g)
  - `(RTLM20g)` This clause has been replaced by [RTLM20h](#RTLM20h).
  - `(RTLM20h)` Publishes all `ObjectMessages` using `RealtimeObject#publishAndApply` ([RTO20](#RTO20)):
    - `(RTLM20h1)` If the `value` is of type `LiveCounter` or `LiveMap`, the array contains the `*_CREATE` `ObjectMessages` collected in [RTLM20e7g1](#RTLM20e7g1) followed by the `MAP_SET` `ObjectMessage` from [RTLM20e](#RTLM20e)
    - `(RTLM20h2)` Otherwise, the `MAP_SET` `ObjectMessage` from [RTLM20e](#RTLM20e) is passed as a single element in the array
- `(RTLM21)` `InternalLiveMap#remove` function:
  - `(RTLM21a)` Expects the following arguments:
    - `(RTLM21a1)` `key` `String` - the key to remove the value for
  - `(RTLM21b)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM21c)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM21d)` This clause has been replaced by [RTO26](#RTO26); the write API preconditions are now checked by callers
  - `(RTLM21e)` Creates an `ObjectMessage` for a `MAP_REMOVE` action in the following way:
    - `(RTLM21e1)` Validates the provided `key` in a similar way as described in [RTLMV4b](#RTLMV4b)
    - `(RTLM21e2)` Set `ObjectMessage.operation.action` to `ObjectOperationAction.MAP_REMOVE`
    - `(RTLM21e3)` Set `ObjectMessage.operation.objectId` to the Object ID of this `InternalLiveMap`
    - `(RTLM21e4)` This clause has been replaced by [RTLM21e5](#RTLM21e5) as of specification version 6.0.0.
    - `(RTLM21e5)` Set `ObjectMessage.operation.mapRemove.key` to the provided `key` value
  - `(RTLM21f)` This clause has been replaced by [RTLM21g](#RTLM21g)
  - `(RTLM21g)` Publishes the `ObjectMessage` from [RTLM21e](#RTLM21e) using `RealtimeObject#publishAndApply` ([RTO20](#RTO20)), passing the `ObjectMessage` as a single element in the array
- `(RTLM14)` An `ObjectsMapEntry` in the internal `data` map can be checked for being tombstoned using the convenience method:
  - `(RTLM14a)` The method returns true if `ObjectsMapEntry.tombstone` is true
  - `(RTLM14c)` The method returns true if `ObjectsMapEntry.data.objectId` exists, there is an object in the local `ObjectsPool` with that id, and that `LiveObject.isTombstone` property is `true`
  - `(RTLM14b)` Otherwise, it returns false
- `(RTLM6)` `InternalLiveMap` internal `data` can be replaced with the `ObjectState` from a provided `ObjectMessage` (which the caller must ensure has its `object` field populated; let `ObjectState` refer to `ObjectMessage.object`) in the following way:
  - `(RTLM6a)` Replace the private `siteTimeserials` of the `InternalLiveMap` with the value from `ObjectState.siteTimeserials`
  - `(RTLM6e)` If `InternalLiveMap.isTombstone` is `true`, finish processing the `ObjectState`
    - `(RTLM6e1)` Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLM6f)` If `ObjectState.tombstone` is `true`, tombstone the current `InternalLiveMap` using [`LiveObject.tombstone`](#RTLO4e), passing in the `ObjectMessage`. Finish processing the `ObjectState`
    - `(RTLM6f1)` This clause has been replaced by [RTLM6f2](#RTLM6f2) as of specification version 6.0.0.
    - `(RTLM6f2)` Return the `LiveMapUpdate` returned by the `LiveObject.tombstone` call performed in [RTLM6f](#RTLM6f)
  - `(RTLM6g)` Store the current `data` value as `previousData` for use in [RTLM6h](#RTLM6h)
  - `(RTLM6b)` Set the private flag `createOperationIsMerged` to `false`
  - `(RTLM6i)` Set the private `clearTimeserial` to `ObjectState.map.clearTimeserial`, or to `null` if not provided
  - `(RTLM6c)` Set `data` to `ObjectState.map.entries`, or to an empty map if it does not exist
    - `(RTLM6c1)` For each `ObjectsMapEntry` with `ObjectsMapEntry.tombstone` equal to `true`, additionally set the `ObjectsMapEntry.tombstonedAt` field to the value calculated per [RTLO6](#RTLO6), using `ObjectsMapEntry.serialTimestamp`
      - `(RTLM6c1a)` This clause has been replaced by [RTLO6a](#RTLO6a)
      - `(RTLM6c1b)` This clause has been replaced by [RTLO6b](#RTLO6b)
        - `(RTLM6c1b1)` This clause has been replaced by [RTLO6b1](#RTLO6b1)
  - `(RTLM6d)` If `ObjectState.createOp` is present, merge the initial value into the `InternalLiveMap` as described in [RTLM23](#RTLM23), passing in the `ObjectState.createOp` instance and the `ObjectMessage`. Discard the `LiveMapUpdate` object returned by the merge operation
    - `(RTLM6d1)` This clause has been replaced by [RTLM17a](#RTLM17a)
      - `(RTLM6d1a)` This clause has been replaced by [RTLM17a1](#RTLM17a1)
      - `(RTLM6d1b)` This clause has been replaced by [RTLM17a2](#RTLM17a2)
    - `(RTLM6d2)` This clause has been replaced by [RTLM17b](#RTLM17b)
  - `(RTLM6h)` Calculate the diff between `previousData` from [RTLM6g](#RTLM6g) and the current `data` per [RTLM22](#RTLM22), set `LiveMapUpdate.objectMessage` on the resulting update to the provided `ObjectMessage`, and return the resulting `LiveMapUpdate` object
- `(RTLM15)` An `ObjectOperation` from `ObjectMessage.operation` can be applied to an `InternalLiveMap` by performing the following actions in order:
  - `(RTLM15f)` Expects the following arguments:
    - `(RTLM15f1)` `ObjectMessage` - an `ObjectMessage` instance with an existing `ObjectMessage.operation` object, with `ObjectMessage.operation.objectId` matching the Object ID of this `InternalLiveMap`. This `ObjectMessage` represents the operation to be applied to this `InternalLiveMap`
    - `(RTLM15f2)` `source` `ObjectsOperationSource` - the source of the operation (see [RTO22](#RTO22))
  - `(RTLM15g)` Returns a boolean indicating whether the operation was successfully applied
  - `(RTLM15a)` A client library may choose to implement this logic as a convenience method named `applyOperation`, which accepts the arguments described in [RTLM15f](#RTLM15f)
  - `(RTLM15b)` If `ObjectMessage.operation` cannot be applied based on the result of [`LiveObject.canApplyOperation`](#RTLO4a), log a debug or trace message indicating that the operation cannot be applied because its serial value is not newer than the object's, and discard the `ObjectMessage` without taking any further action. Return `false`
  - `(RTLM15c)` If `source` is `CHANNEL`, set the entry in the private `siteTimeserials` map at the key `ObjectMessage.siteCode` to equal `ObjectMessage.serial`
  - `(RTLM15e)` If `InternalLiveMap.isTombstone` is `true`, the operation cannot be applied to the object. Finish processing the `ObjectMessage` without taking any further action. No data update event is emitted. Return `false`
  - `(RTLM15d)` The `ObjectMessage.operation.action` field (see [`ObjectOperationAction`](../features#OOP2)) determines the type of operation to apply:
    - `(RTLM15d1)` If `ObjectMessage.operation.action` is set to `MAP_CREATE`, apply the operation as described in [RTLM16](#RTLM16), passing in `ObjectMessage.operation` and `ObjectMessage`
      - `(RTLM15d1a)` Emit the `LiveMapUpdate` object returned as a result of applying the operation
      - `(RTLM15d1b)` Return `true`
    - `(RTLM15d2)` This clause has been replaced by [RTLM15d6](#RTLM15d6) as of specification version 6.0.0.
      - `(RTLM15d2a)` This clause has been replaced by [RTLM15d6a](#RTLM15d6a) as of specification version 6.0.0.
      - `(RTLM15d2b)` This clause has been replaced by [RTLM15d6b](#RTLM15d6b) as of specification version 6.0.0.
    - `(RTLM15d6)` If `ObjectMessage.operation.action` is set to `MAP_SET`, apply the operation as described in [RTLM7](#RTLM7), passing in `ObjectMessage.operation.mapSet`, `ObjectMessage.serial`, and `ObjectMessage`
      - `(RTLM15d6a)` Emit the `LiveMapUpdate` object returned as a result of applying the operation
      - `(RTLM15d6b)` Return `true`
    - `(RTLM15d3)` This clause has been replaced by [RTLM15d7](#RTLM15d7) as of specification version 6.0.0.
      - `(RTLM15d3a)` This clause has been replaced by [RTLM15d7a](#RTLM15d7a) as of specification version 6.0.0.
      - `(RTLM15d3b)` This clause has been replaced by [RTLM15d7b](#RTLM15d7b) as of specification version 6.0.0.
    - `(RTLM15d7)` If `ObjectMessage.operation.action` is set to `MAP_REMOVE`, apply the operation as described in [RTLM8](#RTLM8), passing in `ObjectMessage.operation.mapRemove`, `ObjectMessage.serial`, `ObjectMessage.serialTimestamp`, and `ObjectMessage`
      - `(RTLM15d7a)` Emit the `LiveMapUpdate` object returned as a result of applying the operation
      - `(RTLM15d7b)` Return `true`
    - `(RTLM15d5)` If `ObjectMessage.operation.action` is set to `OBJECT_DELETE`, apply the operation as described in [RTLO5](#RTLO5), passing in `ObjectMessage`
      - `(RTLM15d5a)` This clause has been replaced by [RTLM15d5c](#RTLM15d5c) as of specification version 6.0.0.
      - `(RTLM15d5c)` Emit the `LiveMapUpdate` object returned as a result of applying the operation
      - `(RTLM15d5b)` Return `true`
    - `(RTLM15d8)` If `ObjectMessage.operation.action` is set to `MAP_CLEAR`, apply the operation as described in [RTLM24](#RTLM24), passing in `ObjectMessage.serial` and `ObjectMessage`
      - `(RTLM15d8a)` Emit the `LiveMapUpdate` object returned as a result of applying the operation
      - `(RTLM15d8b)` Return `true`
    - `(RTLM15d4)` Otherwise, log a warning that an object operation message with an unsupported action has been received, and discard the current `ObjectMessage` without taking any further action. No data update event is emitted. Return `false`
- `(RTLM16)` A `MAP_CREATE` operation can be applied to an `InternalLiveMap` in the following way:
  - `(RTLM16a)` Expects the following arguments:
    - `(RTLM16a1)` `ObjectOperation`
    - `(RTLM16a2)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLM16e)` The return type is a `LiveMapUpdate` object, which indicates the data update for this `InternalLiveMap`
  - `(RTLM16b)` If the private flag `createOperationIsMerged` is `true`, log a debug or trace message indicating that the operation will not be applied because a `MAP_CREATE` operation has already been applied to this `InternalLiveMap`. Discard the operation without taking any further action, and return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLM16c)` This clause has been deleted.
  - `(RTLM16d)` Otherwise merge the initial value into the `InternalLiveMap` as described in [RTLM23](#RTLM23), passing in the `ObjectOperation` instance and the `ObjectMessage`
  - `(RTLM16f)` Return the `LiveMapUpdate` object returned by [RTLM23](#RTLM23)
- `(RTLM7)` A `MAP_SET` operation for a key can be applied to an `InternalLiveMap` in the following way:
  - `(RTLM7d)` Expects the following arguments:
    - `(RTLM7d1)` This clause has been replaced by [RTLM7d3](#RTLM7d3) as of specification version 6.0.0.
    - `(RTLM7d3)` `MapSet`
    - `(RTLM7d2)` `serial` string - operation's serial value
    - `(RTLM7d4)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLM7e)` The return type is a `LiveMapUpdate` object, which indicates the data update for this `InternalLiveMap`
  - `(RTLM7h)` If the private `clearTimeserial` is non-null, and the provided `serial` is null or the `clearTimeserial` is lexicographically greater than or equal to `serial`, discard the operation without taking any action. Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLM7a)` If an `ObjectsMapEntry` exists in the private `data` for the specified key:
    - `(RTLM7a1)` If the operation cannot be applied to the existing entry as per [RTLM9](#RTLM9), discard the operation without taking any action. Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
    - `(RTLM7a2)` Otherwise, apply the operation to the existing entry:
      - `(RTLM7a3)` Before `ObjectsMapEntry.data` is set per [RTLM7a2e](#RTLM7a2e):
        - `(RTLM7a3a)` If `ObjectsMapEntry.data.objectId` is populated, fetch the object with this `objectId` from the `ObjectsPool`
        - `(RTLM7a3b)` If the [`RTLM7a3a`](#RTLM7a3a) fetch returned an object, call its [`RTLO4h`](#RTLO4h) `removeParentReference(parent, key)` method, passing this `InternalLiveMap` as `parent` and the specified key as `key`
      - `(RTLM7a2a)` This clause has been replaced by [RTLM7a2e](#RTLM7a2e) as of specification version 6.0.0.
      - `(RTLM7a2e)` Set `ObjectsMapEntry.data` to the `MapSet.value`
      - `(RTLM7a2b)` Set `ObjectsMapEntry.timeserial` to the provided `serial`
      - `(RTLM7a2c)` Set `ObjectsMapEntry.tombstone` to `false`
      - `(RTLM7a2d)` Set `ObjectsMapEntry.tombstonedAt` to undefined/null
  - `(RTLM7b)` If an entry does not exist in the private `data` for the specified key:
    - `(RTLM7b1)` This clause has been replaced by [RTLM7b4](#RTLM7b4) as of specification version 6.0.0.
    - `(RTLM7b4)` Create a new `ObjectsMapEntry` in `data` for the specified key, with `ObjectsMapEntry.data` set to `MapSet.value` and `ObjectsMapEntry.timeserial` set to `serial`
    - `(RTLM7b2)` Set `ObjectsMapEntry.tombstone` for the new entry to `false`
    - `(RTLM7b3)` Set `ObjectsMapEntry.tombstonedAt` for the new entry to undefined/null
  - `(RTLM7c)` This clause has been replaced by [RTLM7g](#RTLM7g) as of specification version 6.0.0.
    - `(RTLM7c1)` This clause has been replaced by [RTLM7g1](#RTLM7g1) as of specification version 6.0.0.
  - `(RTLM7g)` If `MapSet.value.objectId` is non-empty:
    - `(RTLM7g1)` Create a new `LiveObject` for this `objectId` in the internal `ObjectsPool` per [RTO6](#RTO6)
    - `(RTLM7g2)` Call `addParentReference(parent, key)` per [RTLO4g](#RTLO4g) on the `LiveObject` from [RTLM7g1](#RTLM7g1), passing this `InternalLiveMap` as `parent` and the specified key as `key`
  - `(RTLM7f)` Return a `LiveMapUpdate` object with a `LiveMapUpdate.update` map containing the key used in this operation set to `updated`, and `LiveMapUpdate.objectMessage` set to the provided `ObjectMessage`
- `(RTLM8)` A `MAP_REMOVE` operation for a key can be applied to an `InternalLiveMap` in the following way:
  - `(RTLM8c)` Expects the following arguments:
    - `(RTLM8c1)` This clause has been replaced by [RTLM8c4](#RTLM8c4) as of specification version 6.0.0.
    - `(RTLM8c4)` `MapRemove`
    - `(RTLM8c2)` `serial` string - operation's serial value
    - `(RTLM8c3)` `serialTimestamp` Time - operation's serial timestamp value
    - `(RTLM8c5)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLM8d)` The return type is a `LiveMapUpdate` object, which indicates the data update for this `InternalLiveMap`
  - `(RTLM8g)` If the private `clearTimeserial` is non-null, and the provided `serial` is null or the `clearTimeserial` is lexicographically greater than or equal to `serial`, discard the operation without taking any action. Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLM8a)` If an `ObjectsMapEntry` exists in the private `data` for the specified key:
    - `(RTLM8a1)` If the operation cannot be applied to the existing entry as per [RTLM9](#RTLM9), discard the operation without taking any action. Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
    - `(RTLM8a2)` Otherwise, apply the operation to the existing entry:
      - `(RTLM8a3)` Before `ObjectsMapEntry.data` is cleared per [RTLM8a2a](#RTLM8a2a):
        - `(RTLM8a3a)` If `ObjectsMapEntry.data.objectId` is populated, fetch the object with this `objectId` from the `ObjectsPool`
        - `(RTLM8a3b)` If the [`RTLM8a3a`](#RTLM8a3a) fetch returned an object, call its [`RTLO4h`](#RTLO4h) `removeParentReference(parent, key)` method, passing this `InternalLiveMap` as `parent` and the specified key as `key`
      - `(RTLM8a2a)` Set `ObjectsMapEntry.data` to undefined/null
      - `(RTLM8a2b)` Set `ObjectsMapEntry.timeserial` to the provided `serial`
      - `(RTLM8a2c)` Set `ObjectsMapEntry.tombstone` to `true`
      - `(RTLM8a2d)` Set `ObjectsMapEntry.tombstonedAt` to the value calculated per [RTLO6](#RTLO6), using the provided `serialTimestamp`
  - `(RTLM8b)` If an entry does not exist in the private `data` for the specified key:
    - `(RTLM8b1)` Create a new `ObjectsMapEntry` in `data` for the specified key, with `ObjectsMapEntry.data` set to undefined/null and `ObjectsMapEntry.timeserial` set to the provided `serial`
    - `(RTLM8b2)` Set `ObjectsMapEntry.tombstone` for the new entry to `true`
    - `(RTLM8b3)` Set `ObjectsMapEntry.tombstonedAt` for the new entry to the value calculated per [RTLO6](#RTLO6), using the provided `serialTimestamp`
  - `(RTLM8f)` This clause has been replaced by [RTLO6](#RTLO6)
    - `(RTLM8f1)` This clause has been replaced by [RTLO6a](#RTLO6a)
    - `(RTLM8f2)` This clause has been replaced by [RTLO6b](#RTLO6b)
      - `(RTLM8f2a)` This clause has been replaced by [RTLO6b1](#RTLO6b1)
  - `(RTLM8e)` Return a `LiveMapUpdate` object with a `LiveMapUpdate.update` map containing the key used in this operation set to `removed`, and `LiveMapUpdate.objectMessage` set to the provided `ObjectMessage`
- `(RTLM24)` A `MAP_CLEAR` operation can be applied to an `InternalLiveMap` in the following way:
  - `(RTLM24a)` Expects the following arguments:
    - `(RTLM24a1)` `serial` string - the operation's serial value
    - `(RTLM24a2)` `ObjectMessage` - the source `ObjectMessage` that contains the operation
  - `(RTLM24b)` The return type is a `LiveMapUpdate` object, which indicates the data update for this `InternalLiveMap`
  - `(RTLM24c)` If the private `clearTimeserial` is non-null and is lexicographically greater than the provided `serial`, discard the operation without taking any action. Return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true`, indicating that no update was made to the object
  - `(RTLM24d)` Set the private `clearTimeserial` to the provided `serial`
  - `(RTLM24e)` For each `ObjectsMapEntry` in the internal `data`:
    - `(RTLM24e1)` If `ObjectsMapEntry.timeserial` is null or omitted, or the `serial` is lexicographically greater than `ObjectsMapEntry.timeserial`:
      - `(RTLM24e1c)` Before the `ObjectsMapEntry` is removed per [RTLM24e1a](#RTLM24e1a):
        - `(RTLM24e1c1)` If `ObjectsMapEntry.data.objectId` is populated, fetch the object with this `objectId` from the `ObjectsPool`
        - `(RTLM24e1c2)` If the [`RTLM24e1c1`](#RTLM24e1c1) fetch returned an object, call its [`RTLO4h`](#RTLO4h) `removeParentReference(parent, key)` method, passing this `InternalLiveMap` as `parent` and the iterated entry's key as `key`
      - `(RTLM24e1a)` Remove the entry from the internal `data` map. The entry is not retained as a tombstone.
      - `(RTLM24e1b)` Record the key for the `LiveMapUpdate` as `removed`
  - `(RTLM24f)` Return a `LiveMapUpdate` object with `LiveMapUpdate.update` containing each key recorded in [RTLM24e1b](#RTLM24e1b) set to `removed`, and `LiveMapUpdate.objectMessage` set to the provided `ObjectMessage`
- `(RTLM9)` Whether a map operation can be applied to a map entry is determined as follows:
  - `(RTLM9a)` For an `InternalLiveMap` with `semantics` set to `ObjectsMapSemantics.LWW` (Last-Write-Wins CRDT semantics), the operation must only be applied if its serial is strictly greater ("after") than the entry's serial when compared lexicographically
  - `(RTLM9b)` If both the entry serial and the operation serial are null or empty strings, they are treated as the "earliest possible" serials and considered "equal", so the operation must not be applied
  - `(RTLM9c)` If only the entry serial exists and is not an empty string, the missing operation serial is considered lower than the existing entry serial, so the operation must not be applied
  - `(RTLM9d)` If only the operation serial exists and is not an empty string, it is considered greater than the missing entry serial, so the operation can be applied
  - `(RTLM9e)` If both serials exist and are not empty strings, compare them lexicographically and allow operation to be applied only if the operation's serial is greater than the entry's serial
- `(RTLM17)` This clause has been replaced by [RTLM23](#RTLM23) as of specification version 6.0.0.
  - `(RTLM17a)` This clause has been replaced by [RTLM23a](#RTLM23a) as of specification version 6.0.0.
    - `(RTLM17a1)` This clause has been replaced by [RTLM23a1](#RTLM23a1) as of specification version 6.0.0.
    - `(RTLM17a2)` This clause has been replaced by [RTLM23a2](#RTLM23a2) as of specification version 6.0.0.
  - `(RTLM17b)` This clause has been replaced by [RTLM23b](#RTLM23b) as of specification version 6.0.0.
  - `(RTLM17c)` This clause has been replaced by [RTLM23c](#RTLM23c) as of specification version 6.0.0.
- `(RTLM23)` The initial value from an `ObjectOperation` can be merged into this `InternalLiveMap` in the following way. Expects an `ObjectOperation` and an `ObjectMessage` (the source `ObjectMessage` that contains the operation) as arguments. Let `mapCreate` be `ObjectOperation.mapCreate` if present, else the `MapCreate` from which `ObjectOperation.mapCreateWithObjectId` was derived (see [RTLMV4j5](#RTLMV4j5)):
  - `(RTLM23a)` For each key-`ObjectsMapEntry` pair in `mapCreate.entries`:
    - `(RTLM23a1)` If `ObjectsMapEntry.tombstone` is `false` or omitted, apply the `MAP_SET` operation to the current key as described in [RTLM7](#RTLM7), passing in `ObjectsMapEntry.data` and the current key as `MapSet`, `ObjectsMapEntry.timeserial` as `serial`, and the `ObjectMessage`. Store the returned `LiveMapUpdate` object for use in [RTLM23c](#RTLM23c)
    - `(RTLM23a2)` If `ObjectsMapEntry.tombstone` is `true`, apply the `MAP_REMOVE` operation to the current key as described in [RTLM8](#RTLM8), passing in the current key as `MapRemove`, `ObjectsMapEntry.timeserial` as `serial`, `ObjectsMapEntry.serialTimestamp` as `serialTimestamp`, and the `ObjectMessage`. Store the returned `LiveMapUpdate` object for use in [RTLM23c](#RTLM23c)
  - `(RTLM23b)` Set the private flag `createOperationIsMerged` to `true`
  - `(RTLM23c)` Return a single `LiveMapUpdate` object, where `LiveMapUpdate.update` is a merged map containing all key-value pairs from the `LiveMapUpdate.update` maps of the stored `LiveMapUpdate` objects (skipping any stored `LiveMapUpdate` objects marked as no-op), and `LiveMapUpdate.objectMessage` is set to the provided `ObjectMessage`
- `(RTLM19)` The `InternalLiveMap` can be checked to determine whether it should release resources for its tombstoned `ObjectsMapEntry` entries as follows:
  - `(RTLM19a)` For each `ObjectsMapEntry` in the internal `data`:
    - `(RTLM19a1)` If `ObjectsMapEntry.tombstone` is `true`, and the difference between the current time and `ObjectsMapEntry.tombstonedAt` is greater than or equal to the [grace period](#RTO10b), remove the entry from the internal `data` map and release resources for the corresponding `ObjectsMapEntry` entity to allow it to be garbage collected
- `(RTLM22)` The diff between two `InternalLiveMap` data values can be calculated in the following way:
  - `(RTLM22a)` Expects the following arguments:
    - `(RTLM22a1)` `previousData` `Dict<String, ObjectsMapEntry>` - the previous `data` value
    - `(RTLM22a2)` `newData` `Dict<String, ObjectsMapEntry>` - the new `data` value
  - `(RTLM22b)` Return a `LiveMapUpdate` object where `LiveMapUpdate.update` is calculated by considering only the non-tombstoned entries from `previousData` and `newData`. An entry is non-tombstoned if its `ObjectsMapEntry.tombstone` field is `false`. The update is populated as follows:
    - `(RTLM22b1)` For each key that exists in the non-tombstoned entries of `previousData` but does not exist in the non-tombstoned entries of `newData`, add the key to `LiveMapUpdate.update` with the value `removed`
    - `(RTLM22b2)` For each key that exists in the non-tombstoned entries of `newData` but does not exist in the non-tombstoned entries of `previousData`, add the key to `LiveMapUpdate.update` with the value `updated`
    - `(RTLM22b3)` For each key that exists in the non-tombstoned entries of both `previousData` and `newData`, perform a deep comparison of the `data` attributes from `previousData` and `newData`. If the data values differ, add the key to `LiveMapUpdate.update` with the value `updated`
  - `(RTLM22c)` As an exception to [RTLM22b](#RTLM22b): if the `LiveMapUpdate.update` computed in [RTLM22b](#RTLM22b) contains no changed keys (it is empty), no map key actually changed, so instead of returning an update return a `LiveMapUpdate` object with `LiveMapUpdate.noop` set to `true` ([RTLO4b4b](#RTLO4b4b)), as in [RTLM16b](#RTLM16b). This exception must not be applied when the diff is computed for a tombstone per [RTLO4e5](#RTLO4e5): the resulting tombstone update ([RTLO4b4e](#RTLO4b4e)) must not be marked as a no-op, so that it is still delivered — driving the [RTLO4b4c3c](#RTLO4b4c3c) listener teardown — even when the map already had no non-tombstoned entries.

### LiveCounter

A `LiveCounter` is an immutable blueprint for creating a new `InternalLiveCounter` object. It stores the desired initial count value and is evaluated when passed to a mutation method such as `InternalLiveMap#set` ([RTLM20](#RTLM20)) or as an entry value in `LiveMap.create` ([RTLMV3](#RTLMV3)).

- `(RTLCV1)` `LiveCounter` is an immutable value type representing the intent to create a new `InternalLiveCounter` with a specific initial count
- `(RTLCV2)` `LiveCounter` has the following internal properties:
  - `(RTLCV2a)` `count` `Number` - the initial count value for the `InternalLiveCounter` to be created
- `(RTLCV3)` `LiveCounter.create` static factory function:
  - `(RTLCV3a)` Expects the following arguments:
    - `(RTLCV3a1)` `initialCount` `Number` (optional) - the initial count for the new `InternalLiveCounter` object. Defaults to 0
  - `(RTLCV3b)` Returns a new `LiveCounter` instance with the internal `count` set to the provided `initialCount` (or 0 if omitted)
  - `(RTLCV3c)` No input validation is performed at creation time. Validation is deferred to the evaluation procedure ([RTLCV4](#RTLCV4))
  - `(RTLCV3d)` The returned `LiveCounter` is immutable and must not be modified after creation
- `(RTLCV4)` Internal evaluation procedure - when a `LiveCounter` is evaluated by a mutation method (e.g. `InternalLiveMap#set` or as an entry value during `LiveMap` evaluation per [RTLMV4](#RTLMV4)), a `COUNTER_CREATE` `ObjectMessage` is generated as follows:
  - `(RTLCV4a)` If the internal `count` is not undefined and (is not of type `Number` or is not a finite number), the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003, indicating that the counter value must be a valid number
  - `(RTLCV4b)` Create a `CounterCreate` object:
    - `(RTLCV4b1)` Set `CounterCreate.count` to the internal `count` value, or to 0 if undefined
  - `(RTLCV4c)` Create an initial value JSON string by generating a JSON string representation of the `CounterCreate` object
  - `(RTLCV4d)` Create a unique string nonce with 16+ characters
  - `(RTLCV4e)` Get the current server time as described in [RTO16](#RTO16)
  - `(RTLCV4f)` Create an `objectId` for the new `InternalLiveCounter` as described in [RTO14](#RTO14), passing in `counter` as the `type`, the initial value JSON string from [RTLCV4c](#RTLCV4c), the nonce from [RTLCV4d](#RTLCV4d), and the server time from [RTLCV4e](#RTLCV4e)
  - `(RTLCV4g)` Create an `ObjectMessage` with:
    - `(RTLCV4g1)` `ObjectMessage.operation.action` set to `ObjectOperationAction.COUNTER_CREATE`
    - `(RTLCV4g2)` `ObjectMessage.operation.objectId` set to the `objectId` from [RTLCV4f](#RTLCV4f)
    - `(RTLCV4g3)` `ObjectMessage.operation.counterCreateWithObjectId.nonce` set to the nonce from [RTLCV4d](#RTLCV4d)
    - `(RTLCV4g4)` `ObjectMessage.operation.counterCreateWithObjectId.initialValue` set to the JSON string from [RTLCV4c](#RTLCV4c)
    - `(RTLCV4g5)` The client library must retain the `CounterCreate` object from [RTLCV4b](#RTLCV4b) alongside the `CounterCreateWithObjectId`. It is the operation from which the `CounterCreateWithObjectId` was derived, and is needed for message size calculation ([OOP4k2](../features#OOP4k2)) and local application of the operation ([RTLC16](#RTLC16)). This `CounterCreate` is for local use only and must not be sent over the wire.
  - `(RTLCV4h)` Return the `ObjectMessage`

### LiveMap

A `LiveMap` is an immutable blueprint for creating a new `InternalLiveMap` object. It stores the desired initial entries and is evaluated when passed to a mutation method such as `InternalLiveMap#set` ([RTLM20](#RTLM20)) or as an entry value in another `LiveMap.create` ([RTLMV3](#RTLMV3)) call. Supports arbitrarily deep nesting of `LiveMap` and `LiveCounter` values within entries.

- `(RTLMV1)` `LiveMap` is an immutable value type representing the intent to create a new `InternalLiveMap` with specific initial entries
- `(RTLMV2)` `LiveMap` has the following internal properties:
  - `(RTLMV2a)` `entries` `Dict<String, Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap>` (optional) - the initial entries for the `InternalLiveMap` to be created
- `(RTLMV3)` `LiveMap.create` static factory function:
  - `(RTLMV3a)` Expects the following arguments:
    - `(RTLMV3a1)` `entries` `Dict<String, Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap>` (optional) - the initial entries for the new `InternalLiveMap` object
  - `(RTLMV3b)` Returns a new `LiveMap` instance with the internal `entries` set to the provided `entries` (or undefined if omitted)
  - `(RTLMV3c)` No input validation is performed at creation time. Validation is deferred to the evaluation procedure ([RTLMV4](#RTLMV4))
  - `(RTLMV3d)` The returned `LiveMap` is immutable and must not be modified after creation
- `(RTLMV4)` Internal evaluation procedure - when a `LiveMap` is evaluated by a mutation method (e.g. `InternalLiveMap#set` or as an entry value during another `LiveMap` evaluation), `ObjectMessages` are generated as follows:
  - `(RTLMV4a)` If the internal `entries` is not undefined and (is null or is not of type `Dict`), the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003, indicating that entries must be a `Dict`
  - `(RTLMV4b)` If any of the keys in the internal `entries` are not of type `String`, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003, indicating that keys must be `String`
  - `(RTLMV4c)` If any of the values in the internal `entries` are not of an expected type, the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40013, indicating that such data type is unsupported
    - `(RTLMV4c1)` For the avoidance of doubt, live graph objects (`InternalLiveMap` ([RTLM1](#RTLM1)), `InternalLiveCounter` ([RTLC1](#RTLC1))) and the public objects that wrap them (`PathObject` ([RTPO1](#RTPO1)), `Instance` ([RTINS1](#RTINS1))) are not expected types, and per [RTLMV4c](#RTLMV4c) the library should throw an `ErrorInfo` error with `statusCode` 400 and `code` 40013 if one is provided as a value
  - `(RTLMV4d)` Build entries for the `MapCreate` object. For each key-value pair in the internal `entries` (if present), create an `ObjectsMapEntry` for the value:
    - `(RTLMV4d1)` If the value is of type `LiveCounter`, evaluate it per [RTLCV4](#RTLCV4) to generate a `COUNTER_CREATE` `ObjectMessage`. Collect the generated `ObjectMessage` and set `ObjectsMapEntry.data.objectId` to the `objectId` from the `ObjectMessage`
    - `(RTLMV4d2)` If the value is of type `LiveMap`, recursively evaluate it per [RTLMV4](#RTLMV4) to generate an ordered array of `ObjectMessages`. Collect all generated `ObjectMessages` and set `ObjectsMapEntry.data.objectId` to the `objectId` from the final `ObjectMessage` in the array (which is the `MAP_CREATE` for the `InternalLiveMap` whose creation this `LiveMap` represents, per [RTLMV4k](#RTLMV4k); earlier entries create objects nested within it)
    - `(RTLMV4d3)` If the value is of type `JsonArray` or `JsonObject`, set `ObjectsMapEntry.data.json` to that value
    - `(RTLMV4d4)` If the value is of type `String`, set `ObjectsMapEntry.data.string` to that value
    - `(RTLMV4d5)` If the value is of type `Number`, set `ObjectsMapEntry.data.number` to that value
    - `(RTLMV4d6)` If the value is of type `Boolean`, set `ObjectsMapEntry.data.boolean` to that value
    - `(RTLMV4d7)` If the value is of type `Binary`, set `ObjectsMapEntry.data.bytes` to that value
  - `(RTLMV4e)` Create a `MapCreate` object:
    - `(RTLMV4e1)` Set `MapCreate.semantics` to `ObjectsMapSemantics.LWW`
    - `(RTLMV4e2)` Set `MapCreate.entries` to an empty map if the internal `entries` is undefined, otherwise to the entries built in [RTLMV4d](#RTLMV4d)
  - `(RTLMV4f)` Create an initial value JSON string based on the `MapCreate` object:
    - `(RTLMV4f1)` The `MapCreate` object may contain user-provided `ObjectData` that requires encoding. Encode the `ObjectData` values using the procedure described in [OD4](../features#OD4)
    - `(RTLMV4f2)` Return a JSON string representation of the encoded `MapCreate` object
  - `(RTLMV4g)` Create a unique string nonce with 16+ characters
  - `(RTLMV4h)` Get the current server time as described in [RTO16](#RTO16)
  - `(RTLMV4i)` Create an `objectId` for the new `InternalLiveMap` as described in [RTO14](#RTO14), passing in `map` as the `type`, the initial value JSON string from [RTLMV4f](#RTLMV4f), the nonce from [RTLMV4g](#RTLMV4g), and the server time from [RTLMV4h](#RTLMV4h)
  - `(RTLMV4j)` Create an `ObjectMessage` with:
    - `(RTLMV4j1)` `ObjectMessage.operation.action` set to `ObjectOperationAction.MAP_CREATE`
    - `(RTLMV4j2)` `ObjectMessage.operation.objectId` set to the `objectId` from [RTLMV4i](#RTLMV4i)
    - `(RTLMV4j3)` `ObjectMessage.operation.mapCreateWithObjectId.nonce` set to the nonce from [RTLMV4g](#RTLMV4g)
    - `(RTLMV4j4)` `ObjectMessage.operation.mapCreateWithObjectId.initialValue` set to the JSON string from [RTLMV4f](#RTLMV4f)
    - `(RTLMV4j5)` The client library must retain the `MapCreate` object from [RTLMV4e](#RTLMV4e) alongside the `MapCreateWithObjectId`. It is the operation from which the `MapCreateWithObjectId` was derived, and is needed for message size calculation ([OOP4h2](../features#OOP4h2)) and local application of the operation ([RTLM23](#RTLM23)). This `MapCreate` is for local use only and must not be sent over the wire.
  - `(RTLMV4k)` Return an ordered array containing all `ObjectMessages` collected from nested value type evaluations in [RTLMV4d](#RTLMV4d) (in depth-first order), followed by the `MAP_CREATE` `ObjectMessage` from [RTLMV4j](#RTLMV4j)

### PathObject

A `PathObject` is a lazy, path-based reference into the LiveObjects graph. It stores a path (as an ordered list of string segments) from the root `InternalLiveMap` and resolves it at the time each method is called. This means a `PathObject` survives object replacements: if the object at a given path changes (e.g. via a `MAP_SET` operation), the same `PathObject` will resolve to the new object on subsequent calls.

A `PathObject` is obtained from `RealtimeObject#get` ([RTO23](#RTO23)), which returns a `PathObject` rooted at the channel's root `InternalLiveMap` with an empty path. Further `PathObjects` are obtained by navigating with `PathObject#get` or `PathObject#at`.

- `(RTPO1)` The `PathObject` class provides a path-based view over the LiveObjects graph
  - `(RTPO1a)` A specific SDK implementation may choose to expose a subset of the methods available on the `PathObject` class based on the expected type at the path. For example, when the user provides a type structure as a generic type parameter to `RealtimeObject#get`, the SDK may use type-specific class names (e.g. `LiveMapPathObject`, `LiveCounterPathObject`, `PrimitivePathObject`) that only expose the methods applicable to that type. The specification describes the general `PathObject` class with the full set of methods
  - `(RTPO1b)` Typed SDKs (e.g. Java, Swift, Kotlin) must partition this class as described in [RTTS3](#RTTS3) through [RTTS6](#RTTS6)
- `(RTPO2)` `PathObject` has the following internal properties:
  - `(RTPO2a)` `path` - an ordered list of string segments representing the path from the root `InternalLiveMap` to this position in the graph
  - `(RTPO2b)` `root` - a reference to the root `InternalLiveMap` instance from the internal `ObjectsPool`
- `(RTPO3)` Internal path resolution procedure - resolves the stored `path` against the LiveObjects graph:
  - `(RTPO3a)` Starting from `root`, walk through the path segments in order. For each segment:
    - `(RTPO3a1)` The current object must be an `InternalLiveMap`. If it is not, the resolution has failed
    - `(RTPO3a2)` Look up the segment as a key in the current `InternalLiveMap` using `InternalLiveMap#get` ([RTLM5](#RTLM5)). If the result is undefined/null, the resolution has failed
    - `(RTPO3a3)` The result becomes the current object for the next segment
  - `(RTPO3b)` If the path is empty, the result is the `root` `InternalLiveMap` itself
  - `(RTPO3c)` On resolution failure:
    - `(RTPO3c1)` For read operations (`value`, `instance`, `entries`, `keys`, `values`, `size`, `compact`, `compactJson`), return undefined/null. The client library may log a debug or trace message
    - `(RTPO3c2)` For write operations (`set`, `remove`, `increment`, `decrement`), the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92005, indicating that the path could not be resolved
- `(RTPO4)` `PathObject#path` function:
  - `(RTPO4a)` Returns a dot-delimited string representation of the stored path segments
  - `(RTPO4b)` Any dot characters (`.`) occurring within individual path segments must be escaped with a backslash (`\`) in the returned string. For example, a path with segments `["a", "b.c", "d"]` is represented as `a.b\.c.d`
  - `(RTPO4c)` An empty path (root `PathObject`) returns an empty string
- `(RTPO5)` `PathObject#get` function:
  - `(RTPO5a)` Expects the following arguments:
    - `(RTPO5a1)` `key` `String` - the key to navigate to
  - `(RTPO5b)` If `key` is not of type `String`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003, indicating that the key must be a `String`
  - `(RTPO5c)` Returns a new `PathObject` with the same `root` and with `key` appended to the current `path` segments
  - `(RTPO5d)` This is purely navigational and does not resolve the path or access any `LiveObject` data
- `(RTPO6)` `PathObject#at` function:
  - `(RTPO6a)` Expects the following arguments:
    - `(RTPO6a1)` `path` `String` - a dot-delimited path string
  - `(RTPO6b)` Parses the dot-delimited `path` string into individual segments, respecting backslash-escaped dots (a `\.` sequence is treated as a literal dot within a segment, not a separator)
  - `(RTPO6c)` Returns a new `PathObject` with the same `root` and with the parsed segments appended to the current `path` segments
  - `(RTPO6d)` This is a convenience for chaining multiple `PathObject#get` calls. For example, `pathObject.at("a.b.c")` is equivalent to `pathObject.get("a").get("b").get("c")`
- `(RTPO7)` `PathObject#value` function:
  - `(RTPO7a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO7b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO7c)` If the resolved value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#value` ([RTLC5](#RTLC5))
  - `(RTPO7d)` If the resolved value is a primitive (`Boolean`, `Binary`, `Number`, `String`, `JsonArray`, `JsonObject`), returns the value directly
  - `(RTPO7e)` If the resolved value is an `InternalLiveMap`, returns undefined/null
  - `(RTPO7f)` If path resolution fails, returns undefined/null per [RTPO3c1](#RTPO3c1)
- `(RTPO8)` `PathObject#instance` function:
  - `(RTPO8a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO8b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO8c)` If the resolved value is a `LiveObject` (i.e. an `InternalLiveMap` or `InternalLiveCounter`), returns a new `Instance` ([RTINS1](#RTINS1)) wrapping that `LiveObject`
  - `(RTPO8d)` This clause has been replaced by [RTPO8f](#RTPO8f).
  - `(RTPO8f)` If the resolved value is a primitive (`Boolean`, `Binary`, `Number`, `String`, `JsonArray`, `JsonObject`), returns a new `Instance` ([RTINS1](#RTINS1)) wrapping the primitive value
  - `(RTPO8e)` If path resolution fails, returns undefined/null per [RTPO3c1](#RTPO3c1)
- `(RTPO9)` `PathObject#entries` function:
  - `(RTPO9a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO9b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO9c)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#keys` ([RTLM12](#RTLM12)) and returns an array of `[key, PathObject]` pairs, where each `PathObject` is created as if by calling `PathObject#get` with the corresponding key on this `PathObject`
  - `(RTPO9d)` If the resolved value is not an `InternalLiveMap`, or if path resolution fails, returns an empty array
- `(RTPO10)` `PathObject#keys` function:
  - `(RTPO10a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO10b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO10c)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#keys` ([RTLM12](#RTLM12))
  - `(RTPO10d)` If the resolved value is not an `InternalLiveMap`, or if path resolution fails, returns an empty array
- `(RTPO11)` `PathObject#values` function:
  - `(RTPO11a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO11b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO11c)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#keys` ([RTLM12](#RTLM12)) and returns an array of `PathObject`s, where each `PathObject` is created as if by calling `PathObject#get` with the corresponding key on this `PathObject`
  - `(RTPO11d)` If the resolved value is not an `InternalLiveMap`, or if path resolution fails, returns an empty array
- `(RTPO12)` `PathObject#size` function:
  - `(RTPO12a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO12b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO12c)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#size` ([RTLM10](#RTLM10))
  - `(RTPO12d)` If the resolved value is not an `InternalLiveMap`, or if path resolution fails, returns undefined/null
- `(RTPO13)` `PathObject#compact` function:
  - `(RTPO13a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO13b)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3))
  - `(RTPO13c)` If the resolved value is an `InternalLiveMap`, returns a recursively compacted representation as a plain key-value object:
    - `(RTPO13c1)` Each entry in the `InternalLiveMap` is included in the result. Tombstoned entries are excluded
    - `(RTPO13c2)` Nested `InternalLiveMap` values are recursively compacted into nested plain key-value objects
    - `(RTPO13c3)` Nested `InternalLiveCounter` values are resolved to their numeric value
    - `(RTPO13c4)` Primitive values (`Boolean`, `Binary`, `Number`, `String`, `JsonArray`, `JsonObject`) are included as-is
    - `(RTPO13c5)` Cyclic references (an `InternalLiveMap` that has already been visited during this compaction) are represented by reusing the same in-memory object reference to the already-compacted result for that `InternalLiveMap`
  - `(RTPO13d)` If the resolved value is an `InternalLiveCounter`, returns its current numeric value (equivalent to `PathObject#value`)
  - `(RTPO13e)` If the resolved value is a primitive, returns the value directly (equivalent to `PathObject#value`)
  - `(RTPO13f)` If path resolution fails, returns undefined/null per [RTPO3c1](#RTPO3c1)
  - `(RTPO13g)` Typed SDKs are not required to implement this method; see [RTTS3f](#RTTS3f)
- `(RTPO14)` `PathObject#compactJson` function:
  - `(RTPO14a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO14b)` Behaves identically to `PathObject#compact` ([RTPO13](#RTPO13)) except for the following differences, which ensure the result is JSON-serializable:
    - `(RTPO14b1)` `Binary` values are encoded as base64 strings instead of being included as-is
    - `(RTPO14b2)` Cyclic references are represented as an object with a single `objectId` property containing the Object ID of the referenced `InternalLiveMap`, instead of reusing the in-memory object reference
- `(RTPO15)` `PathObject#set` function:
  - `(RTPO15a)` Expects the following arguments:
    - `(RTPO15a1)` `key` `String` - the key to set the value for
    - `(RTPO15a2)` `value` - the value to assign to the key. Accepted types are the same as for `InternalLiveMap#set` ([RTLM20](#RTLM20))
  - `(RTPO15b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTPO15c)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3)). On failure, throws per [RTPO3c2](#RTPO3c2)
  - `(RTPO15d)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#set` ([RTLM20](#RTLM20)) with the provided `key` and `value`
  - `(RTPO15e)` If the resolved value is not an `InternalLiveMap`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007, indicating that the operation is not supported for the resolved object type
- `(RTPO16)` `PathObject#remove` function:
  - `(RTPO16a)` Expects the following arguments:
    - `(RTPO16a1)` `key` `String` - the key to remove the value for
  - `(RTPO16b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTPO16c)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3)). On failure, throws per [RTPO3c2](#RTPO3c2)
  - `(RTPO16d)` If the resolved value is an `InternalLiveMap`, delegates to `InternalLiveMap#remove` ([RTLM21](#RTLM21)) with the provided `key`
  - `(RTPO16e)` If the resolved value is not an `InternalLiveMap`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTPO17)` `PathObject#increment` function:
  - `(RTPO17a)` Expects the following arguments:
    - `(RTPO17a1)` `amount` `Number` (optional) - the amount by which to increment the counter value. Defaults to 1
  - `(RTPO17b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTPO17c)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3)). On failure, throws per [RTPO3c2](#RTPO3c2)
  - `(RTPO17d)` If the resolved value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#increment` ([RTLC12](#RTLC12)) with the provided `amount`
  - `(RTPO17e)` If the resolved value is not an `InternalLiveCounter`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTPO18)` `PathObject#decrement` function:
  - `(RTPO18a)` Expects the following arguments:
    - `(RTPO18a1)` `amount` `Number` (optional) - the amount by which to decrement the counter value. Defaults to 1
  - `(RTPO18b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTPO18c)` Resolves the path using the path resolution procedure ([RTPO3](#RTPO3)). On failure, throws per [RTPO3c2](#RTPO3c2)
  - `(RTPO18d)` If the resolved value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#decrement` ([RTLC13](#RTLC13)) with the provided `amount`
  - `(RTPO18e)` If the resolved value is not an `InternalLiveCounter`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTPO19)` `PathObject#subscribe` function:
  - `(RTPO19a)` Expects the following arguments:
    - `(RTPO19a1)` `listener` - a callback function that receives a `PathObjectSubscriptionEvent` ([RTPO19e](#RTPO19e))
    - `(RTPO19a2)` `options` `PathObjectSubscriptionOptions` (optional) - subscription options
  - `(RTPO19b)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTPO19c)` `PathObjectSubscriptionOptions` has the following properties:
    - `(RTPO19c1)` `depth` `Number` (optional) - controls how many levels of path nesting below the subscription path trigger the listener. Defaults to undefined/null. The `depth` value is interpreted by the subscription coverage rule in [RTO24c1](#RTO24c1); see [RTO24c2](#RTO24c2) for worked examples
      - `(RTPO19c1a)` If `depth` is provided and is not a positive integer, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 40003
  - `(RTPO19d)` Returns a [`Subscription`](../features#SUB1) object
  - `(RTPO19e)` The listener receives a `PathObjectSubscriptionEvent` object with:
    - `(RTPO19e1)` `object` - a `PathObject` pointing to the path where the change occurred
    - `(RTPO19e2)` `message` `PublicAPI::ObjectMessage` (optional) - if `LiveObjectUpdate.objectMessage` from the [RTLO4b4](#RTLO4b4) emission that triggered this event is populated and its `operation` field is populated, a `PublicAPI::ObjectMessage` ([PAOM1](#PAOM1)) derived from it per [PAOM3](#PAOM3); otherwise omitted
  - `(RTPO19f)` Adds a subscription to the `RealtimeObject`'s `PathObjectSubscriptionRegister` ([RTO24](#RTO24)) with subscribed path equal to this `PathObject`'s `path` (per [RTPO2a](#RTPO2a)), the provided `listener`, and the provided `options.depth`
  - `(RTPO19g)` This operation must not have any side effects on `RealtimeObject`, the underlying channel, or their status
  - `(RTPO19h)` (non-normative) SDKs may additionally expose an idiomatic streaming form of `subscribe`, on `PathObject` and on the `Instance` types that expose `subscribe` ([RTINS16](#RTINS16)) - e.g. JavaScript's `subscribeIterator()` returning an async iterator, or Swift's `events()` returning an `AsyncStream`. Terminating the stream deregisters the listener per [SUB2a](../features#SUB2a)

### Instance

An `Instance` holds a direct reference to a specific resolved `LiveObject` or primitive value. Unlike `PathObject` which is path-addressed and re-resolves on each call, `Instance` is identity-addressed: it follows the specific object it was created with, regardless of where that object sits in the graph.

- `(RTINS1)` The `Instance` class provides a direct-reference view of a `LiveObject` or primitive value
  - `(RTINS1a)` A specific SDK implementation may choose to expose a subset of the methods available on the `Instance` class based on the known underlying type. For example, the SDK may use type-specific class names (e.g. `LiveMapInstance`, `LiveCounterInstance`, `PrimitiveInstance`) that only expose the methods applicable to the wrapped type. The specification describes the general `Instance` class with the full set of methods
  - `(RTINS1b)` Typed SDKs (e.g. Java, Swift, Kotlin) must partition this class as described in [RTTS7](#RTTS7) through [RTTS10](#RTTS10)
- `(RTINS2)` `Instance` has the following internal properties:
  - `(RTINS2a)` `value` - a reference to the wrapped `LiveObject` or primitive value
- `(RTINS3)` `Instance#id` property:
  - `(RTINS3a)` If the wrapped value is a `LiveObject`, returns the `objectId` of that object
  - `(RTINS3b)` If the wrapped value is a primitive, returns undefined/null
- `(RTINS4)` `Instance#value` function:
  - `(RTINS4a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS4b)` If the wrapped value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#value` ([RTLC5](#RTLC5))
  - `(RTINS4c)` If the wrapped value is a primitive (`Boolean`, `Binary`, `Number`, `String`, `JsonArray`, `JsonObject`), returns the value directly
  - `(RTINS4d)` If the wrapped value is an `InternalLiveMap`, returns undefined/null
- `(RTINS5)` `Instance#get` function:
  - `(RTINS5a)` Expects the following arguments:
    - `(RTINS5a1)` `key` `String` - the key to look up
  - `(RTINS5b)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS5c)` If the wrapped value is an `InternalLiveMap`, looks up the value at `key` using `InternalLiveMap#get` ([RTLM5](#RTLM5)) and returns a new `Instance` wrapping the result. If the result is undefined/null, returns undefined/null
  - `(RTINS5d)` If the wrapped value is not an `InternalLiveMap`, returns undefined/null
- `(RTINS6)` `Instance#entries` function:
  - `(RTINS6a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS6b)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#entries` ([RTLM11](#RTLM11)) and returns an array of `[key, Instance]` pairs, where each `Instance` wraps the corresponding value
  - `(RTINS6c)` If the wrapped value is not an `InternalLiveMap`, returns an empty array
- `(RTINS7)` `Instance#keys` function:
  - `(RTINS7a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS7b)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#keys` ([RTLM12](#RTLM12))
  - `(RTINS7c)` If the wrapped value is not an `InternalLiveMap`, returns an empty array
- `(RTINS8)` `Instance#values` function:
  - `(RTINS8a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS8b)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#values` ([RTLM13](#RTLM13)) and returns an array of `Instance`s, where each `Instance` wraps the corresponding value
  - `(RTINS8c)` If the wrapped value is not an `InternalLiveMap`, returns an empty array
- `(RTINS9)` `Instance#size` function:
  - `(RTINS9a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS9b)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#size` ([RTLM10](#RTLM10))
  - `(RTINS9c)` If the wrapped value is not an `InternalLiveMap`, returns undefined/null
- `(RTINS10)` `Instance#compact` function:
  - `(RTINS10a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS10b)` Behaves identically to `PathObject#compact` ([RTPO13](#RTPO13)), but operates on the wrapped value directly instead of resolving a path
  - `(RTINS10c)` Typed SDKs are not required to implement this method; see [RTTS7d](#RTTS7d)
- `(RTINS11)` `Instance#compactJson` function:
  - `(RTINS11a)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS11b)` Behaves identically to `PathObject#compactJson` ([RTPO14](#RTPO14)), but operates on the wrapped value directly instead of resolving a path
  - `(RTINS11c)` This method must not return null. (Non-normative: the only null-returning case of [RTPO14](#RTPO14), path-resolution failure per [RTPO3c1](#RTPO3c1), cannot arise here because an `Instance` is always constructed from an already-resolved value - see [RTPO8c](#RTPO8c), [RTINS5c](#RTINS5c))
- `(RTINS12)` `Instance#set` function:
  - `(RTINS12a)` Expects the following arguments:
    - `(RTINS12a1)` `key` `String` - the key to set the value for
    - `(RTINS12a2)` `value` - the value to assign to the key. Accepted types are the same as for `InternalLiveMap#set` ([RTLM20](#RTLM20))
  - `(RTINS12b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTINS12c)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#set` ([RTLM20](#RTLM20)) with the provided `key` and `value`
  - `(RTINS12d)` If the wrapped value is not an `InternalLiveMap`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTINS13)` `Instance#remove` function:
  - `(RTINS13a)` Expects the following arguments:
    - `(RTINS13a1)` `key` `String` - the key to remove the value for
  - `(RTINS13b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTINS13c)` If the wrapped value is an `InternalLiveMap`, delegates to `InternalLiveMap#remove` ([RTLM21](#RTLM21)) with the provided `key`
  - `(RTINS13d)` If the wrapped value is not an `InternalLiveMap`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTINS14)` `Instance#increment` function:
  - `(RTINS14a)` Expects the following arguments:
    - `(RTINS14a1)` `amount` `Number` (optional) - the amount by which to increment the counter value. Defaults to 1
  - `(RTINS14b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTINS14c)` If the wrapped value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#increment` ([RTLC12](#RTLC12)) with the provided `amount`
  - `(RTINS14d)` If the wrapped value is not an `InternalLiveCounter`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTINS15)` `Instance#decrement` function:
  - `(RTINS15a)` Expects the following arguments:
    - `(RTINS15a1)` `amount` `Number` (optional) - the amount by which to decrement the counter value. Defaults to 1
  - `(RTINS15b)` Checks the write API preconditions per [RTO26](#RTO26)
  - `(RTINS15c)` If the wrapped value is an `InternalLiveCounter`, delegates to `InternalLiveCounter#decrement` ([RTLC13](#RTLC13)) with the provided `amount`
  - `(RTINS15d)` If the wrapped value is not an `InternalLiveCounter`, the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007
- `(RTINS16)` `Instance#subscribe` function:
  - `(RTINS16a)` Expects the following arguments:
    - `(RTINS16a1)` `listener` - a callback function that receives an `InstanceSubscriptionEvent` ([RTINS16e](#RTINS16e)) when the wrapped object is updated
  - `(RTINS16b)` Checks the access API preconditions per [RTO25](#RTO25)
  - `(RTINS16c)` If the wrapped value is not a `LiveObject` (i.e. it is a primitive), the library must throw an `ErrorInfo` error with `statusCode` 400 and `code` 92007, indicating that subscribe is not supported for primitive values
  - `(RTINS16d)` Subscribes to data updates on the underlying `LiveObject` using `LiveObject#subscribe` ([RTLO4b](#RTLO4b))
  - `(RTINS16e)` The listener receives an `InstanceSubscriptionEvent` object with:
    - `(RTINS16e1)` `object` - an `Instance` wrapping the underlying `LiveObject`
    - `(RTINS16e2)` `message` `PublicAPI::ObjectMessage` (optional) - if `LiveObjectUpdate.objectMessage` from the underlying `LiveObject#subscribe` notification is populated and its `operation` field is populated, a `PublicAPI::ObjectMessage` ([PAOM1](#PAOM1)) derived from it per [PAOM3](#PAOM3); otherwise omitted
  - `(RTINS16f)` Returns a [`Subscription`](../features#SUB1) object
  - `(RTINS16g)` The subscription is identity-based: it follows the specific `LiveObject` instance, regardless of where it sits in the graph
  - `(RTINS16h)` This operation must not have any side effects on `RealtimeObject`, the underlying channel, or their status

### Typed-SDK public API (statically-typed languages)

This section refines [RTPO1a](#RTPO1a) and [RTINS1a](#RTINS1a) for SDKs whose host language is statically typed (e.g. Java, Swift, Kotlin). It is normative for those SDKs. SDKs in dynamically-typed languages (e.g. JavaScript) may continue to expose the full `PathObject` ([RTPO1](#RTPO1)) and `Instance` ([RTINS1](#RTINS1)) classes unchanged.

Rationale (non-normative): the overwhelming majority of customer use-cases operate on a static domain model; typed SDKs should provide compile-time type-safety for that majority while keeping a dynamic escape hatch via the base classes ([RTTS3](#RTTS3), [RTTS7](#RTTS7)) and the `as*` view helpers ([RTTS5](#RTTS5), [RTTS9](#RTTS9)).

This section partitions the API surface of `PathObject` and `Instance` across a class hierarchy. It does not redefine per-method semantics; those remain authoritative in [RTPO\*](#RTPO1) and [RTINS\*](#RTINS1).

- `(RTTS1)` Scope
  - `(RTTS1a)` This section is normative for SDKs whose host language is statically typed and which expose typed sub-classes per [RTPO1a](#RTPO1a) and [RTINS1a](#RTINS1a). All such SDKs must agree on the partition described here, so that user code is portable between them
  - `(RTTS1b)` SDKs in dynamically-typed host languages are not required to expose these sub-classes; if they do, they must follow this partition
- `(RTTS2)` `ValueType` enum - the set of value categories a `PathObject` or `Instance` may wrap. Used by [RTTS4b](#RTTS4b) and [RTTS8a](#RTTS8a)
  - `(RTTS2a)` The enum has the following members. Names are illustrative; SDKs may use platform-idiomatic casing:
    - `(RTTS2a1)` `STRING` - corresponds to the `String` primitive
    - `(RTTS2a2)` `NUMBER` - corresponds to the `Number` primitive
    - `(RTTS2a3)` `BOOLEAN` - corresponds to the `Boolean` primitive
    - `(RTTS2a4)` `BINARY` - corresponds to the `Binary` primitive
    - `(RTTS2a5)` `JSON_OBJECT` - corresponds to the `JsonObject` primitive
    - `(RTTS2a6)` `JSON_ARRAY` - corresponds to the `JsonArray` primitive
    - `(RTTS2a7)` `LIVE_MAP` - corresponds to an `InternalLiveMap` ([RTLM1](#RTLM1))
    - `(RTTS2a8)` `LIVE_COUNTER` - corresponds to an `InternalLiveCounter` ([RTLC1](#RTLC1))
    - `(RTTS2a9)` `UNKNOWN` - indicates that a value is present but its type falls into none of the categories above. This is distinct from the absence of a value: `PathObject#getType` ([RTTS4b](#RTTS4b)) returns `null` (not `UNKNOWN`) when no value resolves at the path. See [RTTS8a](#RTTS8a) for when this member may appear on `Instance#getType`
- `(RTTS3)` Typed `PathObject` base class - the typed SDK's public root of the `PathObject` hierarchy. The base class exposes only those methods of [RTPO1](#RTPO1) whose return type and semantics are identical regardless of the resolved underlying type
  - `(RTTS3a)` Exposes `path` per [RTPO4](#RTPO4)
  - `(RTTS3b)` Exposes `instance` per [RTPO8](#RTPO8). The behaviour is identical on all sub-classes, including [RTPO8f](#RTPO8f) for primitive views (see [RTTS6e](#RTTS6e))
  - `(RTTS3c)` Exposes `compactJson` per [RTPO14](#RTPO14), with the SDK's generic, nullable JSON element type as its return type. Unlike the typed `Instance` sub-classes ([RTTS7a](#RTTS7a)), the typed `PathObject` sub-classes do not narrow this return type: a `PathObject` `as*` view is unchecked and `compactJson` may resolve to a value of any type, or fail to resolve and return null (per [RTPO3c1](#RTPO3c1)), so no narrower type can be guaranteed for any sub-class
  - `(RTTS3d)` Exposes `subscribe` per [RTPO19](#RTPO19). Typed SDKs must deliver the full `PathObjectSubscriptionEvent` payload defined in [RTPO19e](#RTPO19e) to the listener - both the `object` field ([RTPO19e1](#RTPO19e1)) and the optional `message` field ([RTPO19e2](#RTPO19e2)) - so that user code can inspect the `PublicAPI::ObjectMessage` ([PAOM1](#PAOM1)) that triggered the change. Typed SDKs must not expose a subscription-event type that omits the `message` accessor
  - `(RTTS3e)` Does not expose `get` ([RTPO5](#RTPO5)), `at` ([RTPO6](#RTPO6)), `value` ([RTPO7](#RTPO7)), `entries` ([RTPO9](#RTPO9)), `keys` ([RTPO10](#RTPO10)), `values` ([RTPO11](#RTPO11)), `size` ([RTPO12](#RTPO12)), `set` ([RTPO15](#RTPO15)), `remove` ([RTPO16](#RTPO16)), `increment` ([RTPO17](#RTPO17)) or `decrement` ([RTPO18](#RTPO18)) on the base class. Those are partitioned onto the sub-classes per [RTTS6](#RTTS6)
  - `(RTTS3f)` Does not expose `compact` ([RTPO13](#RTPO13)). Typed SDKs are not required to implement `compact`; `compactJson` is sufficient for the static-domain use-cases. This may be revisited in a future spec version
  - `(RTTS3g)` (non-normative) To traverse from a base `PathObject` reference into a map, callers take the map view first via `asLiveMap` ([RTTS5a](#RTTS5a)). For example, for a base `PathObject p`, deep navigation `p.asLiveMap().at("a.b.c")` is equivalent to successive `get` calls
  - `(RTTS3h)` (non-normative) Unlike the typed `Instance` base ([RTTS7e](#RTTS7e)), the typed `PathObject` base type must be directly instantiable. Navigation via `get` ([RTPO5](#RTPO5)) and `at` ([RTPO6](#RTPO6)) returns a base `PathObject` for a location whose underlying value has not been resolved - and may not even exist - so its type is not yet known and there is no typed sub-class to return. A typed sub-class is only produced once the caller selects one via an `as*` view helper ([RTTS5](#RTTS5))
- `(RTTS4)` Additional typed `PathObject` methods - point-in-time helpers that exist only on the typed base class. They have O(n) complexity in the path length because they resolve the path at call time, and are therefore exposed as methods (not properties) even in host languages that distinguish the two
  - `(RTTS4a)` `exists()` - returns `Boolean` indicating whether a value currently resolves at the stored path. The check is point-in-time and evaluates the local object tree at call time; the answer may change between this call and a subsequent operation as remote operations are applied. Useful as a guard before a write whose semantics depend on existence:
    - `(RTTS4a1)` Checks the access API preconditions per [RTO25](#RTO25)
    - `(RTTS4a2)` Performs the path resolution procedure ([RTPO3](#RTPO3))
    - `(RTTS4a3)` Returns `true` if path resolution succeeds; `false` if it fails per [RTPO3c](#RTPO3c)
  - `(RTTS4b)` `getType()` - returns the `ValueType` ([RTTS2](#RTTS2)) of the value currently resolved at the stored path, or `null` when no value resolves at the path (i.e. in exactly the cases where [RTTS4a](#RTTS4a) `exists` returns `false`). The return type must therefore be nullable in the public API:
    - `(RTTS4b1)` Checks the access API preconditions per [RTO25](#RTO25)
    - `(RTTS4b2)` Performs the path resolution procedure ([RTPO3](#RTPO3))
    - `(RTTS4b3)` If path resolution fails per [RTPO3c](#RTPO3c), returns `null`, indicating that no value exists at the path. Otherwise returns the matching `ValueType` member per [RTTS2a](#RTTS2a), or `UNKNOWN` if the resolved value falls into none of the categories defined in [RTTS2a1](#RTTS2a1) through [RTTS2a8](#RTTS2a8)
- `(RTTS5)` Typed `PathObject` `as*` view helpers - unchecked accessors that return a sub-class view representing the type the caller expects at this path, without performing any validation against current path resolution. The returned wrapper shares this `PathObject`'s `path` ([RTPO2a](#RTPO2a)) and `root` ([RTPO2b](#RTPO2b))
  - `(RTTS5a)` `asLiveMap()` returns a `LiveMapPathObject` ([RTTS6a](#RTTS6a))
  - `(RTTS5b)` `asLiveCounter()` returns a `LiveCounterPathObject` ([RTTS6b](#RTTS6b))
  - `(RTTS5c)` `asNumber()`, `asString()`, `asBoolean()`, `asBinary()`, `asJsonObject()`, `asJsonArray()` each return the corresponding primitive sub-class per [RTTS6c](#RTTS6c)
  - `(RTTS5d)` These helpers must not throw based on the current resolved type; they only re-wrap. Operations on the returned wrapper carry their own failure semantics:
    - `(RTTS5d1)` Read operations (`value`, `instance`, `entries`, `keys`, `values`, `size`, `compactJson`) follow [RTPO3c1](#RTPO3c1) - return null/empty if the resolved type does not match the wrapper's expectation
    - `(RTTS5d2)` Write and terminal operations (`set`, `remove`, `increment`, `decrement`) carry their own per-method failure semantics. They throw an `ErrorInfo` with `statusCode` 400 and `code` 92005 if the path does not resolve (per [RTPO3c2](#RTPO3c2)), or `code` 92007 if the path resolves but the value is not of the type the operation requires (per [RTPO15e](#RTPO15e) / [RTPO16e](#RTPO16e) for `set` / `remove`, and [RTPO17e](#RTPO17e) / [RTPO18e](#RTPO18e) for `increment` / `decrement`)
  - `(RTTS5e)` (non-normative) Callers needing a strict type-check before taking a view should use [RTTS4b](#RTTS4b) `getType` or [RTTS4a](#RTTS4a) `exists`
- `(RTTS6)` Typed `PathObject` sub-classes - the partition of methods across the hierarchy. Each sub-class extends [RTTS3](#RTTS3) and therefore inherits `path`, `instance`, `compactJson`, `subscribe`, `exists`, `getType`, and all `as*` helpers
  - `(RTTS6a)` `LiveMapPathObject` - adds `get` per [RTPO5](#RTPO5), `at` per [RTPO6](#RTPO6), `entries` per [RTPO9](#RTPO9), `keys` per [RTPO10](#RTPO10), `values` per [RTPO11](#RTPO11), `size` per [RTPO12](#RTPO12), `set` per [RTPO15](#RTPO15), `remove` per [RTPO16](#RTPO16). Failure semantics for each method when the path does not resolve to an `InternalLiveMap` are inherited from the referenced `RTPO*` clauses unchanged
  - `(RTTS6b)` `LiveCounterPathObject` - adds `increment` per [RTPO17](#RTPO17), `decrement` per [RTPO18](#RTPO18), and a `value()` method returning `Number?`. It returns the counter's value (per [RTPO7c](#RTPO7c)) when the resolved value is an `InternalLiveCounter`, and `null` otherwise - including when the path does not resolve (per [RTPO3c1](#RTPO3c1)) or resolves to a primitive or an `InternalLiveMap`. Unlike the general `value` ([RTPO7](#RTPO7)), it never returns a primitive value. SDKs may instead return the host's idiomatic floating-point type (e.g. `Double?`), since a counter's value is always a finite floating-point number per [RTLCV4a](#RTLCV4a)
  - `(RTTS6c)` Primitive `PathObject` sub-classes - one per primitive: `NumberPathObject`, `StringPathObject`, `BooleanPathObject`, `BinaryPathObject`, `JsonObjectPathObject`, `JsonArrayPathObject`. Each adds a `value()` method returning its corresponding primitive. It returns the resolved value only when that value is of the sub-class's exact primitive type, and `null` otherwise - including when the path does not resolve (per [RTPO3c1](#RTPO3c1)), resolves to a different primitive, or resolves to a `LiveObject` (so, unlike the general `value` ([RTPO7](#RTPO7)), `NumberPathObject#value()` never returns an `InternalLiveCounter`'s value). They do not expose `get`, `at`, or any write / iteration methods
  - `(RTTS6d)` The `PathObject` returned by `RealtimeObject#get` ([RTO23](#RTO23)) must be of static type `LiveMapPathObject` in typed SDKs. This is well-defined because [RTO23d](#RTO23d) always returns a `PathObject` rooted at the channel's root `InternalLiveMap` with an empty path
  - `(RTTS6e)` This clause has been replaced by [RTPO8f](#RTPO8f): `instance()` ([RTTS3b](#RTTS3b)) behaves per [RTPO8](#RTPO8) on all sub-classes, and the typed views do not filter or suppress it - on a primitive view it returns a new `Instance` wrapping the resolved primitive value
  - `(RTTS6f)` (non-normative) Sub-classes may share a common abstract intermediate super-class (e.g. `PrimitivePathObject`) for implementation convenience, as long as the public API surface seen by user code matches the partition above
  - `(RTTS6g)` (non-normative) The type-filtered `value()` semantics of `LiveCounterPathObject` ([RTTS6b](#RTTS6b)) and the primitive sub-classes ([RTTS6c](#RTTS6c)) are a typed-SDK refinement and have no equivalent in the dynamic `PathObject#value` ([RTPO7](#RTPO7)): [RTPO7](#RTPO7) returns a resolved `InternalLiveCounter`'s value and any resolved primitive without regard to an expected type, whereas these typed accessors return `null` unless the resolved value matches the sub-class's specific category. Implementers must not assume the broader [RTPO7](#RTPO7) behaviour when implementing these typed accessors
  - `(RTTS6h)` (non-normative) The Swift SDK collapses the six primitive view helpers ([RTTS5c](#RTTS5c)) and sub-classes ([RTTS6c](#RTTS6c); [RTTS10c](#RTTS10c) on the `Instance` side) into a single `asPrimitive()` / `PrimitivePathObject` / `PrimitiveInstance` fronting a `Primitive` enum; the per-type filtering above is performed by the caller via pattern-matching over the enum
- `(RTTS7)` Typed `Instance` base class - the typed SDK's public root of the `Instance` hierarchy. The base class exposes only those methods of [RTINS1](#RTINS1) whose return type and semantics are identical regardless of the wrapped underlying type
  - `(RTTS7a)` Exposes `compactJson` per [RTINS11](#RTINS11). The non-null invariant is universal per [RTINS11c](#RTINS11c); typed SDKs must reflect this by giving `Instance#compactJson` a non-nullable return type in the public API. The base `Instance#compactJson` returns the SDK's generic JSON element type (the common super-type of the narrowed types below). Where the host language additionally supports covariant return types, sub-classes may narrow this return type covariantly (sound here because an `Instance`'s wrapped type is fixed and known - contrast `PathObject` per [RTTS3c](#RTTS3c)); implementations may choose not to narrow. When an SDK does narrow, the canonical narrowed return type per sub-class is:
    - `(RTTS7a1)` a JSON object for `LiveMapInstance` ([RTTS10a](#RTTS10a)) and `JsonObjectInstance` ([RTTS10c](#RTTS10c))
    - `(RTTS7a2)` a JSON array for `JsonArrayInstance` ([RTTS10c](#RTTS10c))
    - `(RTTS7a3)` a JSON primitive (a scalar JSON value) for `LiveCounterInstance` ([RTTS10b](#RTTS10b)), `NumberInstance`, `StringInstance`, `BooleanInstance` and `BinaryInstance` ([RTTS10c](#RTTS10c))
  - `(RTTS7b)` Does not expose `subscribe` ([RTINS16](#RTINS16)) on the base class. `subscribe` is partitioned onto `LiveMapInstance` ([RTTS10a](#RTTS10a)) and `LiveCounterInstance` ([RTTS10b](#RTTS10b)) only. Rationale (non-normative): in a typed SDK every `Instance` reference has a known concrete type (or knowable via [RTTS8a](#RTTS8a) `getType`), and `subscribe` is meaningful only on `LiveObject` instances ([RTINS16c](#RTINS16c) already requires the dynamic-SDK form to throw on primitives). Moving the method off the base turns that limitation into a compile-time contract
  - `(RTTS7c)` Does not expose `id` ([RTINS3](#RTINS3)), `value` ([RTINS4](#RTINS4)), `get` ([RTINS5](#RTINS5)), `entries` ([RTINS6](#RTINS6)), `keys` ([RTINS7](#RTINS7)), `values` ([RTINS8](#RTINS8)), `size` ([RTINS9](#RTINS9)), `set` ([RTINS12](#RTINS12)), `remove` ([RTINS13](#RTINS13)), `increment` ([RTINS14](#RTINS14)) or `decrement` ([RTINS15](#RTINS15)) on the base class. Those are partitioned onto the sub-classes per [RTTS10](#RTTS10)
  - `(RTTS7d)` Does not expose `compact` ([RTINS10](#RTINS10)). See [RTTS3f](#RTTS3f) for rationale
  - `(RTTS7e)` (non-normative) Unlike the typed `PathObject` base ([RTTS3h](#RTTS3h)), the typed `Instance` base type need never be instantiated directly and may be abstract / non-instantiable. An `Instance` is only ever obtained from an already-resolved value whose type is therefore known at construction time - for example via `PathObject#instance` ([RTPO8c](#RTPO8c)) or `Instance#get` ([RTINS5c](#RTINS5c)) - so a typed SDK can always construct the matching concrete sub-class of [RTTS10](#RTTS10). Consequently there is no "untyped `Instance`" the way there is an unresolved base `PathObject`: every `Instance` a caller can hold is one of the concrete typed sub-classes
- `(RTTS8)` Typed `Instance` extension property - a helper introduced by the typed-SDK variant. Unlike [RTTS4](#RTTS4) on `PathObject`, an `Instance` is bound to a resolved value at construction time, so the helper has O(1) complexity and is therefore exposed as a property in host languages that distinguish properties from methods
  - `(RTTS8a)` `getType` - returns the `ValueType` ([RTTS2](#RTTS2)) of the wrapped value. Returns the matching `ValueType` member per [RTTS2a](#RTTS2a). Must not return `UNKNOWN` in normal operation because an `Instance` is always constructed from a resolved value (see e.g. [RTPO8c](#RTPO8c), [RTINS5c](#RTINS5c)); see [RTTS2a9](#RTTS2a9) for the future-compatibility caveat
  - `(RTTS8b)` There is no `exists` helper on `Instance`, because an `Instance` is only ever constructed when it wraps a resolved value; the existence question is unambiguous
- `(RTTS9)` Typed `Instance` `as*` view helpers - checked accessors. Unlike the unchecked `PathObject` views ([RTTS5](#RTTS5)), an `Instance` wraps an already-resolved value of a known, fixed type ([RTTS8a](#RTTS8a)), so a mismatched request is a programming error and these helpers throw rather than re-wrap ([RTTS9d](#RTTS9d)). Exposed as properties in host languages that distinguish properties from methods and support throwing property accessors; host languages without throwing property accessors may expose these as methods instead, since the wrapped value is already resolved
  - `(RTTS9a)` `asLiveMap` returns a `LiveMapInstance` ([RTTS10a](#RTTS10a))
  - `(RTTS9b)` `asLiveCounter` returns a `LiveCounterInstance` ([RTTS10b](#RTTS10b))
  - `(RTTS9c)` `asNumber`, `asString`, `asBoolean`, `asBinary`, `asJsonObject`, `asJsonArray` each return the corresponding primitive sub-class per [RTTS10c](#RTTS10c)
  - `(RTTS9d)` If the wrapped value is not of the requested type, these helpers must fail fast: throw a platform-appropriate unchecked exception indicating the type mismatch (e.g. `IllegalStateException`), or equivalently an `ErrorInfo` with `statusCode` 400 and `code` 92007. This differs from the unchecked `PathObject` views ([RTTS5d](#RTTS5d)), which never throw, because an `Instance`'s wrapped type is known and fixed at construction time and so a mismatched request cannot be a transient resolution artefact. A matching request returns the typed sub-class view; that view therefore always matches the wrapped type, so its own read/write operations cannot fail on a type mismatch
    - `(RTTS9d1)` (non-normative) Callers needing to discriminate the type before requesting a view should use [RTTS8a](#RTTS8a) `getType`
  - `(RTTS9e)` (non-normative) Languages with exhaustive sum types may replace the abstract `Instance` base and these view helpers with a discriminated union (e.g. Swift's `enum Instance` with `liveMap` / `liveCounter` / `primitive` cases); discrimination is then compile-time-exhaustive and the [RTTS9d](#RTTS9d) failure path cannot occur
- `(RTTS10)` Typed `Instance` sub-classes - the partition of methods across the hierarchy. Each sub-class extends [RTTS7](#RTTS7) and therefore inherits `compactJson`, `getType`, and all `as*` helpers. Note that `subscribe` is not inherited from the base - see [RTTS7b](#RTTS7b)
  - `(RTTS10a)` `LiveMapInstance` - adds `id` per [RTINS3a](#RTINS3a) with a non-nullable `String` return type (id is exposed only on LiveObject sub-types); `get` per [RTINS5](#RTINS5); `entries` per [RTINS6](#RTINS6); `keys` per [RTINS7](#RTINS7); `values` per [RTINS8](#RTINS8); `size` per [RTINS9](#RTINS9) with a non-nullable `Number` return type (since the wrapped value is always an `InternalLiveMap`, [RTINS9c](#RTINS9c) cannot trigger); `set` per [RTINS12](#RTINS12); `remove` per [RTINS13](#RTINS13); `subscribe` per [RTINS16](#RTINS16); and `compactJson` narrowed to a JSON object per [RTTS7a1](#RTTS7a1). Typed SDKs must deliver the full `InstanceSubscriptionEvent` payload defined in [RTINS16e](#RTINS16e) to the listener - both the `object` field ([RTINS16e1](#RTINS16e1)) and the optional `message` field ([RTINS16e2](#RTINS16e2)) - and must not expose a subscription-event type that omits the `message` accessor
  - `(RTTS10b)` `LiveCounterInstance` - adds `id` per [RTINS3a](#RTINS3a) (non-nullable `String`); a `value()` method delegating to [RTINS4](#RTINS4) with a non-nullable `Number` return type (which SDKs may instead expose as the host's idiomatic floating-point type, e.g. `Double`, since a counter's value is always a finite floating-point number per [RTLCV4a](#RTLCV4a)); `increment` per [RTINS14](#RTINS14); `decrement` per [RTINS15](#RTINS15); `subscribe` per [RTINS16](#RTINS16) with the same `InstanceSubscriptionEvent` payload requirements as [RTTS10a](#RTTS10a); and `compactJson` narrowed to a JSON primitive per [RTTS7a3](#RTTS7a3)
  - `(RTTS10c)` Primitive `Instance` sub-classes - one per primitive: `NumberInstance`, `StringInstance`, `BooleanInstance`, `BinaryInstance`, `JsonObjectInstance`, `JsonArrayInstance`. Each adds a `value()` method delegating to [RTINS4](#RTINS4) with a non-nullable return type of its corresponding primitive, and covariantly narrows `compactJson` per [RTTS7a](#RTTS7a): `JsonObjectInstance` to a JSON object ([RTTS7a1](#RTTS7a1)), `JsonArrayInstance` to a JSON array ([RTTS7a2](#RTTS7a2)), and `NumberInstance`/`StringInstance`/`BooleanInstance`/`BinaryInstance` to a JSON primitive ([RTTS7a3](#RTTS7a3)). These sub-classes are read-only - they do not expose `id` (primitive instances have no object id per [RTINS3b](#RTINS3b)), `get`, `set`, `remove`, `increment`, `decrement`, `entries`, `keys`, `values`, `size`, or `subscribe`. The absence of `subscribe` is a compile-time enforcement of the constraint already imposed at runtime by [RTINS16c](#RTINS16c)
  - `(RTTS10d)` (non-normative) Sub-classes may share a common abstract intermediate super-class (e.g. `PrimitiveInstance`) for implementation convenience, as long as the public API surface seen by user code matches the partition above
- `(RTTS11)` Typed write-value type - typed SDKs should expose a public value type, commonly named `LiveMapValue`, as the carrier of the map set-value union (`Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap` - see [RTLM20](#RTLM20), [RTPO15](#RTPO15), [RTINS12](#RTINS12)) accepted by `set`, constructed in a platform-idiomatic way
  - `(RTTS11a)` (non-normative) For example, Java exposes `LiveMapValue` as an abstract class with `of(...)` static factories; Swift exposes it as an enum with literal conformances

### PublicAPI::ObjectMessage

- `(PAOM1)` A `PublicAPI::ObjectMessage` is the user-facing representation of an inbound `ObjectMessage` ([OM1](../features#OM1)) that carried an operation. It is delivered to user subscription listeners (see [RTPO19e2](#RTPO19e2), [RTINS16e2](#RTINS16e2)) so that user code can inspect the metadata of the message that triggered an object change. The `PublicAPI::` prefix is used to avoid a name clash with `ObjectMessage`; SDKs expose this type to users as `ObjectMessage`.
- `(PAOM2)` The attributes available in a `PublicAPI::ObjectMessage` are:
  - `(PAOM2a)` `id` string (optional) - the `id` ([OM2a](../features#OM2a)) of the source `ObjectMessage`
  - `(PAOM2b)` `clientId` string (optional) - the `clientId` ([OM2b](../features#OM2b)) of the source `ObjectMessage`
  - `(PAOM2c)` `connectionId` string (optional) - the `connectionId` ([OM2c](../features#OM2c)) of the source `ObjectMessage`
  - `(PAOM2d)` `timestamp` Time (optional) - the `timestamp` ([OM2e](../features#OM2e)) of the source `ObjectMessage`
  - `(PAOM2e)` `channel` string - the name of the channel on which the source `ObjectMessage` was received
  - `(PAOM2f)` `operation` `PublicAPI::ObjectOperation` ([PAOOP1](#PAOOP1)) - a `PublicAPI::ObjectOperation` derived per [PAOOP3](#PAOOP3) from the `operation` ([OM2f](../features#OM2f)) of the source `ObjectMessage`
  - `(PAOM2g)` `serial` string (optional) - the `serial` ([OM2h](../features#OM2h)) of the source `ObjectMessage`
  - `(PAOM2h)` `serialTimestamp` Time (optional) - the `serialTimestamp` ([OM2j](../features#OM2j)) of the source `ObjectMessage`
  - `(PAOM2i)` `siteCode` string (optional) - the `siteCode` ([OM2i](../features#OM2i)) of the source `ObjectMessage`
  - `(PAOM2j)` `extras` JSON-encodable object (optional) - the `extras` ([OM2d](../features#OM2d)) of the source `ObjectMessage`
- `(PAOM3)` To construct a `PublicAPI::ObjectMessage` from a source `ObjectMessage` received on a channel `channel`:
  - `(PAOM3a)` Preconditions (callers are responsible for ensuring these):
    - `(PAOM3a1)` The source `ObjectMessage` has its `operation` ([OM2f](../features#OM2f)) field populated
  - `(PAOM3b)` Set the `channel` attribute to `channel.name`
  - `(PAOM3c)` Copy `id`, `clientId`, `connectionId`, `timestamp`, `serial`, `serialTimestamp`, `siteCode`, and `extras` from the source `ObjectMessage` to the corresponding attributes of the `PublicAPI::ObjectMessage`
  - `(PAOM3d)` Set `operation` to a `PublicAPI::ObjectOperation` derived per [PAOOP3](#PAOOP3) from the `operation` ([OM2f](../features#OM2f)) of the source `ObjectMessage`

### PublicAPI::ObjectOperation

- `(PAOOP1)` A `PublicAPI::ObjectOperation` is the user-facing representation of an `ObjectOperation` ([OOP1](../features#OOP1)). It is the type of the `operation` attribute of a `PublicAPI::ObjectMessage` ([PAOM2f](#PAOM2f)). The `PublicAPI::` prefix is used to avoid a name clash with `ObjectOperation`; SDKs expose this type to users as `ObjectOperation`. It differs from `ObjectOperation` in that it does not carry the `mapCreateWithObjectId` ([OOP3p](../features#OOP3p)) or `counterCreateWithObjectId` ([OOP3q](../features#OOP3q)) variants: these are outbound-only representations that are resolved back to their derived `MapCreate` / `CounterCreate` forms when constructing a `PublicAPI::ObjectOperation`.
- `(PAOOP2)` The attributes available in a `PublicAPI::ObjectOperation` are:
  - `(PAOOP2a)` `action` `ObjectOperationAction` ([OOP2](../features#OOP2)) - the `action` ([OOP3a](../features#OOP3a)) of the source `ObjectOperation`
  - `(PAOOP2b)` `objectId` string - the `objectId` ([OOP3b](../features#OOP3b)) of the source `ObjectOperation`
  - `(PAOOP2c)` `mapCreate` `MapCreate` (optional) - the `MapCreate` payload, if applicable (see [PAOOP3b](#PAOOP3b))
  - `(PAOOP2d)` `mapSet` `MapSet` (optional) - the `mapSet` ([OOP3k](../features#OOP3k)) of the source `ObjectOperation`
  - `(PAOOP2e)` `mapRemove` `MapRemove` (optional) - the `mapRemove` ([OOP3l](../features#OOP3l)) of the source `ObjectOperation`
  - `(PAOOP2f)` `counterCreate` `CounterCreate` (optional) - the `CounterCreate` payload, if applicable (see [PAOOP3c](#PAOOP3c))
  - `(PAOOP2g)` `counterInc` `CounterInc` (optional) - the `counterInc` ([OOP3n](../features#OOP3n)) of the source `ObjectOperation`
  - `(PAOOP2h)` `objectDelete` `ObjectDelete` (optional) - the `objectDelete` ([OOP3o](../features#OOP3o)) of the source `ObjectOperation`
  - `(PAOOP2i)` `mapClear` `MapClear` (optional) - the `mapClear` ([OOP3r](../features#OOP3r)) of the source `ObjectOperation`
- `(PAOOP3)` To construct a `PublicAPI::ObjectOperation` from a source `ObjectOperation`:
  - `(PAOOP3a)` Copy `action`, `objectId`, `mapSet`, `mapRemove`, `counterInc`, `objectDelete`, and `mapClear` from the source `ObjectOperation` to the corresponding attributes of the `PublicAPI::ObjectOperation`
  - `(PAOOP3b)` Set `mapCreate` as follows:
    - `(PAOOP3b1)` If `mapCreate` ([OOP3j](../features#OOP3j)) is present on the source, set `mapCreate` to that value
    - `(PAOOP3b2)` Else if `mapCreateWithObjectId` ([OOP3p](../features#OOP3p)) is present on the source, set `mapCreate` to the `MapCreate` from which it was derived (retained per [RTLMV4j5](#RTLMV4j5))
    - `(PAOOP3b3)` Otherwise omit `mapCreate`
  - `(PAOOP3c)` Set `counterCreate` as follows:
    - `(PAOOP3c1)` If `counterCreate` ([OOP3m](../features#OOP3m)) is present on the source, set `counterCreate` to that value
    - `(PAOOP3c2)` Else if `counterCreateWithObjectId` ([OOP3q](../features#OOP3q)) is present on the source, set `counterCreate` to the `CounterCreate` from which it was derived (retained per [RTLCV4g5](#RTLCV4g5))
    - `(PAOOP3c3)` Otherwise omit `counterCreate`

## Interface Definition {#idl}

Describes types for RestObject and RealtimeObject.\
Types and their properties/methods are public and exposed to users by default. An `internal` label may be used to indicate that a type or its property/method must not be exposed to users and is intended for internal SDK use only.

    class RestObject: // RSO*
      get(RestObjectGetParams params?) => io RestObjectGetCompactResult | RestObjectGetFullResult // RSO2
      publish(RestObjectOperation | RestObjectOperation[] op) => io RestObjectPublishResult // RSO3
      generateObjectId(RestObjectGenerateIdBody createBody) => RestObjectGenerateIdResult // RSO4

    class RestObjectGetParams: // RSO2a1
      objectId: String? // RSO2a1a
      path: String? // RSO2a1b
      compact: Boolean default true // RSO2a1c

    class RestObjectOperation: // RSO5
      id: String? // RSO5a1
      objectId: String? // RSO5a2
      path: String? // RSO5a3
      mapCreate: RestObjectMapCreate? // RSO5c
      mapCreateWithObjectId: RestObjectCreateWithObjectId? // RSO5d
      mapSet: RestObjectMapSet? // RSO5e
      mapRemove: RestObjectMapRemove? // RSO5f
      counterCreate: RestObjectCounterCreate? // RSO5g
      counterCreateWithObjectId: RestObjectCreateWithObjectId? // RSO5h
      counterInc: RestObjectCounterInc? // RSO5i

    class RestObjectMapCreate: // RSO5c
      semantics: ObjectsMapSemantics // RSO5c1
      entries: Dict<String, RestObjectMapEntry> // RSO5c2

    class RestObjectMapSet: // RSO5e
      key: String // RSO5e1
      value: PublishObjectData // RSO5e2

    class RestObjectMapRemove: // RSO5f
      key: String // RSO5f1

    class RestObjectCounterCreate: // RSO5g
      count: Number // RSO5g1

    class RestObjectCounterInc: // RSO5i
      number: Number // RSO5i1

    class RestObjectCreateWithObjectId: // RSO5d, RSO5h
      initialValue: String // RSO5d1
      nonce: String // RSO5d2

    class RestObjectMapEntry: // RSO13
      data: PublishObjectData // RSO13a

    class PublishObjectData: // RSO7
      string: String? // RSO7a
      number: Number? // RSO7b
      boolean: Boolean? // RSO7c
      bytes: Binary? // RSO7d
      json: JsonObject | JsonArray? // RSO7e
      objectId: String? // RSO7f

    class RestObjectGenerateIdBody: // RSO12
      mapCreate: RestObjectMapCreate? // RSO12a
      counterCreate: RestObjectCounterCreate? // RSO12b

    class RestObjectPublishResult: // RSO10
      messageId: String // RSO10a
      channel: String // RSO10b
      objectIds: [String] // RSO10c

    class RestObjectGenerateIdResult: // RSO11
      objectId: String // RSO11a
      nonce: String // RSO11b
      initialValue: String // RSO11c

    class RestLiveMap: // RSO14
      objectId: String // RSO14a
      map: { semantics: ObjectsMapSemantics, entries: Dict<String, RestLiveMapEntry> } // RSO14b, RSO14c

    class RestLiveCounter: // RSO15
      objectId: String // RSO15a
      counter: { data: { number: Number } } // RSO15b

    class RestLiveMapEntry: // RSO16
      data: RestObjectGetFullResult // RSO16a

    // RestObjectGetCompactResult (RSO8) is opaque to the library and not modelled here.
    // RestObjectGetFullResult (RSO9) is a discriminated union of RestLiveMap, RestLiveCounter,
    // ObjectData, and a forwards-compatibility fallback; see the corresponding spec clauses.

    class RealtimeObject: // RTO*
      get() => io PathObject // RTO23
      on(ObjectsEvent event, (() ->) callback) -> StatusSubscription // RTO18
      off(() ->) // RTO19
      publish(ObjectMessage[]) => io PublishResult // RTO15, internal
      publishAndApply(ObjectMessage[]) => io // RTO20, internal

    enum ObjectsSyncState: // RTO17a
      INITIALIZED // RTO17a1
      SYNCING // RTO17a2
      SYNCED // RTO17a3

    enum ObjectsEvent: // RTO18b
      SYNCING // RTO18b1
      SYNCED // RTO18b2

    enum ObjectsOperationSource: // RTO22, internal
      LOCAL // RTO22a
      CHANNEL // RTO22b

    interface StatusSubscription: // RTO18f
      off() // RTO18f1

    class LiveObject: // RTLO*, internal
      objectId: String // RTLO3a
      siteTimeserials: Dict<String, String> // RTLO3b
      createOperationIsMerged: Boolean // RTLO3c
      isTombstone: Boolean // RTLO3d
      tombstonedAt: Time? // RTLO3e
      parentReferences: Dict<String, Set<String>> // RTLO3f
      canApplyOperation(ObjectMessage) -> Boolean // RTLO4a
      tombstone(ObjectMessage) -> LiveObjectUpdate // RTLO4e
      getFullPaths() -> String[][] // RTLO4f
      addParentReference(InternalLiveMap parent, String key) // RTLO4g
      removeParentReference(InternalLiveMap parent, String key) // RTLO4h
      subscribe((LiveObjectUpdate) ->) -> Subscription // RTLO4b

    interface LiveObjectUpdate: // RTLO4b4, internal
      update: Object // RTLO4b4a
      noop: Boolean // RTLO4b4b
      objectMessage: ObjectMessage? // RTLO4b4d
      tombstone: Boolean // RTLO4b4e

    class InternalLiveCounter extends LiveObject: // RTLC*, RTLC1, internal
      value() -> Number // RTLC5
      increment(Number amount) => io // RTLC12
      decrement(Number amount) => io // RTLC13

    interface LiveCounterUpdate extends LiveObjectUpdate: // RTLC11, RTLC11a, internal
      update: { amount: Number } // RTLC11b, RTLC11b1

    class InternalLiveMap extends LiveObject: // RTLM*, RTLM1, internal
      clearTimeserial: String? // RTLM25
      get(key: String) -> (Boolean | Binary | Number | String | JsonArray | JsonObject | InternalLiveCounter | InternalLiveMap)? // RTLM5
      size() -> Number // RTLM10
      entries() -> [String, (Boolean | Binary | Number | String | JsonArray | JsonObject | InternalLiveCounter | InternalLiveMap)?][] // RTLM11
      keys() -> String[] // RTLM12
      values() -> (Boolean | Binary | Number | String | JsonArray | JsonObject | InternalLiveCounter | InternalLiveMap)?[] // RTLM13
      set(String key, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap) value) => io // RTLM20; LiveCounter/LiveMap are creation value types (RTLCV1, RTLMV1), not graph objects
      remove(String key) => io // RTLM21

    interface LiveMapUpdate extends LiveObjectUpdate: // RTLM18, RTLM18a, internal
      update: Dict<String, 'updated' | 'removed'> // RTLM18b

    class LiveCounter: // RTLCV*; immutable creation value type, evaluated per RTLCV4 - distinct from InternalLiveCounter
      count: Number // RTLCV2a, internal
      static create(Number initialCount?) -> LiveCounter // RTLCV3

    class LiveMap: // RTLMV*; immutable creation value type, evaluated per RTLMV4 - distinct from InternalLiveMap
      entries: Dict<String, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap)>? // RTLMV2a, internal
      static create(Dict<String, Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap> entries?) -> LiveMap // RTLMV3

    interface PathObjectSubscriptionEvent: // RTPO19e
      object: PathObject // RTPO19e1
      message: PublicAPI::ObjectMessage? // RTPO19e2

    interface PathObjectSubscriptionOptions: // RTPO19c
      depth: Number? // RTPO19c1

    interface InstanceSubscriptionEvent: // RTINS16e
      object: Instance // RTINS16e1
      message: PublicAPI::ObjectMessage? // RTINS16e2

    class PublicAPI::ObjectMessage: // PAOM*
      id: String? // PAOM2a
      clientId: String? // PAOM2b
      connectionId: String? // PAOM2c
      timestamp: Time? // PAOM2d
      channel: String // PAOM2e
      operation: PublicAPI::ObjectOperation // PAOM2f
      serial: String? // PAOM2g
      serialTimestamp: Time? // PAOM2h
      siteCode: String? // PAOM2i
      extras: JsonObject? // PAOM2j

    class PublicAPI::ObjectOperation: // PAOOP*
      action: ObjectOperationAction // PAOOP2a
      objectId: String // PAOOP2b
      mapCreate: MapCreate? // PAOOP2c
      mapSet: MapSet? // PAOOP2d
      mapRemove: MapRemove? // PAOOP2e
      counterCreate: CounterCreate? // PAOOP2f
      counterInc: CounterInc? // PAOOP2g
      objectDelete: ObjectDelete? // PAOOP2h
      mapClear: MapClear? // PAOOP2i

    class PathObject: // RTPO*
      path() -> String // RTPO4
      get(String key) -> PathObject // RTPO5
      at(String path) -> PathObject // RTPO6
      value() -> (Boolean | Binary | Number | String | JsonArray | JsonObject)? // RTPO7
      instance() -> Instance? // RTPO8
      entries() -> [String, PathObject][] // RTPO9
      keys() -> String[] // RTPO10
      values() -> PathObject[] // RTPO11
      size() -> Number? // RTPO12
      compact() -> Object? // RTPO13
      compactJson() -> Object? // RTPO14
      set(String key, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap) value) => io // RTPO15
      remove(String key) => io // RTPO16
      increment(Number amount?) => io // RTPO17
      decrement(Number amount?) => io // RTPO18
      subscribe((PathObjectSubscriptionEvent) -> listener, PathObjectSubscriptionOptions? options) -> Subscription // RTPO19

    class Instance: // RTINS*
      id: String? // RTINS3
      value() -> (Boolean | Binary | Number | String | JsonArray | JsonObject)? // RTINS4
      get(String key) -> Instance? // RTINS5
      entries() -> [String, Instance][] // RTINS6
      keys() -> String[] // RTINS7
      values() -> Instance[] // RTINS8
      size() -> Number? // RTINS9
      compact() -> Object? // RTINS10
      compactJson() -> Object // RTINS11
      set(String key, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap) value) => io // RTINS12
      remove(String key) => io // RTINS13
      increment(Number amount?) => io // RTINS14
      decrement(Number amount?) => io // RTINS15
      subscribe((InstanceSubscriptionEvent) -> listener) -> Subscription // RTINS16

    // === Typed-SDK variant (RTTS1-RTTS10) =====================================
    // Statically-typed SDKs (Java/Swift/Kotlin) expose the hierarchy below in
    // place of the monomorphic `class PathObject` / `class Instance` above.
    // ==========================================================================

    enum ValueType: // RTTS2
      STRING       // RTTS2a1
      NUMBER       // RTTS2a2
      BOOLEAN      // RTTS2a3
      BINARY       // RTTS2a4
      JSON_OBJECT  // RTTS2a5
      JSON_ARRAY   // RTTS2a6
      LIVE_MAP     // RTTS2a7
      LIVE_COUNTER // RTTS2a8
      UNKNOWN      // RTTS2a9

    class PathObject: // RTTS3
      path() -> String // RTPO4
      instance() -> Instance? // RTPO8
      compactJson() -> Object? // RTPO14
      subscribe((PathObjectSubscriptionEvent) -> listener, PathObjectSubscriptionOptions? options) -> Subscription // RTPO19
      exists() -> Boolean // RTTS4a
      getType() -> ValueType? // RTTS4b
      asLiveMap() -> LiveMapPathObject // RTTS5a
      asLiveCounter() -> LiveCounterPathObject // RTTS5b
      asNumber() -> NumberPathObject // RTTS5c
      asString() -> StringPathObject // RTTS5c
      asBoolean() -> BooleanPathObject // RTTS5c
      asBinary() -> BinaryPathObject // RTTS5c
      asJsonObject() -> JsonObjectPathObject // RTTS5c
      asJsonArray() -> JsonArrayPathObject // RTTS5c

    class LiveMapPathObject extends PathObject: // RTTS6a
      get(String key) -> PathObject // RTPO5
      at(String path) -> PathObject // RTPO6
      entries() -> [String, PathObject][] // RTPO9
      keys() -> String[] // RTPO10
      values() -> PathObject[] // RTPO11
      size() -> Number? // RTPO12
      set(String key, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap) value) => io // RTPO15
      remove(String key) => io // RTPO16

    class LiveCounterPathObject extends PathObject: // RTTS6b
      value() -> Number? // RTPO7
      increment(Number amount?) => io // RTPO17
      decrement(Number amount?) => io // RTPO18

    class NumberPathObject     extends PathObject: value() -> Number?     // RTTS6c
    class StringPathObject     extends PathObject: value() -> String?     // RTTS6c
    class BooleanPathObject    extends PathObject: value() -> Boolean?    // RTTS6c
    class BinaryPathObject     extends PathObject: value() -> Binary?     // RTTS6c
    class JsonObjectPathObject extends PathObject: value() -> JsonObject? // RTTS6c
    class JsonArrayPathObject  extends PathObject: value() -> JsonArray?  // RTTS6c

    abstract class Instance: // RTTS7 (abstract / non-instantiable - see RTTS7e)
      compactJson() -> Object // RTINS11 (non-nullable per RTINS11c; generic JSON element type, sub-classes narrow per RTTS7a)
      getType: ValueType // RTTS8a
      asLiveMap: LiveMapInstance // RTTS9a
      asLiveCounter: LiveCounterInstance // RTTS9b
      asNumber: NumberInstance // RTTS9c
      asString: StringInstance // RTTS9c
      asBoolean: BooleanInstance // RTTS9c
      asBinary: BinaryInstance // RTTS9c
      asJsonObject: JsonObjectInstance // RTTS9c
      asJsonArray: JsonArrayInstance // RTTS9c

    class LiveMapInstance extends Instance: // RTTS10a
      id: String // RTINS3a (non-nullable; id exists only on LiveObject sub-types)
      compactJson() -> JsonObject // RTTS7a1 (narrowed)
      get(String key) -> Instance? // RTINS5
      entries() -> [String, Instance][] // RTINS6
      keys() -> String[] // RTINS7
      values() -> Instance[] // RTINS8
      size() -> Number // RTINS9 (non-nullable; RTINS9c cannot trigger)
      set(String key, (Boolean | Binary | Number | String | JsonArray | JsonObject | LiveCounter | LiveMap) value) => io // RTINS12
      remove(String key) => io // RTINS13
      subscribe((InstanceSubscriptionEvent) -> listener) -> Subscription // RTINS16, RTTS7b

    class LiveCounterInstance extends Instance: // RTTS10b
      id: String // RTINS3a (non-nullable; id exists only on LiveObject sub-types)
      compactJson() -> JsonPrimitive // RTTS7a3 (narrowed)
      value() -> Number // RTINS4 (non-nullable)
      increment(Number amount?) => io // RTINS14
      decrement(Number amount?) => io // RTINS15
      subscribe((InstanceSubscriptionEvent) -> listener) -> Subscription // RTINS16, RTTS7b

    class NumberInstance extends Instance: // RTTS10c
      value() -> Number
      compactJson() -> JsonPrimitive // RTTS7a3 (narrowed)

    class StringInstance extends Instance: // RTTS10c
      value() -> String
      compactJson() -> JsonPrimitive // RTTS7a3 (narrowed)

    class BooleanInstance extends Instance: // RTTS10c
      value() -> Boolean
      compactJson() -> JsonPrimitive // RTTS7a3 (narrowed)

    class BinaryInstance extends Instance: // RTTS10c
      value() -> Binary
      compactJson() -> JsonPrimitive // RTTS7a3 (narrowed)

    class JsonObjectInstance extends Instance: // RTTS10c
      value() -> JsonObject
      compactJson() -> JsonObject // RTTS7a1 (narrowed)

    class JsonArrayInstance extends Instance: // RTTS10c
      value() -> JsonArray
      compactJson() -> JsonArray // RTTS7a2 (narrowed)
