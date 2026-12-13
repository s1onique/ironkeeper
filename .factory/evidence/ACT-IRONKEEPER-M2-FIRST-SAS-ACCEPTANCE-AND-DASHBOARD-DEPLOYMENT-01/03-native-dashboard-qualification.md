# 03 — native dashboard qualification (W2)

Subject: the accepted dashboard implementation at
`8a20f589a258a9e95d7dd3081190291d8f318def` (the ACT's entry HEAD, which
contains `05bac035` and `805e8fca`). Qualified on the laboratory host
itself, native Linux amd64, while the physical campaign's worker ran.

## Why a side directory, and what it did not touch

The laboratory host has no `git`, so the exact subject was transferred as
a working tree with `rsync -a` into `/root/irk-m2-fsa01`. Identity was
established by content, not by a transfer claim:

| File | SHA-256 on the host | SHA-256 in the repository at `8a20f58` | Equal |
|---|---|---|---|
| `src/ironkeeper/service/state.nim` | `9918a939a48475127782531713a4c0f99d1d6a83ba24aded16f3207eff9548ec` | same | yes |
| `src/ironkeeper/service/dashboard.nim` | `a8de2a54471ff8a9cef4fc04c8a69ce8185d2a656ca775c1c6624f58d172c224` | same | yes |

The build and every exercise below used `/root/irk-m2-fsa01` only. The
incumbent `/usr/local/bin/ironkeeper`, the pinned executable under
`/var/lib/ironkeeper/executables/`, the live state directory, the live
control socket, `ironkeeper.service` and the worker unit were not
modified, restarted or signalled, and no device was opened.

## Build recipe and artefact identity

The incumbent native Linux amd64 production recipe
(`tools/build.sh` / `ironkeeper.nimble` semantics) was reproduced with
the host toolchain (Nim 2.2.4, Linux amd64):

```
nim c --mm:orc --hints:off --path:src --path:tests/unit \
      --path:tests/contract --path:tests/integration --path:.deps/jschema \
      --passC:-I$PWD/src -d:release --opt:speed \
      -d:ironkeeperSourceCommit:"8a20f589a258a9e95d7dd3081190291d8f318def" \
      --define:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread \
      --passL:-pthread --passL:-lblkid \
      -o:build/ironkeeper src/ironkeeper.nim
```

(`IRK_BLKID=1`; the host has `<blkid/blkid.h>` and no `pkg-config`, which
is the configuration `tools/build.sh` documents.)

| Requirement | Observed |
|---|---|
| Build exit status | `0` |
| Production artefact digest | `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8` |
| Source commit embedded | `8a20f589a258a9e95d7dd3081190291d8f318def` — reported by the served instance: `source 8a20f589…8def (0.1.0-dev, production), executable aca024b4…0b8` |
| Build variant | `production` |
| Native libblkid backend linked | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| No libblkid metadata-writing interface | `nm -D --undefined-only` reports no `blkid_do_wipe` / `blkid_wipe_all` |
| No test seams | the production artefact is built without `-d:ironkeeperTesting` and without `-d:ironkeeperTestSeams` |
| New dependencies | none (the dependency set is unchanged: `jschema` only) |
| Scanner / ownership policy changes | none (`git status` clean at the subject; no source file was edited) |

## Native unit suites

The project's own aggregator, compiled the way `tools/build.sh` compiles
it, with `-d:ironkeeperTestSeams` and `IRK_BLKID=1`:

```
/root/irk-m2-fsa01/build/unit_tests   ->  30 suites, 0 failing, exit 0, 21.9 s
```

Focused results:

| Suite | Native Linux | Predecessor (macOS) | Reconciliation |
|---|---|---|---|
| `dashboard-operation-presentation` | **ok, 194 checks** | 194 checks | identical |
| `dashboard-transport-badge` | **ok, 36 checks** | 44 checks | the suite prints `inconclusive dashboard-transport-badge: no JavaScript host on this workstation; the served transportBadge() was not executed`; the 8 missing checks are the ones that execute the served `transportBadge()` in a JavaScript host (`node` / `osascript -l JavaScript`), and neither exists on this host. Declared inconclusive, not suppressed: the two static checks and the 34 token/contrast/geometry checks ran. |
| `service-durability` | **ok, 193 checks** | 6 of 177 failed | the Darwin failures are **not reproduced** on Linux. They were the systemd-unit observation on a workstation without systemd or Linux boot identity, i.e. environment failures, and they are reconciled as such. No check was weakened. |

