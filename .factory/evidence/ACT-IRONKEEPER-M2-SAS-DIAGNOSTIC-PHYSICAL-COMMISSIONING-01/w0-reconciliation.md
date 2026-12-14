# W0 — Qualification and deployment preflight

Subject under acceptance: FINALIZATION-C1R implementation
`146f3498ca062f79c390e47d7fee819ea19a92cc` (parent `030d434`), entry head
`90c08d87b98e0f7a4a0241eea458dc131ce88cf5`. Host `192.168.50.201`, Linux
amd64. Nothing was rebuilt and no production unit was touched in W0.

## 1. The two missing mandatory gates, executed at the subject

Only the two gates that the C1R record did not carry were run. The five gates
already established at this subject (`gate_build_test`, `gate_schema_drift`,
`gate_mutation_isolation`, `gate_storage_non_vacuity`, `gate_fault_injection`,
`ALL_GATES_DONE`, `tree_clean: yes` in `c1r-gates-status.txt`) were **not**
repeated.

Both were executed once, in the incumbent checkout `/root/irk-c1` whose
`HEAD` **is** the implementation subject and whose worktree was clean before
and after:

```
subject: 146f3498ca062f79c390e47d7fee819ea19a92cc
tree_before: 0
independent_exit=0
secret_scan_exit=0
tree_after: 0
```

* `tools/gate_independent_check.sh` — `gate: PASS independent-check`
  (`w0-gate_independent_check.log`). The independent `check-jsonschema`
  0.31.2 implementation decided every verdict: metaschemas, example config,
  generated config report, version document, schema index, validation
  document, the truncated report (no unsupported `PASS`, truncation marked),
  the classified error document, and the storage inventory, observation and
  evidence-manifest documents produced by the test-variant binary. The
  validator is the genuine package behind a two-line shim that only sets
  `PYTHONPATH` and `exec`s the module.
* `tools/gate_secret_scan.sh` — `gate: PASS secret-scan: no findings`
  (`w0-gate_secret_scan.log`), gitleaks 8.30.1 over 343 commits, exit status
  0, and the mandatory report parsed as a zero-length JSON array.

Outputs were written outside the worktree (`/root/gate-outs/w0-commissioning`,
`GATE_LOG_DIR=/root/gate-logs`), because a log written inside the repository
would dirty the tree and drop the embedded source identity from any rebuild.
No rebuild happened here, so the staged artefact's identity is untouched.

Together with the five inherited results, all seven mandatory gates now hold
at one subject.

## 2. Staged artefact

`w0-host-observation.txt`, observed on the host:

```
750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1  /root/irk-stage/c1-146f349/ironkeeper
9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c  /root/irk-stage/c1-146f349/residual-detectors.record
```

Both digests equal the digests the instruction names, and both equal
`sha256sums.txt` and `MANIFEST.txt` in the same directory. `MANIFEST.txt`
records `subject=146f3498…`, `size=3729192`, `build_variant=production`,
`source_commit=146f3498…`, `source_qualified=true`, an x86-64 ELF PIE linked
against `libblkid.so.1` with only the fifteen read-only `blkid_*` probe
symbols undefined, and every fixture/test seam at `0` with the testing build
reporting `4` as the detecting control. The predecessor stage
`/root/irk-stage/c1-3a17e47` is preserved in place.

## 3. Reconciliation

**Compiler provenance.** The artefact was built by the host's own
`/root/nim-2.2.4/bin/nim` — `Nim Compiler Version 2.2.4 [Linux: amd64]`, a
native x86-64 compiler. The build log (`successor-build.log`) shows the
production build of `src/ironkeeper.nim` into `build/ironkeeper`, the
data-driven libblkid backend, and the embedded source subject
`146f3498… (qualified=1, dirty=0)`. `build/ironkeeper` in the checkout is
byte-identical to the staged artefact
(`750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1`), so the
staged file is the output of that build and not a re-linked or copied twin.

**Library applicability.** The staged executable needs `libblkid.so.1`; the
host provides util-linux 2.41.5 (`blkid from util-linux 2.41.5 (libblkid
2.41.5, 16-Jun-2026)`), and `ldd` on the host resolves the dependency to
`/lib/x86_64-linux-gnu/libblkid.so.1`. The staged qualification record names
the same `2.41.5` build for every one of its seven entries, so the record's
applicability predicate holds on this host.

**Production variant.** `build_variant=production` in the manifest and in
`version --json`; the seam counters are all zero and the fixture transport is
compiled out. The live incumbent also reports `production`.

**Embedded source identity.** `source_commit=146f3498ca062f79c390e47d7fee819ea19a92cc`,
`source_qualified=true` — the successor identity, not the incumbent's
`da0d60ae…`.

