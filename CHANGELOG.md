# Changelog

## Unreleased

- `gate` fails on a result that `validate` reports as invalid, as `pipeline`
  does: rows that are not JSON objects, or a negative duration.
- Gate rules can name a custom aggregate by its label and group:
  `Holdout/P90 of Latency<2`.
- Gate rules no longer treat `V1` and `V1.1` as one repeated metric when the file
  has no operation data, and a delta rule names the baseline when its value is
  not a number.
- A failed `export` no longer leaves its output directory behind, so it can be
  repeated without `--force`. With `--force`, the old output stays until the new
  export has succeeded. A cancelled `export` stops `xcresulttool` and removes
  what it had written.
- `test` no longer leaves its output directory behind when its export fails or is
  cancelled.
- Repeating `run --operation-id` below `/private/tmp` or `/private/var` no longer
  reports a conflict once the first run has created the results directory.
- Repeating `run --operation-id` for a command after `--` from another terminal
  window no longer reports a conflict because of variables that only describe the
  terminal, such as `TERM_SESSION_ID`. Any other changed variable is still a
  conflict, and the message says so.
- Repeating a `run --operation-id` whose results could not be collected exits 2,
  like the first run.
- `pipeline` waits 4 seconds instead of 2 before it kills a cancelled stage. An
  `xceval` command inside another one waits half as long as the outer one, so
  that it can stop its own child first.
- A cancel that arrives while a command starts now stops that command. One that
  arrives after the command ended does not stop its background processes.

## 1.1.0

### Exit codes and gates that now fail

A CI job that was green with 1.0.0 can turn red with this version.

| What | 1.0.0 | 1.1.0 | What to do |
|---|---|---|---|
| Gate on a run where samples or evaluators threw. For `gate`, the baseline counts too | 0 | 1 | Fix the run, or accept it with `--allow-run-errors` (`"allowsRunErrors": true` in a pipeline manifest) |
| Gate on a result with a summary but no sample rows | 0 | 1 | Check why the run saved no samples |
| `validate --strict` on a run where samples or evaluators threw | 0 | 1 | Fix the run, or validate without `--strict` |
| `Mean of Accuracy` when several groups have that value | 0, first group | 2 | Name the group: `Holdout/Mean of Accuracy>=0.9` |
| `export` or `test` finds no evaluations | 0 | 2 | Pass `--allow-empty` if that is expected |
| Missing or unreadable input, unknown metric | 1, or 64 as text | 2 | Update scripts that compare the exit status |
| Invalid rule or option | 1, or 64 as text | 64 | Same |
| Invalid rule in a pipeline manifest | 1 | 2 | Same |
| Input resolves to several artifacts | 1, or 64 as text | 2 | Same |
| Output already exists and `--force` is missing | 1, or 64 as text | 2 | Same |
| Failed pipeline stage | status of the stage | 2 | Read the status in the report |
| Repeated failed `run --operation-id` | 1 | status of the producer, or 2 | Same as the first run |

### Changes

- **`xceval gate` could print PASS when samples had thrown.** The framework
  leaves samples that threw out of its averages. If 9 of 10 samples threw and
  the last one passed, the mean was 1 and the gate passed. This affects anyone
  who used `gate`, or `pipeline` with gates, on a run where the feature or an
  evaluator threw. Such a gate now fails and reports how many threw, even for
  one sample in 200. To check an older result, run `gate` on the saved file
  again.
- `gate` prints how many samples each gated value covers. `gate` and `pipeline`
  warn when that is not all of them, and when the run did not find a metric or
  an earlier result. A pipeline without gates warns about samples that threw,
  and so does a pipeline whose baseline has them.
- Samples that threw now count as failures in `samples`, `select`, `evidence`,
  and `compare`, and `validate` warns about them.
- `export` and `test` fail when the result bundle has no evaluations. With
  `--only-failures` they still exit 0 when nothing was found.
- Cancelling `pipeline` or `test` now stops the processes they started.
  Cancelling `run`, or reaching its timeout, now also stops processes started
  by the producer.
- Gate rules can name a group. A delta rule is an error when its name means
  different groups in the two files.
