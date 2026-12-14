# W6 — delivery and closure

Subject: `ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01` /
FINALIZATION-C1, work item **W6**. The delivered artefact is built from, and read
back at, the exact committed subject that passed the mandatory gates.

## 1. What is delivered

Exactly **one** qualified Linux amd64 production executable, staged with the
conserved seven-entry detector record beside it:

```
/root/irk-stage/c1-3a17e47/
  ironkeeper                5262563366894c5b3947c6db0fe05e3bdff818b650e2b014d4bf722d585eb8e6
  residual-detectors.record 9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c
  MANIFEST.txt              the read-back identity of both
  sha256sums.txt            the same two digests, as staged
```

Nothing was deployed. No service unit was created or replaced, no physical
device was opened, no submission reached a physical device, and no package was
installed globally on the host.

## 2. Identity, read back from the artefact

Every line below is an observation of the artefact, not of a build flag
(`w6/w6-artifact-identity.txt`, `w6/w6-staged-MANIFEST.txt`):

| property | observed |
| --- | --- |
| source commit | `3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3` (full 40-hex; the tree was clean before and after the build, `git status --porcelain` = 0) |
| source tree | `c78337ba18f968193e8a353601eff627798f16c8` |
| embedded identity | `ironkeeper version --json`: `source_commit=3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3`, `source_qualified=true` |
| build variant | `production` |
| SHA-256 | `5262563366894c5b3947c6db0fe05e3bdff818b650e2b014d4bf722d585eb8e6` |
| size | `3729328` bytes |
| architecture | `ELF 64-bit LSB pie executable, x86-64`, `BuildID[sha1]=18963643ad216c71f3cf640da8402a2cb34f82bc`, `for GNU/Linux 3.2.0` |
| compiler | `Nim Compiler Version 2.4.2 [Linux: amd64]`, sha256 `c03003752b4dba5bae4b9a6f8807dbf8961a92650815093cef6c1ab72966b006` |
| linked block-device library | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1`, canonical object `/usr/lib/x86_64-linux-gnu/libblkid.so.1.1.0`, sha256 `116b712c143ac68bb59f6d8e32ed8e05e0772c730a9ba55ec544dd28916af58c`, runtime identity `blkid from util-linux 2.41.5 (libblkid 2.41.5, 16-Jun-2026)` |

| metadata-writing interfaces | **none**: the 15 `blkid_*` symbols the executable leaves undefined are `do_probe`, `do_safeprobe`, `free_probe`, `get_library_version`, `known_fstype`, `new_probe`, `probe_enable_partitions`, `probe_enable_superblocks`, `probe_get_value`, `probe_numof_values`, `probe_set_device`, `probe_set_partitions_flags`, `probe_set_superblocks_flags`, `reset_probe`, `superblocks_get_name`; none is `blkid_do_wipe`, `blkid_wipe_all`, `blkid_probe_set_value` or `blkid_partlist_add*` |
| fixture and test seams | **none**: `strings` occurrences `IRONKEEPER_FIXTURE_AUTHORITY=0`, `IRONKEEPER_TEST_TOOL_DIR=0`, `ironkeeperTestSeams=0`, `fixtureTransport=0`, `IRONKEEPER_FIXTURE=0` |
| build recipe | `IRK_QUALIFIED_BUILD=1 IRK_BLKID=1 IRK_DEPS_PATH=<repo>/.deps/jschema NIM=<pinned 2.4.2> bash tools/build.sh`, `build exit=0` (`/root/irk-c1/w6-build.log`); the build reads the linkage back itself and printed `build/ironkeeper links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1 and references no libblkid writing interface` |
| mandatory gates at this subject | `tools/build.sh` plus `gate_build_test`, `gate_independent_check`, `gate_mutation_isolation`, `gate_requalification_decision`, `gate_fault_injection`, `gate_secret_scan`, `gate_storage_non_vacuity`: all `exit=0`, all `PASS`, in one isolated sweep at this subject (`/root/irk-c1/w5-sweep-final2.log`, `HEAD`/tree re-recorded at the end, `tree-dirty=0`) |

## 3. Detector record applicability

The staged record is the conserved reconciled record (7 entries, 919 bytes,
sha256 `9ca2dbe6…`), byte-identical to the record the predecessor staged and to
the record conserved in the repository (`w6/w6-staged-record-and-sums.txt`):

```
ironkeeper-qualification-record	1
qualification	linux_raid_member	2.41.5	16-Jun-2026	480	4	0	sha256:3cca5c51…
qualification	LVM2_member	2.41.5	16-Jun-2026	480	4	0	sha256:42dd4372…
qualification	LVM2_member	2.41.5	16-Jun-2026	480	4	0	sha256:843049f0…
qualification	zfs_member	2.41.5	16-Jun-2026	480	4	0	sha256:2990a23d…
qualification	zfs_member	2.41.5	16-Jun-2026	480	4	0	sha256:f0219489…
qualification	LVM2_member	2.41.5	16-Jun-2026	480	4	0	sha256:db57341d…
qualification	linux_raid_member	2.41.5	16-Jun-2026	480	4	0	sha256:42e75d99…
```

Applicability to the **linked** library is established, not assumed:

1. every entry states `library_version 2.41.5` and `library_date 16-Jun-2026`,
   which are exactly the version and date the linked object reports
   (`blkid from util-linux 2.41.5 (libblkid 2.41.5, 16-Jun-2026)`, object sha256
   `116b712c…`);
2. the three detector names the entries use are enumerated by that library and
   were recognised on producer-created media by the native campaign at this
   subject (`/root/irk-c1/w5-opbuild/run.log`): `detector=zfs_member linked=true
   supported=true`, `detector=LVM2_member linked=true supported=true`,
   `detector=linux_raid_member linked=true supported=true`, with
   `ok the library recognised zfs_member on /root/irk-zfs-witness.img`,
   `ok the library recognised LVM2_member on /root/irk-lvm-witness.img`,
   `ok the library recognised linux_raid_member on …/md-a.img`, and
   `failures=0`;
3. the digests that campaign produced for the producer-created ZFS and LVM media
   (`sha256:f0219489…`, `sha256:db57341d…`) are entries of this record, so the
   record and the live library agree on the same media.

## 4. Observations of the delivered executable

1. **`version --json`** — `build_variant=production`,
   `source_commit=3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3`,
   `source_qualified=true` (§2).
2. **Isolated service status** — the staged executable was started under its own
   network namespace with an invocation-owned state root and socket path
   (`/root/irk-c1/w6-iso`), so it could not reach the production socket, the
   production state directory or the production port. It reported
   `ironkeeper: listening on unix /root/irk-c1/w6-iso/control.sock and tcp
   127.0.0.1:9187`, `ironkeeper: source 3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3
   (0.1.0-dev, production), executable
   5262563366894c5b3947c6db0fe05e3bdff818b650e2b014d4bf722d585eb8e6`,
   `ironkeeper: 15 physical device(s) observed; no operation is started by the
   service`, served `/api/v1/status` and `/api/v1/jobs` with HTTP `200`, and
   stopped cleanly (`w6/w6-isolated-service.log`). The executable's own start-up
   line names the commit and its own digest: the delivered artefact states its
   own identity in operation, not only when asked.
3. **Isolated worker identity and diagnostic receipt with its custody records** —
   *not* observed for the production variant, and this is a disclosure rather
   than a claim. A worker runs only for an admitted submission, and in a
   production build the fixture path that makes an isolated submission possible
   is compiled out (§2, seam scan), so observing a worker and a receipt with this
   artefact would require submitting against a **physical** device, which this
   ACT does not authorise. The receipt path itself is established at this subject
   by the mandatory gate run, whose submission, custody and completion phases are
   non-vacuity witnesses over the same source (`gate_storage_non_vacuity`:
   `admission-record-exact`, `custody-completion-gate`,
   `qualification-configuration-binding`, `raw-consumer-exact-descriptor`, 27
   restored mutations), and by the W3/W4 campaign evidence for the seam build of
   the declared subject. No claim is made that the production artefact has been
   observed running a worker.

## 5. Superseded candidates and the incumbent

* `/root/irk-stage/final-6c707c1` (subject `6c707c1a…`, sha256 `a11c3a50…`) is
  marked **not authorised for deployment** in `SUPERSEDED-BY-c1.md`. Its
  artefacts and its evidence are left in place, not deleted.
* `/root/irk-stage/ae495a2` (sha256 `a491e1c6…`) already carried
  `SUPERSEDED.md`; it stays withdrawn and is not deleted.
* The deployed incumbent is preserved unchanged: `/usr/local/bin/ironkeeper`
  sha256 `107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303`,
  service `active`, `InvocationID=a0cceda3084045b7ba5edb2eeb21a9c9`, started
  `2026-12-14 04:05:07 MSK` — not replaced, not restarted, not stopped. The
  production maintenance authority document was not modified.
* Only invocation-owned resources were settled: the sweep's disposable trees,
  the W5 clone's build outputs, the W6 build directory and the isolated W6 state
  root are all under `/root/irk-c1` and `/root/irk-stage`; no unit, socket, loop
  device or authority document belonging to the deployment was touched.

## 6. Disposition

`SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_QUALIFIED` — the F01–F04 corrections are
established with their witnesses at the exact committed subject, the seven named
mandatory gates and the authoritative build pass at that subject, and exactly one
qualified production executable with the conserved seven-entry record is
delivered and identity-verified.

The delivery is a **candidate awaiting operator commissioning**. Deployment,
physical submission and browser acceptance remain outside this ACT.