**Service configuration.** `/etc/systemd/system/ironkeeper.service` runs
`/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json`
with `RuntimeDirectory=ironkeeper`, `StateDirectory=ironkeeper` and
`ReadWritePaths=/var/lib/ironkeeper`; the configuration names
`state_directory=/var/lib/ironkeeper` and
`socket_path=/run/ironkeeper/control.sock`. Nothing in the staged artefact
changes that contract, so the deployment is an executable-and-record swap of
an already-declared layout, not a service redefinition. (The unit carries one
harmless, pre-existing diagnostic: `StartLimitIntervalSec` under `[Service]`
is an unknown key and systemd ignores it; the same key is correctly present
under `[Unit]`.)

**Existing registry.** Three jobs are registered and all three are terminal:
`job-20261213T153619Z-0001` is `completed` with a durable terminal receipt
(media verdict `INCOMPLETE`, reason
`mandatory_observation_missing: scsi.pending_defect_count was not observed at
both points of the scan`); `job-20260101T000000Z-9001` and
`job-20260101T000000Z-9002` are `abandoned` witnesses with no receipt. The
live API reports `job_count: 3`, `active_job_count: 0`. These are historical
receipts and are preserved, not modified.

**Reservations.** One request-claim entry, `676cd143…`, names
`job-20261213T153619Z-0001` with an empty `claimed_at`. It is **not**
unresolved: `classifyRequestClaim` preserves a claim only while nothing that
outranks the missing document survives, and for this claim the record, the
submission intent, the worker identity, the custody document and the terminal
receipt all survive. The claim belongs to the completed job and settles with
it. The five device lock files under
`/var/lib/ironkeeper/run/ironkeeper/locks/` carry the pid of a worker that no
longer exists and every one of them is an advisory `flock` that is **free**
(`flock -n … true` succeeds for all five), so no lock is held by a live
process.

**Worker custody.** `custody.json` and `worker.json` for
`job-20261213T153619Z-0001` name pid 64546 / start ticks 48929688 / invocation
`d7e1db4e…` and pinned executable `d9a5fd83…`; that process does not exist.
`pgrep -af "ironkeeper serve"` returns exactly one process, the incumbent
service main pid 369830. `terminal.json.claim` is an empty marker file left by
the completed publication. No worker is active.

**Maintenance authority.** `/etc/ironkeeper/maintenance-scope.json` holds the
expired operator window (`media_qualification` on `8:144`, registration 18,
`2026-12-13T15:36:03Z` → `2026-12-13T23:36:03Z`, sha256 `868c96cb…`). It does
not admit any operation now. Byte-identical copies of the pre-existing
authority are preserved as `.pre-first-physical-2026-12-13T15:36:03Z` and
`.saved` (`c93abb4e…`). W5 must restore the operator's prior authority
without reactivating either expired window.

**Zero conflicting operations.** `active_job_count: 0`, all device locks free,
no live worker, one request-claim entry that settles with its completed job,
and no maintenance window in force. Nothing in the production registry
conflicts with deploying the successor or with one diagnostic operation.

## 4. Observations that are recorded but not acted on

* A **fixture** control-plane fleet from the durability campaign is still
  running: `ironkeeper-fixture.service` (`/opt/irk-act02/ironkeeper-fixture`,
  ports 9189–9194, testing builds with `IRONKEEPER_FIXTURE_AUTHORITY=loop4`).
  Each has its own state directory, its own socket path and its own
  configuration; none of them reads or writes `/var/lib/ironkeeper`, none of
  them holds any device lock under the production lock directory, and the
  fixture transport never calls `SG_IO`. They are not operations in the
  production registry and they cannot submit a production operation, so they
  do not conflict with this deployment. They are left untouched: this ACT
  authorises no cleanup beyond the deployed service.
* Nineteen failed `ironkeeper-job-*` transient units from the December 13
  campaign are retained by systemd. They are terminal and inactive; they are
  historical records and are left in place.
* The installed qualification record at
  `/var/lib/ironkeeper/qualification/residual-detectors.record`
  (sha256 `06f55ea2…`) has **four** entries; the staged record
  (`9ca2dbe6…`) has **seven**. The three extra entries are additional
  `LVM2_member`, `zfs_member` and `linux_raid_member` samples of the *same*
  util-linux 2.41.5 build — the staged record is the conserved, superset
  qualification of the identical library, not a different predicate. The
  staged record is therefore the applicable one and is what W1 installs,
  keeping the incumbent record aside as a rollback artefact.
* `/dev/disk/by-id/wwn-0x5000c50059ad07db` still resolves to `sdj`, and
  `8:144`, vendor `IBM-ESXS`, model `ST9900805SS`, firmware `B55E` agree with
  the W2 subject. The kernel name and registration are recorded as
  observations only; they are not authority.

## Verdict

W0 passes. The FINALIZATION-C1R implementation is accepted at
`146f3498…` with all seven mandatory gates green at that subject, the staged
executable and record match their named digests exactly, the toolchain and
library are applicable to this host, the production variant and embedded
source identity are the successor's, and the host carries zero active or
unresolved operations that conflict with deployment or commissioning.
Deployment is held pending explicit operator approval (W1).