- Exit status 1 means that a check ran and failed, 2 that the command could not
  run, and 64 that the arguments were wrong. `run` and `test` still return the
  status of the command they wrap.
- CI and releases run the Evaluations lab with Xcode 27.2 and fail if it is
  skipped.

## 1.0.0

- Use the selected Xcode for the Evaluations lab and test persistence with
  the framework's read-only report metadata.
- Find evaluation attachments through the Xcode export manifest when the
  exported files use UUID names without extensions.
- Link generated producers for both Evaluations framework install-name layouts
  used by Xcode 27.
- Enforce numeric Xcode minimum versions on declared Evaluations targets before
  launching the producer, including when the target selects an explicit Xcode.
- Preserve unsigned 64-bit integers in normalized JSON, artifact identities,
  and sample keys. IDs derived from previously rounded values change. Recreate
  affected selections and dataset digests from the original JSON.
- Use the universal binary and checksum on GitHub Releases to install the
  current CLI.

## 0.4.1

- Make `xceval run` exit with a failure after a timeout or cancellation even
  when the producer exits with status zero. Run output and receipts retain
  the producer's exit status and termination reason.

## 0.4.0 — 2026-07-31

This release turns `xceval` into a deterministic control plane for external
coding agents while keeping evaluation meaning in project-owned Swift.

### Agent workflow

- Declare runnable producers in `.xceval/targets.json`, discover them with
  `targets`, inspect one with `target`, and execute one with `run TARGET`.
- Resume or audit idempotent runs through durable operation receipts,
  crash-recoverable execution leases, and bounded stdout/stderr logs.
- Address results by canonical artifact ID while retaining a byte digest for
  exact-source identity.
- Select failures into a stable manifest, pass that manifest back to a
  producer, and compare samples by JSON Pointer or canonical input identity.
- Apply explicit absolute or baseline-delta gates without guessing whether a
  metric should increase or decrease.
- Emit compact deterministic evidence for an external agent; `xceval` does not
  embed an agent or edit application code.

### Evaluation and dataset authoring

- Discover the installed Xcode Evaluations API with source-line evidence.
- Generate and typecheck explicit deterministic, model-judge, tool-call,
  synthetic-data, and session-backed authoring recipes.
- Discover, validate, select, quarantine, draft, and promote evaluation
  datasets without synthesizing expected labels from model responses.
- Expose normalized command contracts through `XCEvalFormat`, including
  structured `xceval.error/v1` failures.

### Reliability and verification

- Add safe process timeouts, cancellation, TERM-to-KILL escalation, and
  crash-durable operation state that recovers abandoned attempts without
  duplicating a live executor or replacing the prior attempt's process logs.
- Preserve one `xceval/v1` response shape for fresh and idempotently replayed
  runs, including live in-progress observations, with receipt-backed artifact
  metadata and an explicit replay marker.
- Distinguish missing, pending, conflicting, invalid, and unavailable operation
  state in structured errors; reject duplicate selected-sample keys before
  writing a manifest.
- Refuse to rerun a producer when execution finished but its terminal receipt
  could not be committed, and reject duplicate keys in legacy dataset
  selections before materializing records.
- Validate canonical identities in hand-edited selection manifests, and scan
  every declared evaluation-result output with its own minimum-count policy.
- Emit the same structured error envelope when JSON is selected implicitly by
  piped output as when `--output json` is explicit.
- Treat run results as a non-destructive scan boundary so the producer working
  directory remains valid, and honor `--allow-empty` for declared zero-artifact
  runs before applying target minimum-count policy.
- Reject broad or protected destructive paths before producer execution.
- Preserve structural sample failures alongside metric failures.
- Add a disposable Tuist project that compiles directly against Xcode 27 Beta
  4 and exercises Evaluations framework persistence, loaders, evaluators,
  metrics, tool trajectories, model-judge construction, synthetic generation,
  Swift Testing attachments, and `xcresulttool` export.
- Add a second black-box integration matrix for the complete agent loop while
  retaining the original CLI compatibility matrix.

### Compatibility

- Existing `xceval/v1` command envelopes remain additive.
- Existing artifact, pipeline, and legacy `run --results-path -- COMMAND`
  workflows remain supported.
- The package remains pre-1.0; `XCEvalCore` is experimental.
