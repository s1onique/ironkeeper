# W2 — F24/F29: strict inner reversal authority

ACT: ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01
Entry subject: `68219bd54dfa8f8932da7db7ae9242862236e5a7`
Incumbent machinery reused: `witness_runner.py`, `prove_wr_entrypoints.sh`,
`run_reversals.sh`, the four witness entry scripts and their declared rosters.
No second transcript parser was introduced.

## W2.1 — False acceptances reproduced (RED), actual helper, controlled transcripts

Driver: the runner's own command-line contract, with transcripts written by hand
(`m1.manifest` = `B`, `m2.manifest` = `A B`):

```text
R01 crash after an expected failure (manifest A B, "A PASS" "B FAIL", exec 1)
  RUNNER_VERDICT=ADMITTED passed=1 failed=1 manifest=2      rc=0   <-- FALSE ACCEPT
R02 reversal path: failures-only manifest, zero positives
  RUNNER_VERDICT=ADMITTED passed=0 failed=1 manifest=1      rc=0   <-- FALSE ACCEPT
R03 duplicate declared expected failure (--expect-fail B,B)
  RUNNER_VERDICT=ADMITTED passed=0 failed=1 manifest=1      rc=0   <-- FALSE ACCEPT
R04 expected failure with no terminal summary
  RUNNER_VERDICT=REFUSED (WR07 ×2)                          rc=1   <-- already correct
```

Root causes, all in `witness_runner.py`:

1. `WR09` fired only when `exec_status != 0 and failed_count == 0`. A crash after
   the expected failure therefore looked exactly like the expected failure: the
   engine's completion state and the witnesses' verdict were read through one
   channel.
2. `--expect-fail` was reduced to a `set` before any cardinality check, so a
   repeated declaration (`B,B`) collapsed silently.
3. Nothing required a positive observation: a campaign whose manifest was the
   expected-failure list alone (`passed: 0 failed: 1`) was admitted.
4. Nothing required the campaign to end at its summary, so a transcript that kept
   printing results after the footer was indistinguishable from a clean one.
5. `run_reversals.sh` decided discrimination itself by counting `^FAIL` labels
   and comparing label sets, and passed its own failure count as `--exec-status`.
   The inner campaign's completeness was never established.

## W2.2 — Correction at the inner boundary

| Rule | Meaning after the correction |
|---|---|
| `WR09` | a non-zero execution status is a crash, a kill or a truncation, and is refused **whatever** the witnesses reported. A witness failure is a body fact judged by identity (`WR10`), not an exit code |
| `WR13` | the declared expected-failure set is validated for multiplicity **before** it is reduced to a set; `B,B` is refused |
| `WR14` | a result line after the terminal summary is refused: the campaign did not end where it said it ended |
| `WR16` | a declaration covering the whole roster is refused (no positive observation), and any non-declared identity that is not `PASS` is refused as a required positive witness |
| `WR03/WR05/WR06/WR07/WR08/WR10` | unchanged: roster completeness, unexpected identities, contradictory states, single well-formed summary, malformed summary, undeclared failures |

Contract consequence, stated explicitly: `WR12`'s accepted case now carries engine
status `0`. The engine completing and a witness failing are different facts, and
the expected-failure identity check (`WR10`) is what accepts a reversal. The
declaration in `prove_wr_entrypoints.sh` and the self-test case were updated to
match; nothing else about the accepted grammar changed.

The declaration reaches the inner authority through `IRK_EXPECT_FAIL`, threaded
into `run_surface_witness.sh`, `run_diagnostic_witness.sh`,
`run_accessibility_witness.sh` and `run_arithmetic_witness.sh` as
`--expect-fail "${IRK_EXPECT_FAIL:-}"`. `run_reversals.sh` now sets it per
reversal and judges by the **inner verdict** (`rc -ne 0` → NOT-DISCRIMINATED)
instead of counting labels, and its own campaign is judged with
`--exec-status 0` plus the reversal roster.

## W2.3 — The five actual shell entry points qualified

`prove_innermost_entrypoints.sh` drives each of the five entry scripts
themselves. Extraction, asset concatenation, engine invocation and the runner
verdict all execute; only the engine is a controlled transcript producer,
substituted through the `JSC` override the scripts already honour. Declared
verdicts are written in the proof, independently of what the scripts print.

| Case | Entry point | Injected condition | Declared |
|---|---|---|---|
| E01 | `run_surface_witness.sh` | complete roster | ACCEPT |
| E02 | `run_surface_witness.sh` | `RC35` missing | REFUSE |
| E03 | `run_surface_witness.sh` | complete transcript, engine exit 3 | REFUSE |
| E04–E06 | `run_diagnostic_witness.sh` | complete / `D07` missing / engine exit 3 | ACCEPT / REFUSE / REFUSE |
| E07–E09 | `run_accessibility_witness.sh` | complete / `K16` missing / engine exit 3 | ACCEPT / REFUSE / REFUSE |
| E10–E12 | `run_arithmetic_witness.sh` | complete / `N09` missing / engine exit 3 | ACCEPT / REFUSE / REFUSE |
| E13 | `run_reversals.sh` | crashing engine across every declared reversal | REFUSE (no `DISCRIMINATED` line) |

Observed:

```text
PASS E01 … PASS E13
passed: 13  failed: 0
```

E13 is the F24-relevant control at the outer boundary: with a crashing engine the
campaign reports no discriminated reversal and exits non-zero, so a crash cannot
be laundered into "the mutation was discriminated".

## W2.4 — Verification of the reversal campaign

Two reversals had to be re-aimed so the campaign still discriminates the
*current* implementation; both changes are consequences of W1, not relaxations:

- `NV-R04` removed only the bare basis-point ceiling. After W1 the same property
  is enforced at two authorities (the ceiling and the ratio agreement), so the
  single-copy mutation discriminated nothing. It is now a `reverse_regex`
  reversal removing **both** copies with an exact match count of 2, and it
  declares `RC32,RC33,RC34`.
- `NV-N01` and `NV-R02` declare the newly added witnesses that pin the same
  authorities (`RC34`, `RC33`). Additions to the declared failing set are the
  correct response to adding witnesses; the declared set still had to equal the
  observed set exactly.

Observed after the correction:

```text
$ python3 tests/operational/dashboard_witness/witness_runner.py --self-test
passed: 17  failed: 0

$ bash tests/operational/dashboard_witness/prove_wr_entrypoints.sh
passed: 12  failed: 0

$ bash tests/operational/dashboard_witness/prove_innermost_entrypoints.sh
passed: 13  failed: 0

$ bash tests/operational/dashboard_witness/run_reversals.sh
DISCRIMINATED ×23, NOT-DISCRIMINATED ×0
restored_source_digest == accepted_source_digest
reversal_remnants 0
RUNNER_VERDICT=ADMITTED passed=23 failed=0 manifest=23
all reversals discriminated
```

The reversal count is preserved at 23/23; the accepted source digest is
unchanged before and after the campaign; no mutation remnant survives.

## W2 exit gate

- C216 (mandatory causal controls) and C217 (complete unique witness roster
  through real entry points and inner reversals) have their propositions
  established: refusals now rest on the inner campaign's completeness,
  multiplicity, positive observations, terminal summary and engine completion,
  and all five entry points are exercised rather than the Python CLI alone.
- Previously valid reversal evidence is preserved: the 23 declared reversals are
  unchanged in identity and all still discriminate.
- Unrelated witness-runner architecture was not reopened.

Remaining obligation for W2: none. Native compilation and the eight gates belong
to W6 subject freeze.

