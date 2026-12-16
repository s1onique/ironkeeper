# C2 — W0 Entry, Reconciliation and Conservation

Observed 2026-12-16T04:37Z–04:40Z (host clock) by direct `git`, `systemctl`,
`sha256sum` and read-only JSON-RPC observation. No physical operation was
performed and no operation-starting RPC was sent.

## 1. Repository entry identity

| Field | Value |
|---|---|
| Repository | `ironkeeper` |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| HEAD | `4935913f2cfea50f8e33bd8d1cd4487e7bf4abc3` |
| HEAD tree | `70c5a3f88c64bc5045d2eb04a084e93ac5c1f97f` |
| Worktree | clean (`git status --porcelain` empty at entry) |
| Predecessor implementation | `9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8` |
| Predecessor tree | `5d0030bf5eddf3bd1d3e46c47d93caf7493ad02d` |

The supplied entry prefix `4935913` and predecessor prefix `9d86f0c` are both
confirmed by direct Git resolution; no suffix was invented.

## 2. Subtree identities

`HEAD` (`4935913`) and predecessor (`9d86f0c`) carry **identical** source,
test, schema and tool subtrees. The C1 successor commit is therefore an
evidence-and-board commit over unchanged implementation bytes:

| Subtree | `4935913` | `9d86f0c` |
|---|---|---|
| `src` | `b96fbdf1c81b62360b42cc7e93bd17c40792101c` | `b96fbdf1c81b62360b42cc7e93bd17c40792101c` |
| `tests` | `682fad17eaea490a0d29718698d37cb3d231858f` | `682fad17eaea490a0d29718698d37cb3d231858f` |
| `schemas` | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` | `05ceda8c2ecc2cee2eba83161fb136f13acef7ca` |
| `tools` | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` | `7a6722738cc6f6718d2a4f7ed5b88a38002c72c5` |

## 3. Production instance (9187) — conserved, not touched

| Field | Observed |
|---|---|
| Executable | `/usr/local/bin/ironkeeper` |
| Executable SHA-256 | `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` (matches ACT) |
| Size / mtime | `3729192` bytes / `2026-12-14 15:26:03 +0300` |
| Unit | `ironkeeper.service` (`/etc/systemd/system/ironkeeper.service`) |
| ActiveState / SubState | `active` / `running` |
| MainPID | `1012017` |
| ExecStart | `/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json` |
| Start identity | `Mon 2026-12-14 15:26:03 MSK` |
| Listener | `0.0.0.0:9187`, pid 1012017, fd 4 |
| Control socket | `/run/ironkeeper/control.sock`, `srw------- root:root` |

Read-only `system.status` (peer root, read-only method):

| Field | Value |
|---|---|
| `status` / `role` | `running` / `service` |
| `source.commit` | `146f3498ca062f79c390e47d7fee819ea19a92cc` (matches ACT) |
| `source.build_variant` | `production` |
| `executable.digest` | `750e2255…` (matches the executable on disk) |
| `device_count` | `15` |
| `job_count` | `4` |
| `active_job_count` | `0` |
| `inventory_complete` | `true` |
| `findings` | `[]` |
| `started_at` | `2026-12-14T12:26:03Z` |

Production registry roster (`job.list`, read-only) holds exactly four
registered jobs, all against registration `8:144`:

```text
job-20261214T122710Z-0001  completed  sas_diagnostics
job-20261213T153619Z-0001  completed  media_qualification
job-20260101T000000Z-9002  abandoned  media_qualification
job-20260101T000000Z-9001  abandoned  media_qualification
```

Worker population at entry: no active job (`active_job_count = 0`); the
registry therefore holds no running physical worker.

The protected physical subject is the ACT-declared WWN
`naa.5000c50059ad07db` at registration `8:144`. Kernel name `sdj` is recorded
as the current, non-stable observation only.

## 4. Comparison candidates at entry

Both previews are root-owned, parented to pid 1, and **are not** systemd
units: they were launched directly. Neither carries enforced containment.

| Port | PID | Executable path | SHA-256 | Source | Containment |
|---|---:|---|---|---|---|
| 19187 | 2147832 | `/root/ironkeeper-staging/ed9d1ad…/ironkeeper` | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` | `ed9d1ad` | **none** (no unit, no sandbox) |
| 19188 | 2526116 | `/root/ironkeeper-staging/9d86f0c…/ironkeeper` | `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd` | `9d86f0c` | **none** (no unit, no sandbox) |

Candidate command lines:

```text
19187: …/ed9d1ad…/ironkeeper serve --config /root/irk-w5/ironkeeper.json  --http-port 19187
19188: …/9d86f0c…/ironkeeper serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188
```

The 19187 SHA-256 matches the ACT's expected prefix `4b15eea8`. The 19188
SHA-256 is reconciled from the C1 acceptance record, whose `artifact_sha256`
is `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd` — the
ACT's "reconcile from predecessor manifest" instruction is satisfied by that
match, and no digest was assumed.

Both listeners are loopback-bound (`127.0.0.1`), which is a listening-scope
property, **not** an isolation boundary: the processes hold full root
authority outside any sandbox (see `02-isolation.md`).

## 5. Historical production evidence — authoritative originals

Observed in `/var/lib/ironkeeper/jobs/` on the production host. These are the
authoritative originals; no candidate copy is used as a substitute.

| Artifact | SHA-256 | ACT expectation |
|---|---|---|
| `job-20261213T153619Z-0001/terminal.json` | `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a` | matches `SURFACE_RECEIPT_SHA256` |
| `job-20261214T122710Z-0001/terminal.json` | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` | matches `DIAGNOSTIC_RECEIPT_SHA256` |
| `job-20261213T153619Z-0001/authority.json` | `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781` | matches expired maintenance-authority prefix `868c96cb` |
| `/var/lib/ironkeeper/qualification/residual-detectors.record` | `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c` | matches detector-record prefix `9ca2dbe6` |
| `job-20261213T153619Z-0001/checkpoint.json` | `8cc1cbd82755b97fb7098daa4af07416c4045fa136c465e234136227cf02ce0e` | terminal checkpoint |

