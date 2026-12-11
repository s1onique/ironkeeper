# W3 — Native qualification matrix

**Subject of the qualification attempt:** `8582223` (local corrected subject; the
`blkidapi.nim` declaration-order repair and the native-step reporting path).
`8582223` is **local only**: publishing it was refused by the environment, see
`w3-publish-attempt.log`.

## Why no native row can be reported

Native Linux execution requires one of two authorities, and this session has
neither:

1. **GitHub Actions native runners** — reachable only through a push, and the
   push is refused:

   ```text
   Load key ".../.ssh/id_rsa": Operation not permitted
   Load key ".../.ssh/id_ed25519": Operation not permitted
   git@github.com: Permission denied (publickey).
   fatal: Could not read remote repository.
   ```

   The API token is invalid (`gh auth status`: *The token in default is
   invalid.*), so no `workflow_dispatch`, no re-run and no artifact download is
   available either. The sandbox restriction on the key material was **not**
   bypassed and no credential was created or modified.
2. **An isolated local Linux environment** — absent. `docker`, `podman`,
   `colima` and `limactl` are all unavailable on this workstation, and the host
   is `Darwin 23.6.0 arm64`. A local VM built for the occasion is explicitly
   not authorised by the ACT's execution-environment rules.

An unavailable receipt is therefore recorded as **UNAVAILABLE**, never as a
skipped row counted as PASS.

## The matrix

Verdict vocabulary: `UNAVAILABLE` = no native execution authority exists in this
session; `NONTERMINAL` = submitted, no terminal conclusion observed.

| Qualification | amd64 | arm64 | Basis |
|---|---|---|---|
| Native compilation (`-d:ironkeeperBlkid`, target header) | **UNAVAILABLE** | **UNAVAILABLE** | push refused |
| Kernel device-handle witnesses | **UNAVAILABLE** | **UNAVAILABLE** | push refused |
| libblkid linkage verification (`ldd`, `nm`) | **UNAVAILABLE** | **UNAVAILABLE** | needs a Linux artefact |
| Native libblkid witnesses (ext4/swap/partition/lvm-pv/md-member) | **UNAVAILABLE** | **UNAVAILABLE** | needs a Linux runner, root, loop devices |
| Mandatory absent-fixture refusal | **UNAVAILABLE** | **UNAVAILABLE** | needs the Linux witness binary |
| Mandatory absent-library refusal | **UNAVAILABLE** | **UNAVAILABLE** | needs a Linux build without libblkid |
| Complete storage non-vacuity inventory | **UNAVAILABLE** | **UNAVAILABLE** | native CI only; see `w3-mutation-inventory.md` |
| Ordinary build and test | **UNAVAILABLE** | **UNAVAILABLE** | native CI only |
| Secret scan | **UNAVAILABLE** | n/a | CI job only |
| Validator qualification | **UNAVAILABLE** | n/a | CI job only |

No mandatory witness is represented as PASS anywhere in this table.

## What the workstation *could* establish, and its classification

These are recorded as supporting local observations. **None of them is a native
qualification, and none of them is reported as one.**

| Observation | Result | Classification |
|---|---|---|
| Entry tree fails the native configuration | `(775, 5) Error: undeclared identifier: 'c_known_format'`, exit 1 | reproduced defect (`w1-native-compile-red.log`) |
| Corrected tree compiles the native configuration | exit 0, Linux target, semantic + codegen | repaired (`w1-native-compile-green.log`) |
| Ordinary no-libblkid configuration | `nim check --os:linux` exit 0 | valid |
| Absent backend refuses rather than observing | `bkUnavailable`, `performed=false`, `configuration_available=false` | fail-closed preserved (`w1-absent-backend.log`) |
| Reporting path on a failing compilation | step fails, diagnostic preserved, no success claimed | `w2-diagnostics-negative-control.md` |

The Linux **C** compilation against `<blkid/blkid.h>`, the linkage verification,
the native witnesses and every mandatory refusal row remain unexecuted at
`8582223`. The first decisive failure in each affected class at the entry
subject — `c_known_format` at line 775 for both architectures, in both the
kernel jobs and the provider jobs — is recorded in `w0-reconcile.md` §4.

## Consequence

The corrected subject must be pushed to
`act/ironkeeper-device-ownership-safety-01` and its `ci` and
`kernel-qualification` runs observed to terminal conclusions before any native
row above can become PASS. Until then the ACT's native qualification objective
is **pending**, not recovered.
