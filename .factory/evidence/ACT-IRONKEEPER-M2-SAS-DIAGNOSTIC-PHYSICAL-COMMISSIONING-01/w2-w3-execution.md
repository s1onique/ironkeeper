# W2 + W3 — Fresh authorisation and exactly one native diagnostic operation

Host `192.168.50.201`. Raw evidence: `w2-revalidation.txt`,
`w3-submission.txt`, `w3-chain.txt`, `w3-rpc-retrieval.txt`, and the exported
receipt under `receipt/`.

## W2 — Fresh physical authorisation

**Operator authorisation** (verbatim answer, obtained after W1 completed):

> Authorise sas_diagnostics on naa.5000c50059ad07db, 10-minute window,
> allow_wake=true

The authorisation covers exactly one operation and nothing else:

| field | authorised value |
| --- | --- |
| operation | `sas_diagnostics` |
| WWN | `naa.5000c50059ad07db` |
| serial | `6XS362L10000B2399EB6` |
| model | IBM-ESXS `ST9900805SS` |
| firmware | `B55E` |
| capacity | `900185481216` bytes |
| last observed subject | `8:144` |
| window | 10 minutes maximum |
| wake | permitted (`allow_wake=true`, the operator's explicit decision) |

No surface scan, self-test, background-scan activation, counter reset,
parameter modification, signature erasure or storage admission was authorised.

**Pre-submission revalidation** (`w2-revalidation.txt`, observed
`2026-12-14T12:27:00Z`, through the deployed production binary, not through a
remembered kernel name): `inventory list --json` returned exactly
`matching_devices=1` for `naa.5000c50059ad07db`, with
`identity.confidence = authoritative`, identifiers `scsi_wwn 5000c50059ad07db`,
`serial 6XS362L10000B2399EB6` and `disk_sequence_number 18`, and with
`vendor IBM-ESXS`, `model ST9900805SS`, `firmware B55E`,
`capacity_bytes 900185481216`, `transport sas`, `kernel_name sdj`. The kernel
independently agrees: `/sys/block/sdj/dev` = `8:144`, `rev` = `B55E`,
`blockdev --getsize64 /dev/sdj` = `900185481216`. The kernel name `sdj` and
the registration `18` were re-read here as **observations**; the authority is
the WWN and the serial, which both match the authorisation.

**Fresh maintenance authority.** Materialised only after the approval and
after that revalidation, into `/etc/ironkeeper/maintenance-scope.json`
(atomic replace), sha256
`748c437f519cb9212736f8b7fd4020c4372a8a091867d3855217df609cc52f5a`:

```
subject_key 8:144   registration 18   operations ["sas_diagnostics"]
policy_version irk-ownership-policy-1  exclusion_mechanism kernel-exclusive-claim
starts_at 2026-12-14T12:27:05Z   expires_at 2026-12-14T12:37:05Z   (ten minutes)
operator operator-physical-sas-diagnostic-commissioning
```

The previous document (sha256 `868c96cb…`, the expired media window) was
preserved byte-for-byte as
`maintenance-scope.json.pre-commissioning-20261214T122705Z` before the
replace. The authority admits `sas_diagnostics` and nothing else: the
`operations` array names one operation, so a surface read, a self-test or any
other intent would be refused against the same document.

## W3 — Exactly one native diagnostic operation

**Submission** (`w3-submission.txt`), through the incumbent production Unix
socket `/run/ironkeeper/control.sock` as a newline-framed JSON-RPC 2.0 request
`attestation.start` with
`{device: naa.5000c50059ad07db, operation: sas_diagnostics,
profile: sas-used-v1, authorization: maintenance-scope.json, allow_wake: true}`.
Submitted once. The service answered `state: accepted`:

```
job_id          job-20261214T122710Z-0001
operation       sas_diagnostics
policy_version  irk-ownership-policy-1
authority.digest 748c437f519cb9212736f8b7fd4020c4372a8a091867d3855217df609cc52f5a
source_commit   146f3498ca062f79c390e47d7fee819ea19a92cc
executable_digest 750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1
```

The plan's own note is the honest boundary: *submission is not admission*.

**The eight observed links of the chain.**

1. **RPC admission.** Accepted over the socket, with the authorised digest and
   the ten-minute window echoed back in the plan. The calling peer identity was
   `uid:0 pid:1012724`, recorded in the receipt.
2. **Durable submission.** `job.json`, `submission.json` and the frozen
   `manifest.json` exist in the job directory. The submission intent names
   `request_identity e04a4164…`, `authority_digest 748c437f…`,
   `allow_wake "true"`, the pinned executable and
   `source {commit 146f3498…, build_variant production}`; the frozen manifest
   carries `operation sas_diagnostics`, `policy_version
   irk-ownership-policy-1`, `profile sas-used-v1`,
   `wwn naa.5000c50059ad07db`, `serial 6XS362L10000B2399EB6` and
   `authorized "true"`.
3. **Systemd worker identity and executable pin.** Unit
   `ironkeeper-job-20261214T122710Z-0001.service`, invocation
   `a675e208290748f69c48a37ceacdac7c`, boot
   `b5665439-6b2f-461d-98ab-82d09852e409`, main pid 1012730 / start ticks
   56434738; the pin
   `/var/lib/ironkeeper/executables/750e2255…/ironkeeper` is byte-identical to
   the installed executable (`sha256sum` `750e2255…`), and `pin.json` records
   `source_path /usr/local/bin/ironkeeper`. `custody.json` records
   `pinned_executable_digest` and `running_executable_digest` both
   `750e2255…` and `source_commit 146f3498…`.
4. **Ownership-provider assessment.** `admission.reasons` is empty and every
   provider row is `complete`: `block_graph`, `block_dependencies`,
   `mount_namespaces`, `swap`, `lvm_active`, `md_active`, `multipath`,
   `zfs_active_membership`, `zfs_residual_label` and `lvm_residual` (and the
   remaining rows), each with its source (`sysfs`, `procfs`,
   `zpool-status-json+sysfs`, `metadata_probe`) and with the residual rows
   citing `libblkid 2.41.5` — the library version the installed qualification
   record names.
5. **Native read-only diagnostic command roster.** Thirteen `LOG SENSE`
   commands were planned and thirteen issued, in the fixed roster
   `0x00/0x00, 0x00/0xFF, 0x02/0x00, 0x03/0x00, 0x05/0x00, 0x06/0x00,
   0x0D/0x00, 0x0E/0x00, 0x10/0x00, 0x15/0x00, 0x15/0x01, 0x18/0x00,
   0x2F/0x00`, each with its CDB (`4d00400000000000fc00`, …), its support
   classification, its outcome, its sense, its requested/available/raw byte
   lengths, its `evidence_ref`, its decoder (`irk-scsi-log-v1`) and its
   per-command `advertisement` assessment. No command outside that roster was
   issued, and no write command exists in it.
6. **Durable terminal receipt.** `terminal.json` (65065 bytes, sha256
   `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f`)
   with `execution {state completed, admission_refused false, stop gsComplete,
   roster_exhausted true, questions_asked 13, planned_questions 13,
   completeness partial}`, `service_disposition "completed"`,
   `evidence_complete true`, `evidence_bytes 1956`, and `media_verdict null`.
7. **Receipt retrieval through RPC and HTTP.** `attestation.report` returned
   the receipt (`w3-rpc-retrieval.txt`: `has_result=True`, operation
   `sas_diagnostics`, 13 capabilities, 13 command evidence entries, the same
   assessment), and `GET /api/v1/jobs/job-20261214T122710Z-0001` returned the
   same terminal object (`receipt-via-rpc.json`, `receipt-via-http.json`).
   The RPC connection carried 122 trailing bytes after the complete document —
   a JSON-RPC error `-32600 "the request deadline expired"` — because the
   client held the connection open past the service's request deadline. That
   is a client-side framing observation, recorded here rather than hidden: the
   receipt itself was delivered completely before it.
8. **Worker custody and reservation settlement.** The unit is `inactive/dead`
   with `Result=success`, `ExecMainStatus=0`, and systemd no longer lists it
   (`0 loaded units listed`). The only `ironkeeper` process is the service
   main pid 1012017. The device lock
   `/var/lib/ironkeeper/run/ironkeeper/locks/device-8-144.lock` names
   `operation=sas_diagnostics pid=1012730` and is **FREE**; the new
   request-claim `e04a4164…json` names
   `job-20261214T122710Z-0001` and settles with the completed receipt. No
   worker and no unresolved reservation remains.

**Exported receipt.** `receipt/` holds the complete original receipt — every
command's CDB, status, sense, response lengths, raw evidence reference,
decoding outcome and capability assessment — together with the job record,
submission intent, frozen manifest, authority, worker identity and custody
document: `terminal.json`, `receipt-via-rpc.json`, `receipt-via-http.json`,
`job.json`, `submission.json`, `manifest.json`, `authority.json`,
`worker.json`, `custody.json`.

**Identity reconciliation.** The production worker, the pin, the custody
document and the receipt all name the same executable digest
`750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1` and the
same source commit `146f3498ca062f79c390e47d7fee819ea19a92cc`, which are the
digest and commit of the installed executable verified in W1 — so the receipt
was produced by the deployed artefact and by nothing else.

**Non-success is reported as it is.** Three of the thirteen commands were
answered with sense `0x05/0x24/0x00` (invalid field in CDB, the subpage code
byte) for pages `0x00/0xFF`, `0x0E/0x00` and `0x15/0x01`; page `0x15/0x00`
returned a truncated 1024-byte response. These are observations of the device,
not execution failures: the execution disposition is `completed` and the
diagnostic completeness is `partial`. They are analysed in W4.
