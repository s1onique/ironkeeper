# W2 — Original reversal evidence (R01–R04)

Each reversal restores a **permissive** behaviour in a disposable copy of the
artefact under test, runs the same witness that guards the property, and shows
the witness fails for the intended reason. A reversal is a witness only when the
mutation turns the guard RED and the pristine artefact turns it GREEN again.

Nothing in the repository was modified. Recorded machine-readable results:
`reversals.json`; raw driver log: `reversal-run.txt`; driver:
`/tmp/w3/r/run_reversals.py` (disposable).

## Restoration proof

```text
tests/operational/w2_witness.py sha256 before  04ff18c101a521fab08f09387090af35cd7514c4064fac000b1c6c04dd22c8f8
tests/operational/w2_witness.py sha256 after   04ff18c101a521fab08f09387090af35cd7514c4064fac000b1c6c04dd22c8f8
served script sha256 (unchanged)              f5ba400bc8bf8c4d2364afe67dbe875f32fa3e75bae0d0b07f08f1841f1b2696
```

Oracle mutations were applied by appending a same-named definition to a **copy**,
so the witness exercised the same call path with only the check removed. The
served-script mutations were applied to a copy at `/tmp/w3/r/served-R04*.js`.

## R01 — Event semantic conservation

```text
reversal_id       R01
base_subject      tests/operational/w2_witness.py sha256=04ff18c1…c8f8
affected_property every semantically relevant event member (sense_key, asc,
                  ascq, reassignment, recovery, unresolved) compared, not just
                  the event's position
modified_paths    /tmp/w3/r/oracle-R01.py  (_event_failures -> [])
expected_failure  the semantically altered event is ACCEPTED
actual_failure    ACCEPTED  R01 index/lba preserved; sense_key, asc, ascq,
                  unresolved replaced :: (no failure reported)
exit_status       1
restoration_digest 04ff18c101a521fab08f09387090af35cd7514c4064fac000b1c6c04dd22c8f8
restoration_verified true (GREEN re-run against the pristine oracle)
```

A position-only comparison accepts an event whose every measurement has been
replaced. The semantic comparison is load-bearing.

## R02 — Independent histogram verification

```text
reversal_id       R02
base_subject      tests/operational/w2_witness.py sha256=04ff18c1…c8f8
affected_property published interval roster independently derived, per-interval
                  counts verified, totals conserved, lba_observations required
modified_paths    /tmp/w3/r/oracle-R02.py  (partition_failures -> [])
expected_failure  R02(a) overlapping intervals and R02(b) missing total accepted
actual_failure    ACCEPTED  R02(a) address 10 counted twice, address 20 omitted,
                  total 2 :: (no failure reported)
                  ACCEPTED  R02(b) lba_observations removed entirely :: (none)
exit_status       1
restoration_digest 04ff18c101a521fab08f09387090af35cd7514c4064fac000b1c6c04dd22c8f8
restoration_verified true
```

A permissive validator accepts a double-counted address, an omitted address and
a distribution with no observation total at all.

## R03 — Bounded retrieval, digest binding and cache conservation

```text
reversal_id       R03
base_subject      tests/operational/w2_witness.py sha256=04ff18c1…c8f8
affected_property a derived interpretation must name the exact source receipt
                  digest, and every served report member must equal the receipt
modified_paths    /tmp/w3/r/oracle-R03.py
                  (interpretation_failures -> [], projection_failures -> [])
expected_failure  wrong source digest accepted; removed required report member
                  accepted
actual_failure    {"accepted": ["digest_binding", "report_member_conservation"],
                  "details": {"digest_binding": [], "report_member_conservation": []}}
exit_status       1
restoration_digest 04ff18c101a521fab08f09387090af35cd7514c4064fac000b1c6c04dd22c8f8
restoration_verified true
```

Without the binding comparison, an interpretation bound to `000…0` is
indistinguishable from a correctly bound one, and a report that omits a required
member passes as the receipt's own report.

## R04 — Frontend freshness and negative-response retention

```text
reversal_id       R04 / R04-lifecycle
base_subject      served script sha256=f5ba400b…2696
affected_property  (a) only positively established responses are retained
                   (b) a derived interpretation expires at diagDerivedTtlMs
modified_paths    /tmp/w3/r/served-R04.js, /tmp/w3/r/served-R04-lifecycle.js
                  diagCacheAdmissible -> return true
                  TTL comparison -> if(false)
expected_failure  retention of negative/contradictory documents; stale derived
                  reuse past TTL
actual_failure    R04 (FC01–FC12): 9 FAIL — FC02, FC03, FC04, FC05, FC06, FC09,
                  FC10, FC11 (+1)
                  R04-lifecycle (L01–L16): 3 FAIL — L08, L09, L11;
                  SUMMARY passed=13 total=16
exit_status       0 (witness reports per-check verdicts)
restoration_digest f5ba400bc8bf8c4d2364afe67dbe875f32fa3e75bae0d0b07f08f1841f1b2696
restoration_verified true (restored_failure_count = 0 for both witnesses)
```

Restoring the predecessor two-line guard re-admits empty, incomplete,
contradictory and unavailable documents, permanently poisoning a class, and
restoring unconditional derived reuse resurrects a superseded interpretation
after its window.

## Note on a harness defect, found by observation

The first R02 verdict was reported INCOMPLETE because the driver matched the
*refusal wording* ("more than once") that is absent precisely when the check is
removed. The reversal itself was correct; the matcher was not. It now matches the
probe label of the ACCEPTED line. This is recorded rather than quietly corrected
because a green-looking reversal with a broken matcher would establish nothing.
