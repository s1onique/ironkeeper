# F3 — Commit and deploy

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — FINALIZATION
Observed 2026-12-13.

## Suites

| suite | environment | result |
| --- | --- | --- |
| focused classification (`service-disposition/terminal-classification`) | Linux host | `83 checks` ok |
| durability (`service-durability`) | Linux host | `193 checks` ok |
| aggregate unit suite (`tests/unit/all_unit_tests.nim`) | Linux host | every suite `ok`, `unit-suites`, exit 0 |

The suites were run on the Linux host (Nim 2.2.4, pinned jschema commit
`a936862556f24fde475059c560c1a13f00291457`). A macOS run of the durability
suite reported six failures, all of the same shape — "the state of the unit
… could not be observed" — because macOS has no `systemctl`, so the reconciler
never reaches the checkpoint branch. That is an **environment failure**, not a
product failure; on the Linux host where systemd is observable the same suite
passes 193/193. The aggregate run is green once `tests/fixtures`, `schemas` and
`tools` are present.

## Trailing-blank-line diff-check

The single failure was `f2-recovery-qualification.md:118: new blank line at
EOF`. It was corrected (the file now ends with one newline); the staged
`git diff --cached --check` is clean.

## Commit

| fact | value |
| --- | --- |
| commit | `d516ba29cc6fb11148dfc99a146363e157277fd1` |
| branch | `act/ironkeeper-device-ownership-safety-01` |
| subject | disposition classifier, its witnesses, the F2 qualification harness and its evidence |
| staged diff-check | clean (exit 0) |

## Build from the exact committed subject

The subject was materialised with `git archive` of the commit (no working-tree
files), so the host tree is the committed tree by construction:
`src/ironkeeper/service/disposition.nim` sha256 `d56bc7384a8f98d736732b8a1a697c693107dfb049e3782fea7d45e2cb39bc09`
matches the committed blob.

Production build (no test definitions), native libblkid, source-commit stamp:

```text
nim c --mm:orc --hints:off --path:src --path:<jschema/src> \
  --passC:-I<subject>/src -d:release --opt:speed \
  -d:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread --passL:-pthread --passL:-lblkid \
  -d:ironkeeperSourceCommit:d516ba29cc6fb11148dfc99a146363e157277fd1 \
  -o:build/ironkeeper src/ironkeeper.nim
```

| check | observation |
| --- | --- |
| linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| writing interfaces | `nm -D --undefined-only` references no `blkid_(do_wipe|wipe_all)` |
| seams | `ironkeeperTestSeams`, `IRONKEEPER_TEST_TOOL_DIR`, `IRONKEEPER_FIXTURE`, `syncFailureInjected`, `directorySyncFailureInjected` all absent |
| variant | `build_variant: production` |
| built digest | `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948` |

## Deploy and verification

The built artefact was installed atomically over `/usr/local/bin/ironkeeper`
(previous binary retained as `ironkeeper.prev-d516ba2`) and
`ironkeeper.service` was restarted.

| verification | observation |
| --- | --- |
| live executable identity | `/usr/local/bin/ironkeeper` sha256 `d9a5fd83…ee948`, identical to the built artefact |
| source identity | journal and `system.status`: `source d516ba29cc6fb11148dfc99a146363e157277fd1 (0.1.0-dev, production)` |
| service | `active`, pid 56454 |
| RPC responsiveness | `system.status`, `inventory.list`, `job.list` answered over `/run/ironkeeper/control.sock` |
| HTTP responsiveness | `GET http://127.0.0.1:9187/` → `200` (dashboard HTML) |
| inventory | `inventory_complete: true`, `device_count: 15`, `inventory_failure: ""` |
| registry | `job_count: 2`, `active_job_count: 0`, both jobs `abandoned` |
| historical registry conservation | `job-…-9001` job.json sha256 `0f8726f9…bdf9`, `job-…-9002` job.json sha256 `79a227cb…dbf5` — both unchanged; no terminal receipt created |
| no automatic replay | `systemctl list-units --state=running,activating 'ironkeeper-job-*'` empty; `active_job_count: 0` |
| operator authority digest | `/etc/ironkeeper/maintenance-scope.json` sha256 `c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16` — unchanged |
| test seams in production | none (see build scan) |

The deployed verdict belongs to commit `d516ba29cc6fb11148dfc99a146363e157277fd1`.
This evidence commit changes no source; the deployed binary is the artefact of
that commit.
