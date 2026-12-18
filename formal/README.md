# Formal models

These are [TLA+](https://lamport.azurewebsites.net/tla/tla.html) models of parts of the features spec, checked with the TLC model checker.

Each model is the spec as written. A model explores every interleaving of client calls, server messages and faults within its bounds, and checks properties that any SDK following the spec should have. So a property that fails here fails for every SDK that implements the spec faithfully.

| Model | What it covers | Configs |
|---|---|---|
| [`RealtimePublish`](models/RealtimePublish/README.md) | `channel.publish` and `presence.enter`/`update` across every connection state, channel states, NACKs, `queueMessages`, resume, `close()` and a server-initiated DETACHED | 8 |
| [`LiveObjects`](models/LiveObjects/README.md) | the objects sync and apply-on-ACK path for one counter | 5 |
| [`ChannelState`](models/ChannelState/README.md) | the channel state machine: `attach()`, `detach()`, the ATTACH/DETACH exchange, timeouts, server DETACHED, transport loss and connection SUSPENDED | 4 |
| [`PresenceSync`](models/PresenceSync/README.md) | the presence set: live PRESENCE, SYNC sequences, the newness check, residual members and the events subscribers see | 5 |

## Running

You need Java 11 or later and Node.js (the version in `.tool-versions`). From the repository root:

```sh
formal/tools/check.sh                              # every config of every model
formal/tools/check.sh formal/models/ChannelState   # one model
formal/tools/check.sh formal/models/ChannelState/fixed.cfg
node formal/tools/citations.mjs check              # every cited spec point exists
```

`check.sh` downloads the TLA+ tools release pinned in [`tools/tla2tools.version`](tools/tla2tools.version) to `formal/tools/.cache` and verifies its SHA-256 before using it. To use a jar you already have, set `TLA2TOOLS_JAR`. The whole suite takes about a minute on a 12-core laptop.

`check.sh` runs each config and compares the result with the outcome on the config's first line. It prints `ok` or `FAIL` per config and exits non-zero if any outcome differs. A broken liveness property shows as `FAIL liveness`, because TLC doesn't say which one broke. For a failing config, the number of distinct states depends on when a worker reaches the violation, so it varies a little between runs.

To read a counterexample, save TLC's output and print it one step at a time, with only the variables each step changed:

```sh
TLC_OUT=/tmp/tlc formal/tools/check.sh formal/models/ChannelState/detach_offline.cfg
node formal/tools/trace.mjs /tmp/tlc/ChannelState-detach_offline.out
```

## Layout

```text
formal/
  README.md                this file
  tools/
    tla2tools.version      the pinned TLA+ tools release and its SHA-256
    fetch-tla2tools.sh     downloads and verifies that release
    check.sh               runs configs and compares outcomes
    citations.mjs          checks citations, and maps a spec change to models
    trace.mjs              prints a counterexample step by step
  models/
    <Model>/
      <Model>.tla          the model
      README.md            what it covers, server assumptions, properties, results, findings, limits
      <name>.cfg           one TLC config per scenario
```

## Conventions

**The spec as written is the default.** Where the spec leaves a choice open, or can be read more than one way, a constant selects the choice. A proposed spec change is a constant too, with `FALSE` meaning the spec as written. That way one config checks the spec as written and another checks that the proposed change fixes what was found.

**Each action cites the spec points it follows**, by ID in a comment, such as `(RTL3d2)`. CI checks that every cited point exists and is not deleted or replaced, and tells a spec PR which models cite the points it changes.

**Each model states what it assumes about the server.** The server is modelled on the protocol contract Ably's realtime service keeps today, described by its behaviour only.

**Each config documents its expected outcome on its first line**: `Expected: PASS` or `Expected: FAIL <Property>`, where `<Property>` is the invariant that breaks, or `liveness`. The expected outcome is the behaviour the spec should have, never the behaviour it has today. So a config that reproduces a finding expects `PASS`, and fails until the spec is fixed. `Expected: FAIL` is only for a property the spec deliberately gives up, such as no duplicates after a failed resume. A config meant to pass checks every fault and property in its scope, and leaves nothing out because a known finding would break it. A config that reproduces a finding may check only that finding's property, so that its trace shows that finding.

**Bounds stay small.** Two to four operations and one or two faults have found every issue so far. Keep each config fast enough that the whole suite stays quick to run on every change.

## CI

The `Formal models` workflow runs on every pull request and on pushes to main:

- `lint` parses every model, runs `citations.mjs check`, and on a pull request lists the models that cite a spec point the PR changes in the job summary;
- `check` runs every config of each model, one job per model, when anything under `formal/` or the workflow changes, and uploads TLC's output when an outcome differs.

## Contributing

### When a spec change touches a model

If a pull request changes a spec point that a model cites, the `lint` job lists the model in its summary. Decide which applies:

- the change is to wording only, and the model still matches;
- the behaviour changed, so update the model and its configs in the same pull request;
- the model can't be updated now, so open an issue and link it from the pull request.

If a pull request deletes, replaces or renumbers a cited point, `citations.mjs check` fails until the model cites the current point.

### When a model finds a flaw

1. Add a config with `Expected: PASS` that reproduces it. It fails until the flaw is fixed. Open an issue in the repository that owns the fix: this one for a spec flaw, or the SDK's for an SDK bug. Link the issue from the config's first line and from the model's README.
2. Propose the fix as a constant that defaults to `FALSE`, with a config that passes with it set.
3. The spec pull request that adopts the fix also updates the model: the fixed behaviour becomes the spec as written, and the constant goes. The finding's config then passes. Keep it, so CI catches the flaw if it returns.
4. CI fails while any config fails, so a config that reproduces a spec flaw lands on main in the same pull request as the fix.
5. Add a test to `uts/` that drives an SDK through the finding's trace, so each SDK checks the fixed behaviour.

Findings are public from the start. The models cover the protocol contract only. A model of token, capability or other auth checks is the exception: its findings go to security review before they are published.

### Adding a model

A new model is a folder under `models/` named after its module, and joins through an ordinary pull request. It needs:

- a header comment that states what it covers, what it simplifies and what it assumes about the server;
- a spec citation on every action;
- a README with its properties, results, findings and limits;
- one config that turns on every fault the model has, plus one config per finding that reproduces it;
- every config passing `check.sh`;
- a review from someone who knows that area of the spec, and from someone who reads TLA+.

Model only spec text that is on main. A model of a spec change lands in the same pull request as the change, or after it.
