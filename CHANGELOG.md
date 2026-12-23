# Changelog

## Unreleased

- **`xceval gate` could print PASS when samples had thrown.** The framework
  leaves samples that threw out of its averages. If 9 of 10 samples threw and
  the last one passed, the mean was 1 and the gate passed. This affects anyone
  who used `gate`, or `pipeline` with gates, on a run where the feature or an
  evaluator threw. Such a gate now fails and reports how many threw, so a gate
  that passed before can fail now, even for one sample in 200. To check an older
  result, run `gate` on the saved file again. To accept these runs, pass
  `--allow-run-errors` or set `"allowsRunErrors": true` in the pipeline manifest.
- A gate on a result without sample rows now fails.
- `gate` prints how many samples each gated value covers. `gate` and `pipeline`
  warn when that is not all of them, and when the run did not find a metric or
  an earlier result. A pipeline without gates warns about samples that threw.
- Samples that threw now count as failures in `samples`, `select`, `evidence`,
  and `compare`, and `validate` warns about them.
- **Behavior change:** exit status 1 now means that a check ran and failed, 2
  that the command could not run, and 64 that the arguments were wrong. JSON
  output used to exit 1 for all three. Text output changes too: a missing file
  goes from 1 to 2, an invalid rule from 1 to 64, and an input that resolves to
  several artifacts from 64 to 2. A failed pipeline stage exits 2; its own
  status stays in the report. Repeating a failed `run --operation-id` returns
  the status of the producer instead of 1.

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
