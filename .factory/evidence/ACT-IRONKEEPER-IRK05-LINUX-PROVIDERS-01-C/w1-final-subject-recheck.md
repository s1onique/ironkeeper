# W1 — the authority boundary re-established at the final tested subject

The W1A–W1D records in `../irk05-c/` describe the corrections and their witnesses at
the subjects where each was made. This file records the **re-run at the final tested
subject**, because the exit receipt may only claim a boundary that holds at the subject
it names.

**Subject:** `5c5ece1f947d81b161a7bc9d9746d2c4288c2ed2` (worktree clean apart from the
W4 evidence file added after the commit; no production file differs from the commit).

## The three gates, re-run at this subject

| Gate | Result | Observed output |
| --- | --- | --- |
| `tools/gate_production_authority.sh` | **PASS** | `gate: PASS production-authority: a production compilation refuses the authority-bearing observation roots`; `gate: PASS production-authority: the test-enabled build still accepts the qualified synthetic environment (positive control)`; `gate: PASS production-authority` |
| Unit suite (`-d:ironkeeperTestSeams`) | **green**, `exit 0` | `ok storage-coverage (39)`, `ok storage-devicehandle (30)`, `ok storage-invariant (53)`, `ok storage-ownership (396)`, `ok unit-suites`; compile emitted **0** `Error:` lines |
| Integration suite | **green**, `exit 0` | `ok integration (102)`, `ok storage-integration (179)`, `ok storage-profiles (101)`, `ok integration-suites` |

Both suites were rebuilt against this subject's tree, not reused from an earlier build.

## W1A — observation environment

The authority gate is the mandatory witness and it holds in both directions:

* a **production** compilation refuses the authority-bearing observation roots — the
  counterexample C1 of the original W0 reconnaissance (an arbitrary `sysfsRoot` /
  `procRoot` / `devRoot` type-checking as a legal production input) no longer compiles;
* the **test-enabled** build still accepts the qualified synthetic environment, which
  is the positive control that proves the gate is refusing authority and not refusing
  the build.

The gate exercises a compilation fact, so it cannot be satisfied by a report field.

## W1B — selection and active-effect authorization

The mandatory counterexample has a live witness in the production-path suite. At
`tests/unit/storage_ownership_tests.nim:1258-1265` the pass whose authorized selection
disappeared before collection entry — with a different, internally consistent device
inheriting the same `major:minor` — is checked twice:

* `no collection pass is minted for the substituted subject`;
* `the metadata backend was never entered for the substituted subject`, read against
  the `probeInvocations` counter that `metadataprobe.nim:237,251,256,286` maintains
  under the test seam.

The counter is the reason this is not a "refusal after a read": the active backend is
never entered at all, so the refusal precedes the first byte. Both checks pass at this
subject as part of `storage-ownership (396 checks)`.

## W1C / W1D — one evaluator, and the collection lifecycle

`storage-ownership` and `storage-coverage` carry the three-boundary evaluator
discriminators and the lifecycle witnesses; both suites are green at this subject. The
provider-merge rows visible in this run also still show the conservative behaviour the
boundary requires — `unavailable@synthetic-probe` and `not_reported@collection` are
preserved alongside `complete@sysfs`, and `the duplicated lvm_residual obligation is
left open` rather than being closed by another provider's silence.

## What this record does not claim

* It does not restate the W1 closure argument; it records only that the witnesses still
  hold at `5c5ece1`.
* It claims nothing native. W1 is a source-and-compilation boundary; the native rows
  are W4's and are reported there as **not passed**.
* `blkid-authority: performed=false ok=false … coverage=covPartial` is visible in this
  run: the descriptor handed to the probe did not name the device the pass resolved, and
  the provider lowered its coverage rather than answering. That is the boundary refusing
  descriptor substitution, and it is the expected conservative outcome on a workstation
  build that links no library.
