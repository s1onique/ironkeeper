# W7 stack-completeness fix — attempted, measured, reverted

The proxy-completeness finding at `src/ironkeeper/storage/ownership/reconcile.nim:416-432`
was previously a **source** finding. This segment implemented the fix, ran it against the
real unit gate, and reverted it. Every number below comes from an executed run.

## The candidate (preserved as `w7-stack-completeness-candidate.patch`)

* **production** — the three rows stop inheriting `poComplete` from `graph.complete`. They
  report `poPartial` with a reason naming the observation that is missing (the relationship
  *kind*: LVM logical volume, MD array membership, multipath world-wide-id to path), for
  graph-complete and graph-incomplete passes alike, and the graph-incomplete case keeps its
  distinct reason.
* **witness** — seven new checks in `tests/unit/storage_ownership_tests.nim` driving the
  real `collectOwnership` and the real `evaluateCompleteness`: the three rows exist, none is
  credited, each names what it lacks, the pass is not a complete active-holder assessment,
  and the production evaluator faults exactly those three as `unresolved`. A discriminator
  then re-credits them in the same evidence set and shows the evaluator stops faulting them,
  so the witness fails if the permissive derivation returns.
* **gate** — a new mutation phase `stack-proxy-completeness` that restores `poComplete` at
  the production site and expects the new witness to fail.

## Environment facts established while running the local gate

* jschema was **absent** on this machine (`~/.nimble` does not exist). CI's pin was
  reproduced rather than taken on trust: commit `a936862556f24fde475059c560c1a13f00291457`,
  `git archive HEAD | shasum -a 256` =
  `323f47f85dba93a0f96bd3ffd6ec964abe2663e260c988596d7a49a0d68573a8`, which matches the
  digest in `.github/workflows/ci.yml:42-44`. It was reached through `IRK_DEPS_PATH`.
* `$HOME` is **not writable** in this session: `mkdir ~/.nimble/...` returned
  `Operation not permitted`, and Nim failed with
  `cannot create directory: ~/.cache/nim/all_unit_tests_d`. The build needed
  `IRK_DEPS_PATH=/tmp/irk05c-jschema/src` and `--nimcache:` under `/tmp`.
* The suite was compiled exactly as `tools/gate_build_test.sh:56` does, with
  `-d:ironkeeperTestSeams`.
* Negative evidence worth recording: the first apparent pass (`storage-ownership 382 checks`,
  exit 0) came from a **stale binary** — that build had actually failed with
  `cannot open file: jschema`. It was discarded rather than reported as a pass.

## The A/B

| state | observed result |
|---|---|
| before the change (binary built from the pre-change source) | `ok storage-ownership (382 checks)`, unit suites exit 0 |
| with the change | build `SuccessX`; **`FAIL storage-ownership (19 of 389 checks failed)`**; **`FAIL storage-provider-merge (1 of 17)`**; `FAIL unit-suites (2 suite(s) failed)` |

`389 = 382 + 7`, and none of the 19 failures is one of the new checks: the fix's own witness
passes. The failures are in witnesses whose subject is elsewhere. Full log:
`w7-stack-fix-unit-run.log`.

## What the failures establish

Five failures are the **intended semantic consequence**. The guard and preflight messages now
read, verbatim:

> `0 missing provider(s), 3 unresolved provider(s) and 0 contradictory provider(s) the
> collection leaves the ownership assessment incomplete, so no current owner of the device
> has been established or excluded`

That is the honest verdict for a pass that observed no relationship kind.

The other fourteen are witnesses about **descriptor lifecycle and consumer entry** — "the
guard grants a capability over a verified descriptor", "the granted guard opened exactly one
more descriptor", "the consumer ran exactly once", "the exception of the consumer reaches its
caller", "the refusal names the ownership that appeared at the consumer boundary". Each of
them first has to reach an **eligible** path, and part of that eligibility was minted by the
three borrowed rows. Take the rows away and their precondition disappears.

So the defect is not merely untidy: the borrowed completeness is **load-bearing**. It is what
currently lets a fixture collection be an eligible assessment, and it is being consumed by
witnesses that are really about handle custody and consumer entry. It also means the fix
cannot land on its own — whatever replaces the borrowed authority has to supply a *kind*
observation, and no production provider does that today.

## A correction to this session's own earlier framing

`dm_uuid` is already read by the collector: the very fixture pass emits `ecLvmLv` evidence
for `dm-0`, and `reconcile.nim` tests `dm_uuid.startswith("mpath-")`. The sysfs pass therefore
does observe *some* relationship kind. The precise defect is narrower than "three rows
credited to nothing": the rows carry whatever kind authority the graph's own classification
has, and what is **unqualified** is (a) the scope of that authority and (b) the
persistent-identity part — MD level and member set, and the multipath world-wide-id to path
binding.

That is why the blunt variant above was wrong as well as right: it removed authority in places
where an observation does exist, and it is that removal — not the honesty of the rows — that
broke the fourteen lifecycle witnesses. The next ACT must **audit what kind evidence the
graph classifies** before narrowing the rows, then narrow to the unqualified part only, and
carry a real kind observation into the fixture paths that need eligibility.

## Branch state

`src/` and `tests/` and `tools/` are reverted to the committed state; the candidate patch and
the failing run log are preserved in this directory as the input to that next change. The
unit suite was rebuilt and re-run after the revert; the observed result is recorded in the
ledger checkpoint and in `exit-receipt-C.md`.
