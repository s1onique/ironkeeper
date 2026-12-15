# 10 — Bounded retrieval, cache accounting and observation truthfulness (F01–F03)

Continuation subject: implementation commit `bf25ed1`
(`bf25ed1499c3450dbe73d1a290ee4c2e5846fdee`, tree
`14fb1306fe0287e5f8130909595926e75f5d4d9f`), witness commit `a0f5ae5`
(`a0f5ae53ccde5b35eaa67d84761ce0b49f8f2e6a`, tree
`e0ff57e07279a0063c35fe60f03a5becf2622c50`).

## F01 — reproduced, then corrected in one authority

At the entry subject `588e9cc`:

* `atomic.readBounded` did `fileExists` → `getFileSize` → `readFile`: a size
  check followed by an **unbounded** read of the same pathname.
* `atomic.observeFile` did `posix.stat` on the path and then called
  `readBounded`, so the object inspected and the object read were two separate
  opens of a name.
* `evidenceindex.readBoundedReceipt` kept a **second** reader that bounded its
  work in 65 536-byte chunks, so it could consume `limit + 65535` bytes rather
  than `limit + 1`, and it re-opened the pathname after taking the identity
  `stat`.

The review hypothesis is therefore **established, not disproven**.

Correction: the incumbent descriptor reader (`src/ironkeeper/json/boundedread`)
was corrected rather than replaced, and both `observeFile` and `readBounded` were
routed through it.

| Required property | How it now holds |
| --- | --- |
| one opened descriptor for the accepted read | one `open(path, O_RDONLY\|O_NONBLOCK\|O_CLOEXEC)`; `BR12` counts the opens and requires exactly one |
| admissible regular file verified | `fstat` on the **descriptor**; `BR10`, `BR11` |
| existing containment/symlink guarantees | unchanged: a symlink to a regular file is followed, a symlink to anything else is refused on the descriptor; `BR11` |
| limit on bytes actually consumed | a `limit + 1` buffer; `BR04`, `BR05` |
| no unbounded `readFile` fallback | removed from every document path; `BR15` reads a 1 MiB receipt in full through the bound |
| short read / interrupted read / EOF / I/O error | four distinct outcomes; `EINTR` is retried; `BR08`, `BR09` |
| explicit refusal past the bound | `fokTooLarge`; `BR05`, `BR07` |
| no successful truncated prefix | `fokTooLarge` carries `text == ""`; `BR05`, `BR07` |
| digest from the exact accepted bytes | SHA-256 over the accepted string; `BR13` |
| no pathname reopen | the bytes and the digest come from the same descriptor; `BR12` |
| conservative disposition on in-place mutation | bytes-consumed ≠ declared size → `fokUnobservable`; `BR07` (inside-bound case) |

`observeFile` returns `fokAbsent` only when the `open` itself reports `ENOENT`
(the errno is carried on the result), so a permission denial, `ENOTDIR`, `ELOOP`
or an I/O error is `fokUnobservable` and never absence (`BR01`, `BR02`).

## BR07 — the in-flight growth witness

`BR07` is the mandatory witness and it exercises the vulnerable boundary rather
than a convenient approximation. It writes a 64-byte object, observes it, and
grows it **after the descriptor has been inspected and before its first byte has
been consumed**, through a test-build-only pre-read seam
(`setPreReadObserver`, declared inside `when defined(ironkeeperTestSeams)`; the
seam does not exist in a production build).

* grown past the bound → `fokTooLarge`, no document (`BR05`, `BR07` fail without
  the correction);
* grown inside the bound → `fokUnobservable`, because the bytes consumed disagree
  with the size the descriptor declared (`BR07`).

No sleep is used anywhere. "Write a larger file and call `observeFile` twice"
(`BR06`) is kept as a separate check of two consistent observations, and is not
offered as the in-flight witness.

## F02 — reproduced, then one removal authority

At the entry subject the `receiptAbsent` branch of `receiptDocument` did
`index.entries.del(jobId)` and nothing else: the byte count stayed counted and
the last-use stamp stayed behind. The review counterexample
(publish → cache → remove → refresh → republish → refresh, repeated) therefore
drifted the occupancy upwards and orphaned stamps.

Correction:

* `forgetReceipt(index, jobId)` is the **single** removal authority, used by
  absence, metadata unobservability, unreadable bytes, invalid JSON, oversize,
  replacement and eviction;
* `residentBytes` is **derived** by summing the retained entries, so
  `residentBytes == Σ entry.bytes` cannot drift and cannot go negative;
