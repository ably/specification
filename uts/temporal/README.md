# Temporal Integration Test Specs

Test specs for the Temporal integration, specified in [`specifications/temporal-features.md`](../../specifications/temporal-features.md) (spec points `TMP*`). They follow the conventions in [`uts/docs/writing-test-specs.md`](../docs/writing-test-specs.md), with test IDs `temporal/<unit|integration>/<spec-point>/<name>-<n>`.

## Where the tests mock

The UTS elsewhere mocks the HTTP client or the WebSocket. The Temporal integration has two sides, and each is tested at its own boundary:

| Side | Harness | What is real | What is mocked |
|------|---------|--------------|----------------|
| Workflow side (`TemporalAblyHttpClient`) | [`helpers/workflow_harness.md`](helpers/workflow_harness.md) | A Temporal test environment and worker | The Ably activities, by stubs registered under their names (TMPA2) |
| Worker side (`createActivities`, `AblyHttpPlugin`) | [`helpers/activity_harness.md`](helpers/activity_harness.md) | The activities and the Ably REST client | HTTP, as in the REST UTS; the activity context |

So the workflow-side tests check what the workflow sends across the activity contract (TMPA), and the worker-side tests check what the worker does with it. The integration tests check the two together against the Ably sandbox.

## Files

| File | Covers |
|------|--------|
| `unit/failures.md` | Ably failures and `getAblyErrorDetails` (TMPF) |
| `unit/workflow_client.md` | `TemporalAblyHttpClient` options, activity options, summaries, `time`, `request`, batch calls (TMPC) |
| `unit/workflow_channel.md` | Channels, publish overloads, message operations, presence, annotations (TMPN) |
| `unit/workflow_idempotency.md` | Message IDs and idempotency keys (TMPI) |
| `unit/workflow_binary.md` | Binary data across the activity boundary (TMPB) |
| `unit/workflow_pagination.md` | Paginated results in the workflow (TMPG) |
| `unit/workflow_object_push.md` | LiveObjects and push admin (TMPO, TMPH) |
| `unit/worker_activities.md` | The activities' REST calls and results (TMPW2, TMPW3, TMPG, TMPB4) |
| `unit/worker_failures.md` | Error conversion, heartbeats, cancellation (TMPW4–TMPW6) |
| `unit/worker_retry_logging.md` | Retry warnings and log content (TMPW7, TMPW8) |
| `unit/worker_plugin.md` | Activity names, `AblyHttpPlugin` options (TMPA2, TMPW1) |
| `integration/temporal_http_test.md` | Publish, deduplication, binary data and errors against the sandbox |

## Points without a test of their own

- Non-normative clauses and headings: `TMP1`–`TMP3`, `TMPA7`, `TMPF3d`, `TMPI7d`, `TMPI8`.
- Points that every test of a family exercises: `TMPF3` (each invalid-argument test checks code 40003, status 400 and non-retryable, raised before any activity), `TMPA3`/`TMPA4` (each workflow-side test asserts the activity input), `TMPW4c`.
- `[JS]` points that are properties of the code rather than behaviour: `TMPB9`, `TMPI1d`, `TMPW4e`.
