# F04 — qualified executable identity

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, residual finding **F04**. Corrected against the entry worktree
and exercised with the pinned Nim 2.4.2 on the isolated Linux amd64 host
`192.168.50.201`. No production service was restarted, no worker unit was
submitted on the production host, and no physical device was opened.

## 1. The residual defect

`ironkeeperSourceCommit` already embedded a commit and the version document
already published it, so a binary *could state* a subject. What it could not do
was **hold itself to that statement**:

* any string was accepted as a subject: an abbreviation, an upper-case digest,
  `unknown`, or a value with trailing text all compiled in and were published as
  if they named a commit;
* an explicit `IRK_SOURCE_COMMIT` was taken at face value even when the checkout
  it was building was a different commit, so the label and the bytes could
  disagree with nothing objecting;
* an archive tree - which carries no `.git` - had no evidenced identity at all:
  the label was whatever the caller passed, with no provenance behind it;
* nothing distinguished a clean build at the named commit from a development
  build of a modified tree or a mutation-test build, so every artefact looked
  equally "qualified";
* the incumbent witness asserted only that the string was **non-empty**, which
  a wrong commit and a mutation build both satisfy.

## 2. The corrected boundary

* **`service/state.nim`** — the identity is a *shape* and a *pair*:

  ```nim
  const SourceCommitHexLength* = 40
  proc validSourceCommitIdentity*(value: string): bool   # exactly 40 lowercase hex
  when defined(ironkeeperSourceQualified): const CompiledSourceQualified = true
  else:                                    const CompiledSourceQualified = false
  proc sourceQualifiedIdentity*(): bool = CompiledSourceQualified and
                                          validSourceCommitIdentity(sourceCommitIdentity())
  ```

  Qualification is therefore not a claim the executable makes about itself: it
  is the conjunction of the build-time qualification input **and** an identity
  of the required shape. A build that dropped the define, or that was given an
  ill-formed subject, cannot report `true`.

* **`cli/app.nim`** — `version --json` now publishes the pair, so the artefact
  states both what it claims and whether that claim is qualified:

  ```json
  "source_commit": "…40 hex…",
  "source_qualified": true | false
  ```


* **`tools/build.sh`** — the authoritative build enforces the contract:

  1. a stated identity must be exactly 40 lowercase hexadecimal characters;
     anything else refuses the build before a compiler runs;
  2. an explicit override must equal the checkout's `HEAD`, or the build refuses;
  3. an archive tree binds its identity to **verified provenance**: the
     `export-subst` substitution of `$Format:%H$` in `.git-archive-commit`
     (declared in `.gitattributes`). A stated identity that disagrees with the
     provenance is refused, and an *unsubstituted* placeholder or a malformed
     value is not accepted as provenance at all;
  4. `--define:ironkeeperSourceQualified` is emitted **only** when the tree is
     clean at the stated commit, or when an archive's substituted provenance
     equals it;
  5. a dirty tree remains a usable development build, is reported as unqualified,
     and a build that *asks* for qualification (`IRK_QUALIFIED_BUILD=1`) from a
     dirty or unverifiable tree is refused rather than mislabelled.

Incumbent compatibility is preserved: the build still derives `HEAD` when no
override is given, still accepts `IRK_SOURCE_COMMIT`, and the incumbent CI and
archive-based flows keep working because the absence of provenance is a
witnessed *unqualified* outcome, not a build failure. The version document's
existing keys are unchanged, so the incumbent `build_variant` assertions in
`tests/integration/storage_cli_tests.nim` are unaffected by the added field.
### 3.2 The build contract (`tools/build.sh`)

| case | invocation | outcome |
| --- | --- | --- |
| override disagrees with the checkout | `IRK_SOURCE_COMMIT=000…0` in a checkout at `e7ccfc70…` | **refused** (exit 1): "does not agree with the checkout at e7ccfc70…" |
| abbreviated identity | `IRK_SOURCE_COMMIT=e7ccfc7` | **refused** (exit 1): "is not a full commit identity (40 lowercase hexadecimal characters are required)" |
| archive with substituted provenance | `.git-archive-commit` = `e7ccfc70…` | accepted, `qualified=1` |
| archive override disagrees with provenance | `IRK_SOURCE_COMMIT=1111…`, provenance `e7ccfc70…` | **refused** (exit 1): "does not agree with the archive provenance" |
| archive without provenance, qualification requested | `IRK_QUALIFIED_BUILD=1` | **refused** (exit 1): "cannot be verified against this tree (no matching checkout and no agreeing archive provenance)" |
| archive without provenance, ordinary build | `IRK_SOURCE_COMMIT=e7ccfc70…` | accepted, `qualified=0` (**usable, not qualified**) |
| dirty worktree, qualification requested | `IRK_QUALIFIED_BUILD=1` | **refused** (exit 1): "a qualified artefact is built from a clean tree at the recorded commit" |
| unsubstituted provenance placeholder | `.git-archive-commit` = `$Format:%H$` | not treated as provenance; build proceeds unqualified |

The last case is the one that matters in practice: the repository ships the
placeholder, so a tree that merely *contains* the file cannot claim a subject.