* `indexReport` publishes `tracked_entries` beside `entries`, so
  `keys(touched) == keys(entries)` is observable rather than asserted.

The 64-entry and 64 MiB limits are unchanged, and `BR15`/`CA09` show that a real
receipt history is retained.

CA09 runs **40** complete disappearance/republication cycles and asserts the full
conservation after every single step, not only at the end.

The byte budget is described accurately in the module: it accounts for the
retained **serialized receipt sizes**, not for the parsed JSON heap or the process
RSS. No memory-management subsystem was introduced.

## F03 — reproduced, then typed end to end

At the entry subject `terminalReceipt` inferred `too_large` from a
human-readable string (`observed.reason.contains("exceeds the bound")`) and
reported every unobservable receipt as `no_terminal_receipt`;
`derivedInterpretationDocument` reported an unobservable derived document as
`absent`. Three conflations, in one place.

Correction — the states are now distinct, named and taken from the typed kind:

| Situation | Disposition now | Witness |
| --- | --- | --- |
| `ENOENT` on the receipt | `no_terminal_receipt` | `SB01`, `SB13` |
| zero-byte object at the receipt path | `receipt_empty` | `SB02` |
| directory / I/O failure in its place | `receipt_unobservable` | `SB03`, `SB10` |
| larger than the bound | `receipt_too_large` | `SB04`, `SB05`, `SB11`, `SB12` |
| present | served byte for byte, status 200 | `SB06`, `SB14` |
| interpretation not published | `state: absent` | `SB07` |
| interpretation unobservable | `state: unobservable` | `SB08` |
| interpretation unreadable | `state: malformed` | `SB09` |

`SB11`–`SB14` go through `route`, the function the dashboard listener calls for
every request, so the HTTP message an operator's browser receives carries the
distinction: `404 {"error":"receipt_too_large"…}`,
`404 {"error":"no_terminal_receipt"…}`, and `200` with the preserved bytes.

An unreadable or oversized receipt never establishes a derived binding
(`SB05`, `SB10`): the binding is computed only from bytes that were accepted, so
derived evidence cannot be attached to a receipt whose content was never
established. Evidence failures remain evidence failures — none of them is
rendered as a device-health judgement.

`operations.nim` had three exhaustive `case` statements over the observation
kind. They were extended so that an oversized artefact is treated as
present-but-unread: the lasting artefact survives the reconciliation, and an
unreadable job record or submission intent yields `rcsUnresolved` (fails closed)
rather than "never published".

## Witnesses and results

`tests/unit/service_bounded_evidence_tests.nim`, registered in
`tests/unit/all_unit_tests.nim` and runnable standalone:

```text
BR01-BR15   the bounded observation authority
CA01-CA15   the evidence index accounting
SB01-SB14   the same states at the service and HTTP route boundary
```

Run on the pinned toolchain (`Nim 2.4.2`, `--mm:orc`, `-d:ironkeeperTestSeams`,
linux/amd64) in `/root/irk-c2f-wt`:

```text
ok   service-bounded-evidence (104 checks, 19320 ms)
exit 0
```

The incumbent build/test gate then returned, on the same tree:

```text
gate: ok   test-integration
gate: ok   test-isolation: 4 concurrent runs of unit succeeded
gate: PASS build-test
exit 0
```

## Non-vacuity (reversal)

In a disposable copy (`/root/irk-c2f-rev`, since removed; the qualification tree
was never used for this) the bounded read was reverted to the vulnerable shape —
accept the oversized object whole through an unbounded `readFile` — and
`forgetReceipt` was reverted to leave the last-use stamp behind:

```text
FAIL service-bounded-evidence (12 of 85 checks failed)
  BR05 (two checks), BR07 (two checks), CA05, CA06, CA07, CA08, CA09, CA10,
  CA11, CA15
```

Restoring the correction returns all checks to green. The witnesses therefore
fail without the fix and pass with it, which is the regression witness the ACT
requires, and not a pair of tests that would pass either way.

## Known limits of this item

* The served-socket transport is **not** exercised here. `SB11`–`SB14` drive the
  exact function that renders each response; a real listener answering a real
  client belongs to the served campaign, which this continuation did not reach.
* `state.executableIdentity` still digests the running executable through a size
  check followed by `readFile`. It is not a receipt or derived-document retrieval
  path, and it is recorded here rather than concealed.
* Nothing in this file establishes the histogram oracle, the frontend lifecycle,
  the mutation-isolation gate, the native gate set or any served candidate. Those
  are `W2`–`W5` and are recorded as not executed.