Other suites of note in the same run: `service-disposition/terminal-classification`
83, `service-jobs/custody` 17, `service-jobs/terminal-publication` 12,
`storage-blkid-native` 35, `storage-ownership` 504, `validator-adapter` 51.
The complete 30-suite log is `unit-run.log` on the host
(`sha256 2746388d53e739ed6be55caa2c3b50e10a0469ed9eb3ee5bd65e8f79c40aacf1`).

The complete mutation campaign and arm64 qualification were **not** run,
as the ACT requires.

## The served surface

The qualified artefact was served on a **copied** state root holding only
the two historical jobs (`job-20260101T000000Z-9001`,
`job-20260101T000000Z-9002`), with its own control socket
(`/root/irk-m2-fsa01/run/control-copy.sock`) and its own loopback port
(`127.0.0.1:19187`). The live job directory was deliberately **excluded**
from the copy so that no service instance could adopt, recover or
reconcile the running campaign, and the side instance was stopped with
`SIGTERM` afterwards (pid 97362).

Served artefacts:

| Route | Result | SHA-256 |
|---|---|---|
| `/` | HTTP 200, 28 631 bytes | `b71e8bc7e6d69666cc5bc8889ab54577baf271fc114425e6f79900561ae39156` |
| `/api/v1/jobs` | HTTP 200 | `ada046bb36b55f85fbe087ee697a459b438b66921391761690423227b17d1a76` |
| `/api/v1/devices` | HTTP 200 | `6cc09315dae87f3820ab39f42166412a7261c2fd45aeb5f171ffe2f1c65cfb25` |
| `/api/v1/status` | HTTP 200 | not retained |

The served instance reported `15 physical device(s) observed; no operation
is started by the service`, `source 8a20f589… (production)`, `executable
aca024b4…`.

### Invariant-by-invariant result

| Contract element | Observation from the served document and API | Result |
|---|---|---|
| Human-readable device identity | `device.heading` = `sdj · IBM-ESXS · ST9900805SS`; the operation card carries the whole identity block (wwn, serial, protocol, capacity, device number, registration) | observed |
| Stable, unique job-to-device association | `device.observed.association = identity_confirmed`, `basis = wwn`, `reason = the world-wide name of the operation and of the device are the same` | observed |
| Active operations above inventory | the document carries exactly one `Active operations` section, rendered before the inventory | observed |
| Historical operations collapsed by default | the history is a `details` element without `open`; `collaps` markers present | observed |
| Terminal coverage from validated receipts | `terminal.published = false` with `reason = the file …/terminal.json does not exist`; no coverage is invented | observed (absent-by-reason) |
| Consistent progress and execution state | both historical jobs publish the same state (`abandoned`) in the card and the operation record | observed |
| Separate media verdict | the document carries `media verdict` as its own labelled field, distinct from execution state | observed |
| Human-readable duration and ETA | the service publishes `elapsed_human` / `remaining_human`; the historical jobs have neither and the fields are absent rather than `0s` | observed (absent-by-reason) |
| Explicit missing-telemetry reasons | `telemetry.admission.reason = no admission decision has been published for this operation; the worker publishes the decision in its terminal receipt`; `telemetry.thermal.reason = the worker has published no live temperature for this operation`; `telemetry.read_errors.reason` likewise | observed |
| Checkpoint identity conservation | `checkpoint.available = false`, `durability.status = unavailable`, `reason = the job has no durable checkpoint` | observed |
| Exact publication-digest acknowledgement | no receipt exists for these jobs, so no acknowledgement is claimed | observed (absent-by-reason) |
| Conservative presentation of historical receipts | an operation with no receipt is `abandoned` with an explicit reason, never `completed` | observed |

The specific witness the ACT asks for — *an earlier receipt without
`publication_digest` is not falsely marked acknowledged* — cannot be
exercised on this host today: the only service-owned jobs available carry
**no** terminal receipt at all (the two historical fixtures) or a receipt
that does not exist yet (the running campaign). The invariant itself is
pinned by `dashboard-operation-presentation`'s `witnessDurableCoverage`,
whose reversal "report an existing checkpoint file as acknowledged
durable" fails one check and was demonstrated by the predecessor; the
served document here confirms the same production path reports
`durability.status = unavailable` rather than an acknowledgement. This is
recorded as a **coverage limitation of the live exercise**, not as a
passing live witness.

### What was not done, and why

* No block-device fixture scan was started to qualify rendering.
* No browser automation framework was installed and no browser was
  available on the host: **actual browser acceptance remains
  operator-owned**, as the ACT states. `curl` establishes that the
  document and the API are served and that their content matches the
  accepted implementation; it does not establish what a browser paints.
* The side instance's own socket was exercised only for the read-only
  routes listed above; no submission of any kind was attempted.

