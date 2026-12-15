# 08 — Delivery, handoff and conservation (W6)

## Status

```text
STAGING            BLOCKED  (no qualified candidate exists)
DEPLOYMENT         NOT EXECUTED  (and not authorised by this ACT)
CONSERVATION       OBSERVED AND UNCHANGED
ACCEPTANCE MATRIX  acceptance-results.json (46 conditions, observed statuses)
```

## Why staging is blocked

The ACT requires exactly one qualified successor under
`/root/ironkeeper-staging/<FINAL_IMPLEMENTATION_COMMIT>/`. That artifact must
carry `source_qualified=true`. It does not, because W4 has not closed:
`gate_storage_non_vacuity.sh` has produced no terminal verdict,
`gate_requalification_decision.sh` and `gate_fault_injection.sh` have not run,
and `gate_mutation_isolation.sh` **FAIL**s — at the subject and, identically, at
the pristine entry subject, so pre-existing rather than a regression from this
ACT.

The gate-built binary was therefore **observed but not staged**:

```text
path    /root/irk-c2-wt/build/ironkeeper
size    4156456
sha256  39835d89268ee0685b7b48e6d08b817c82372a2e2862f783188a635b79eed0d9
elf     64-bit LSB pie executable, x86-64, dynamically linked
blkid   libblkid.so.1
staged  false
```

Staging it would invite exactly the confusion the ACT forbids: an unqualified
executable presented as a release candidate. It is recorded here as provenance
only.

No staging directory was created for `588e9cc`. Existing staging directories
for earlier commits (`0e1393a`, `0ee6313…`, `0f6244f…`, `continuation-02-69e7aed`,
`finalization-c1-87fefa1`, `finalization-d12dcd4`) are untouched and are not
superseded by this ACT, because this ACT produced no successor.

## Deployment handoff — documented, not executed

This section is the procedure a later, separately authorised act would follow.
It grants no deployment authority and none of it has been performed.

1. **Candidate digest verification.** `sha256sum` the staged `ironkeeper` and
   compare with the digest recorded in its `MANIFEST.md`. Both must match the
   acceptance record before anything is installed.
2. **Embedded source identity.** Confirm the binary's embedded subject equals the
   staged commit and that `source_qualified=true` is recorded for it. For
   `588e9cc` the build reported `qualified=1, dirty=0`, but qualification is not
   established while AC28 fails.
3. **Native libblkid applicability.** Confirm `ldd` resolves `libblkid.so.1` and
   that no metadata-writing interface is present in the binary.
4. **Detector-record applicability.** Re-establish the residual-detector record
   against the actually linked library configuration. Not done here.
5. **Active-job and worker custody.** Reconcile registry and worker roster first.
   At observation time: **0** running `ironkeeper-job-*` units.
6. **Preserve the incumbent.** Current deployment, to be preserved byte-for-byte:
   - executable `/usr/local/bin/ironkeeper`
   - digest `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1`
   - `ExecStart=/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json`
   - config `/etc/ironkeeper/ironkeeper.json`
   - maintenance authority `/etc/ironkeeper/maintenance-scope.json`
     (`868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`)
7. **Atomic installation.** Install to a temporary name on the same filesystem,
   `fsync`, then `rename` over `/usr/local/bin/ironkeeper`. Never write in place
   over a running executable.
8. **Restart `ironkeeper.service` only.** No other unit, no worker unit.
9. **Verify live identity.** `systemctl show` `ExecStart`/`ActiveState`, then the
   live executable digest and the embedded subject from the running process.
10. **Historical evidence conservation.** Re-hash both receipts and require exact
    equality:
    - surface `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a`
    - diagnostic `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f`
11. **Browser acceptance.** UI01–UI22 against the deployed dashboard; currently
    `PENDING_OPERATOR` with the blocker recorded in `05-browser-witness.md`.
12. **Rollback.** Reinstate the preserved executable
    `750e2255…` by the same atomic rename, restore the preserved config if it
    changed, `systemctl restart ironkeeper.service` only, then re-verify the live
    digest equals `750e2255…` and re-hash both receipts. Rollback is complete
    only when those three observations match.

## Conservation, re-observed at closure

| Identity | Observed | Matches authority |
|---|---|---|
| Deployed executable | `/usr/local/bin/ironkeeper` `750e2255…` | yes |
| Service | `active`/`running`, `NRestarts=0`, active since 2026-12-14 15:26:03 MSK | untouched by this ACT |
| Surface receipt | `09a38300…` | yes |
| Diagnostic receipt | `61cbc4a2…` | yes |
| Maintenance authority | `868c96cb…` | unchanged |
| Running job workers | 0 | no replay, no submission |

No production restart, job submission, worker replay, registry mutation,
maintenance-authority change, storage-policy change or historical receipt
modification was performed. No physical device was opened or commanded.
