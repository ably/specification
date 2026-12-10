# Temporal HTTP Integration Tests

Spec points: `TMPA1`, `TMPB1`, `TMPB5`, `TMPI1`, `TMPI2`, `TMPW1c`, `TMPW4b`

## Test Type

Integration test against the Ably sandbox, with a Temporal test environment (`helpers/workflow_harness.md`) whose worker has `AblyHttpPlugin` instead of stub activities. Workflow code calls `TemporalAblyHttpClient`, and the Ably activities make real requests.

## Sandbox Setup

```pseudo
BEFORE ALL TESTS:
  response = POST https://sandbox.realtime.ably-nonprod.net/apps
    WITH body from ably-common/test-resources/test-app-setup.json
  app_config = parse_json(response.body)
  api_key = app_config.keys[0].key_str              # full access
  subscribe_only_key = app_config.keys[3].key_str   # capability { "*": ["subscribe"] }
  app_id = app_config.app_id

AFTER ALL TESTS:
  DELETE https://sandbox.realtime.ably-nonprod.net/apps/{app_id}
    WITH Authorization: Basic {api_key}
```

```pseudo
# A workflow test environment whose worker registers AblyHttpPlugin with `key`.
env_with(key) => WorkflowTestEnv(plugins: [AblyHttpPlugin(clientOptions: { key, endpoint: "nonprod:sandbox" })])
env = env_with(api_key)
rest = Rest(options: ClientOptions(key: api_key, endpoint: "nonprod:sandbox"))   # to check the results
```

---

## TMPI1 - Publish from a workflow with generated IDs

**Test ID**: `temporal/integration/TMPI1/publish-with-ids-0`

| Spec | Requirement |
|------|-------------|
| TMPW1c | The plugin's activities reach Ably |
| TMPI1 | A publish without IDs gets an ID of the form `<base>:<index>` |

### Test Steps
```pseudo
channel_name = "temporal-TMPI1-" + random_id()
run = AWAIT env.run_workflow(body: () => {
  client = TemporalAblyHttpClient()
  AWAIT client.channels.get(channel_name).publish([{ name: "a", data: "one" }, { name: "b", data: { "n": 2 } }])
})
history = poll_until(() => AWAIT rest.channels.get(channel_name).history(direction: "forwards"),
                     page => page.items.length == 2, timeout: 10 seconds)
```

### Assertions
```pseudo
ASSERT run.failure IS null
[base0, index0] = split_id(history.items[0].id)
[base1, index1] = split_id(history.items[1].id)
ASSERT base0 MATCHES UUID_PATTERN
ASSERT base1 == base0
ASSERT [index0, index1] == ["0", "1"]
ASSERT history.items[0].name == "a"
ASSERT history.items[0].data == "one"
ASSERT history.items[1].data == { "n": 2 }
```

---

## TMPI2 - A repeated publish activity is deduplicated

**Test ID**: `temporal/integration/TMPI2/dedup-on-retry-0`

**Spec requirement:** The IDs that the workflow generates are part of the activity's input, so a retry of the activity publishes the same IDs, and Ably publishes the messages once.

### Test Steps
```pseudo
channel_name = "temporal-TMPI2-" + random_id()
run = AWAIT env.run_workflow(body: () => {
  AWAIT TemporalAblyHttpClient().channels.get(channel_name).publish("e", "data")
})
publish_input = run.scheduled.find(a => a.name == "ably.channel.publish").input

# Run the same activity input again, as a retry would.
activities = createActivities(rest)
AWAIT run_activity(activities["ably.channel.publish"], publish_input, ActivityInfo(attempt: 2))
wait(2 seconds)
history = AWAIT rest.channels.get(channel_name).history()
```

### Assertions
```pseudo
ASSERT history.items.length == 1
```

---

## TMPB5 - Binary data round trip

**Test ID**: `temporal/integration/TMPB5/binary-round-trip-0`

| Spec | Requirement |
|------|-------------|
| TMPB1 | Binary data crosses the activity boundary as base64 |
| TMPB5 | The workflow receives binary data back as bytes |

### Test Steps
```pseudo
channel_name = "temporal-TMPB5-" + random_id()
bytes = Bytes([0, 1, 2, 250, 255])
run = AWAIT env.run_workflow(body: () => {
  channel = TemporalAblyHttpClient().channels.get(channel_name)
  AWAIT channel.publish("bin", bytes)
  page = poll_until(() => AWAIT channel.history(), page => page.items.length == 1)   # with workflow sleeps
  RETURN page.items[0].data
})
rest_history = AWAIT rest.channels.get(channel_name).history()
```

### Assertions
```pseudo
ASSERT run.result IS Bytes
ASSERT run.result == bytes
ASSERT rest_history.items[0].data == bytes
```

---

## TMPW4b - A capability error is not retried

**Test ID**: `temporal/integration/TMPW4b/capability-error-0`

**Spec requirement:** An Ably error with status code 401 fails the activity with a non-retryable Ably failure, which the workflow can read with `getAblyErrorDetails`.

### Test Steps
```pseudo
restricted_env = env_with(subscribe_only_key)
run = AWAIT restricted_env.run_workflow(body: () =>
  capture_error(() => TemporalAblyHttpClient().channels.get("temporal-TMPW4b-" + random_id()).publish("e", "x")))
```

### Assertions
```pseudo
ASSERT run.result.is_activity_failure == true
ASSERT run.result.details.code == 40160
ASSERT run.result.details.statusCode == 401
ASSERT run.result.nonRetryable == true
ASSERT run.scheduled.find(a => a.name == "ably.channel.publish").attempts == 1
```
