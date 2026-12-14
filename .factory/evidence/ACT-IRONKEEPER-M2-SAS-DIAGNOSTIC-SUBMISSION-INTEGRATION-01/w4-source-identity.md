# W4 — Executable source identity

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, work item W4. Correction and verification performed on the
isolated Linux amd64 host `192.168.50.201`, `/root/irk-c1/work`, with the
repository-pinned Nim 2.4.2. No production service was restarted and no device
was opened.

## 1. The incumbent mechanism, reconciled

`src/ironkeeper/service/state.nim`:

```nim
when defined(ironkeeperSourceCommit):
  const CompiledSourceCommit {.strdefine: "ironkeeperSourceCommit".} = ""
else:
  const CompiledSourceCommit = "unknown"

proc sourceCommitIdentity*(): string =
  ## The value is a **build input**, not a runtime observation.
```

`sourceCommitIdentity()` feeds `initState().sourceCommit`, which is published by
`statusDocument` (`source.commit`), carried into `baseRecord`, the frozen plan
(`source_commit`), the submission record (`source.commit`), the job record and
the worker's document (`worker.nim: source_commit`).

**The mechanism was intact; its use was missing.** `tools/build.sh` — the
authoritative build that `gate_build_test.sh` and CI drive — never supplied the
definition, so every artefact of this tree reported `unknown`, and the version
document did not carry the value at all. An operator had to trust an external
manifest instead of the executable.

No second version authority was introduced: `Version`/`BuildVariant`
(`core/version.nim`) remain the version authority, and the subject comes from
the incumbent `CompiledSourceCommit` only.

## 2. Bounded correction

### `tools/build.sh`

* The subject is taken from `IRK_SOURCE_COMMIT` when the caller states it (the
  only deliberate way to label an uncommitted tree) and otherwise from
  `git -C "$ROOT" rev-parse HEAD`.
* It is injected as `--define:ironkeeperSourceCommit:<commit>` into the **two
  application artefacts only** (`build/ironkeeper`,
  `build/ironkeeper-testing`). The test binaries do not ship an identity and are
  unchanged.
* The build **refuses** to produce the application artefacts when no identity
  can be established: an executable that cannot state its subject is not
  qualified.
* A dirty worktree is reported explicitly — such an artefact is *not* the
  subject the commit implements and must not be accepted as qualified. The
  qualified artefact is built from a clean tree at the recorded commit.

### `src/ironkeeper/cli/app.nim`

`cmdVersion --json` publishes the incumbent value:

```json
"source_commit": "e7ccfc70a32e0321bc214f666e3ddd48bd408b20"
```

The field is additive; `name`, `version`, `schema_versions`, `contract` and
`build_variant` are unchanged.

## 3. Witnesses

### 3.1 Red/green through the real executable (`version --json`)

Same tree, same flags, only the incumbent definition differing:

**Red — built without the definition** (what the entry build did):

```json
{
  "name": "ironkeeper",
  "version": "0.1.0-dev",
  "schema_versions": [1],
  "contract": "https://json-schema.org/draft/2020-12/schema",
  "build_variant": "production",
  "source_commit": "unknown"
}
```

**Green — built with `--define:ironkeeperSourceCommit:e7ccfc70…`:**

```json
{
  "name": "ironkeeper",
  "version": "0.1.0-dev",
  "schema_versions": [1],
  "contract": "https://json-schema.org/draft/2020-12/schema",
  "build_variant": "production",
  "source_commit": "e7ccfc70a32e0321bc214f666e3ddd48bd408b20"
}
```

### 3.2 Conservation through the service surfaces

`tests/unit/service_durability_tests.nim:witnessEmbeddedSourceSubject` asserts
that the value the build compiled in is the value the service publishes and
binds a job to: `initState().sourceCommit == sourceCommitIdentity()`,
`statusDocument(state)["source"]["commit"] == sourceCommitIdentity()`, and the
published `JobRecord.sourceCommit` read back from the durable record equals it.

```
ok   service-durability (247 checks, 4358 ms)
```

(The same suite was 241 checks before this witness was registered; the six
additional checks are this witness.)

## 4. Surfaces and how each is closed out

| surface | W4 status |
|---|---|
| executable version output | verified above on the real binary (red → green) |
| service status (`source.commit`) | value conserved from the same build input; witness 3.2 |
| worker source identity (job record, plan, submission, worker document) | value conserved from the same build input; witness 3.2 |
| diagnostic receipt identity | carries the job's source identity through the record; re-observed on the qualified artefact in W6 |

## 5. Honest limits

* The worktree is **uncommitted** at this point, so the artefact built here is
  demonstrably not the qualified one: its bytes are not the subject it names.
  The qualified artefact is produced in W6 from a clean tree at the final
  implementation commit, and the four surfaces above are re-observed on it
  (version output, deployed incumbent status, worker source identity and the
  diagnostic receipt).
* The lab worktree is scp-synced and carries no `.git`, so `git rev-parse HEAD`
  cannot run there; the identity was stated explicitly through
  `IRK_SOURCE_COMMIT`, which is the documented override and is exactly the path
  W6 uses for the sanctioned build. Repository-side derivation is exercised by
  `tools/build.sh` on a real checkout in W5/W6.
* No production service was restarted and no worker was submitted by this work.