### 3.3 The artefact states its own identity

The real binaries built by `tools/build.sh` on the isolated host:

```json
{
  "name": "ironkeeper",
  "version": "0.1.0-dev",
  "schema_versions": [1],
  "contract": "https://json-schema.org/draft/2020-12/schema",
  "build_variant": "production",
  "source_commit": "e7ccfc70a32e0321bc214f666e3ddd48bd408b20",
  "source_qualified": false
}

{
  "build_variant": "testing",
  "source_commit": "e7ccfc70a32e0321bc214f666e3ddd48bd408b20",
  "source_qualified": false
}
```

`source_qualified: false` here is the **truthful** answer and not a defect: the
tree the build ran in carries uncommitted work and no verifiable provenance, so
it is not the subject `source_commit` names. The qualified pair is observed at
the committed subject in the delivery account, where the archive's own
substitution supplies the provenance.

## 4. What this does not claim

* The identity is a **build input**, not a runtime observation: it is not a
  signature, and it does not authenticate the origin of the bytes. It is an
  integrity statement about *which tree* the executable was compiled from, and
  a digest comparison, as the repository rules require, is not provenance.
* Qualification here is about the **source subject** only. The variant, the
  linked library identity and the detector record applicability are established
  separately in the delivery account.

## 3.4 The qualified artefact at the committed subject

The subject committed for this correction is

```
commit eeda6f624337d8785aa30aced188c6cfd2caf096
tree   a950aced42e8c4a160bf148ad1cd2cab87c66cf8
```

and it was exported with `git archive`, which substitutes the placeholder
itself, so the archive's provenance is Git's own statement rather than mine:

```
$ git archive --format=tar --output=… eeda6f62…
$ tar -xOf … .git-archive-commit
eeda6f624337d8785aa30aced188c6cfd2caf096
```

Built from that archive on the isolated host with `IRK_QUALIFIED_BUILD=1`:

```
==> embedded source subject: eeda6f624337d8785aa30aced188c6cfd2caf096 (qualified=1, dirty=0)
==> build complete
```

### Observation 1 — `version --json`

```json
{
  "name": "ironkeeper",
  "version": "0.1.0-dev",
  "schema_versions": [1],
  "contract": "https://json-schema.org/draft/2020-12/schema",
  "build_variant": "production",
  "source_commit": "eeda6f624337d8785aa30aced188c6cfd2caf096",
  "source_qualified": true
}
```

The test-enabled sibling states the same commit, `"build_variant": "testing"`.
The executable's SHA-256 is
`8bbf1aa5d05c2e054b4ad43de2bbc049c4180fd3b2140bd8afbcfb254b6dcc26`.

### Observation 2 — isolated service status

The same executable was started as an isolated service (own state directory,
own control socket, loopback dashboard, port 18099, stopped with `SIGTERM`
after one status read). Nothing production-side was touched:

```json
{
 "status": "running",
 "role": "service",
 "source": {
  "version": "0.1.0-dev",
  "commit": "eeda6f624337d8785aa30aced188c6cfd2caf096",
  "build_variant": "production"
 },
 "paths": {
  "state_directory": "/tmp/irk-f04-status/state",
  "control_socket": "/tmp/irk-f04-status/control.sock",
  "config": "/tmp/irk-f04-status/config.json",
  "dashboard": "127.0.0.1:18099"
 }
}
```

and its own journal line, which also names the digest of the executable it is:

```
ironkeeper: source eeda6f624337d8785aa30aced188c6cfd2caf096 (0.1.0-dev, production), executable 8bbf1aa5d05c2e054b4ad43de2bbc049c4180fd3b2140bd8afbcfb254b6dcc26
ironkeeper: 15 physical device(s) observed; no operation is started by the service
ironkeeper: stopped
```

### Observations 3 and 4 — worker identity, receipt and custody

**Boundary, stated rather than papered over.** A worker is created only by the
service's `systemd-run` submission, and this ACT does not authorise submitting a
worker unit on the host: the same boundary is recorded in F03's account
(`f03-claim-recovery-authority.md` §“what was not performed”). The worker's
identity, the receipt it publishes and the custody records around it were
therefore exercised at this subject through the **production code paths** — the
`service-worker` entry point, `runWorker`, `publishDisposition`, the receipt
writer and the custody boundary — under the authoritative unit suite:

```
ok   service-diagnostic/receipt (18 checks)
ok   service-diagnostic/dispatch (19 checks)
ok   service-diagnostic-submission (27 checks)
ok   service-units (56 checks)
ok   service-durability (288 checks)
```

Those suites bind the job record's `sourceCommit` to the embedded subject, write
the terminal receipt through `diagnosticReceipt`, and hold custody through
`establishCustody` — but the binary those suites run is compiled without the
identity definition, so they witness the **wiring**, not the value. The value is
witnessed by observations 1 and 2 above and by the expected-subject witness of
§3.1. A live isolated worker was **not** run, and this evidence does not claim
that it was; establishing observations 3 and 4 against a live worker requires
an authorised worker submission, which is outside this ACT's authority.