Full per-file digests of both job directories and the surface attestation
subdirectory (`attestation-job-20261213T153619Z-0001-8:144/`) were observed in
the same sweep:

```text
surface:    authority 868c96cb  checkpoint 8cc1cbd8  custody 2f24c95f
            job ae897d41  manifest 7d07bd7c  progress 97511563
            submission cca76d30  terminal 09a38300  worker b920b2ab
            attestation/progress 29c9d820  attestation/terminal 4e2dee20
diagnostic: authority 748c437f  custody e9eba72d  job 9a066d62
            manifest fc216b79  submission 509dbfe8  terminal 61cbc4a2
            worker 1015d252
```

The detector record is the conserved **seven-entry** record and its bytes are
not modified by this ACT:

```text
ironkeeper-qualification-record 1
linux_raid_member / LVM2_member ×3 / zfs_member ×2 / linux_raid_member
(7 entries, libblkid 2.41.5, each 480 B observed / 4 probes / 0 failures)
```

Note for W7.2: the record does **not** name `sas-used-v2` or any other SAS
candidate; its applicability to the linked libblkid configuration must be
reconciled, not assumed.

## 6. Predecessor qualification — conserved, not repeated

The C1 native qualification at subject `9d86f0ca…` under Nim 2.4.2 is
accepted as historical subject-bound evidence (`.factory/evidence/
ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1/09-native-qualification.json`):

```text
compiler 2.4.2  (/root/irk-c2/nim/nim/nim-2.4.2/bin/nim)
memory manager orc, IRK_BLKID=1
subject 9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8 (tree 5d0030bf…), subject_matches true
required 8 / passed 8 / failed 0 / unobserved 0 / waived 0
campaign log /root/irk-c1-campaign/campaign.log
log sha256 ec60dc3450c32a8fefaf87453d531eb11710a506bba7d31b18c493bf174654af
gate timings 04:51:59 → 05:55:20 +03:00 (storage non-vacuity 58 min dominates)
```

Per W6.4 and W0.2 this campaign is **not** repeated. The C2 successor must
establish its own applicability through `tools/gate_requalification_decision.sh`.

## 7. Existing campaigns and temporary resources observed

`/root` holds predecessor-owned invocation scratch roots (`irk-c1*`, `irk-c2*`,
`irk-c2f*`, `irk-w5`, `irk-m2vh`, `irk-act0*`, `irk-baseline`, `irk-build-*`,
bundles, logs). W8 settles only resources **this ACT** creates and does not
broadly clean `/root` or `/tmp`.

`/root/ironkeeper-staging/` at entry holds seven roots:

```text
0e1393a 0ee63130… 0f6244f7… 1a27e14 e6435e1a… 9d86f0c…(19188) ed9d1ad…(19187)
```

## 8. Hygiene correction (W0.5)

`tests/operational/dashboard_witness/frontend_shim.js` carried a newly
authored extra EOF blank line (`…})();\n\n`). It now ends with exactly one
newline (`…})();\n`); `git diff --stat` reports `1 file changed, 1 deletion(-)`
and no other byte changed. Captured evidence under `.factory/evidence/` was
not touched.

## 9. Reconciliation verdict

```text
ENTRY_SUBJECT        4935913f2cfea50f8e33bd8d1cd4487e7bf4abc3 (tree 70c5a3f8…)
PREDECESSOR          9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8 (tree 5d0030bf…)
WORKTREE_CLEAN_ENTRY true
PRODUCTION_CONSERVED true  (executable 750e2255…, commit 146f349, 0 active jobs, 15 devices, 4 jobs)
HISTORICAL_DIGESTS   surface 09a38300… / diagnostic 61cbc4a2… /
                     authority 868c96cb… / detectors 9ca2dbe6… / checkpoint 8cc1cbd8…
PREDECESSOR_GATES    CARRIED_FORWARD_PENDING_APPLICABILITY (8/8 at 9d86f0c)
CANDIDATES_OBSERVED  19187 = 4b15eea8… (uncontained), 19188 = 0a81b159… (uncontained)
PHYSICAL_OPERATIONS  none
```
