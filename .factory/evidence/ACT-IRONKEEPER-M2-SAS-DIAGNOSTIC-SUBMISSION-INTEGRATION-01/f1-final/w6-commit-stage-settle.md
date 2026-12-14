# W6 — Commit, stage, settle, re-observe (F16, F17, F18, F19)

## The four authored EOF whitespace defects

Located by measurement rather than assumption. Exactly four files carried a
blank line at EOF that is **absent at HEAD** — that is what makes them authored
rather than inherited:

| File | HEAD | Worktree |
|---|---|---|
| `.factory/evidence/…/w1-native-detector-qualification.md` | `0a0a` | `…0a` |
| `.factory/evidence/…/w2-harness-hardening.md` | `0a0a` | `…0a` |
| `tests/operational/w1_native_qualification.nim` | `0a0a` | `…0a` |
| `tests/operational/w2_witness.py` | `0a0a` | `…0a` |

Five further files end in `0a0a` **at HEAD too**
(`storage/ownership/metadataprobe.nim`, `tests/integration/cli_tests.nim`,
`tests/unit/service_diagnostic_tests.nim`,
`tests/unit/service_durability_tests.nim`,
`tests/unit/storage_ownership_tests.nim`). They are inherited from earlier work,
so they were deliberately **not** touched: this ACT corrects what it authored,
and a whitespace sweep of unrelated files would be an unrequested change.
`tests/operational/__pycache__` was removed from the worktree and not committed.

## The commit

`6c707c1abc1d2eb7cf4ec499e112813300f7b474` — "fix(m2): close
diagnostic-submission integration residuals", created with **explicit
pathspecs**: the six modified `src` files plus the new
`src/ironkeeper/storage/ownership/producerwitness.nim`, six test files, the two
modified evidence notes, `f1-final/` and `w5/`. The worktree was clean
beforehand and is clean afterwards.

Raw captures (`f1-final/w4-campaign-final.out`, `w5/gate2.out`) do report
trailing whitespace under `git diff --cached --check`. They were committed
**unchanged**: the ACT requires raw evidence preserved byte-for-byte, and
normalising a capture to satisfy a whitespace checker would destroy the property
the capture exists to provide. The check's complaint is therefore recorded here
as an accepted, deliberate exception and not as an ignored failure.

## The artifact belongs to the commit — proved by tree identity

The version module embeds no git commit (only `0.1.0-dev` and the variant), so
identity is established the only way it honestly can be: the built tree must
equal the committed tree, byte for byte.

A manifest of all 596 regular files in `HEAD`'s `src/`, `tests/` and `tools/`
(manifest sha256 `95ea9ef8c81b2520b49bf0ba5126fe950ebbed82e5bfa8045c8a6b8a16638856`)
was verified on the host against `/root/irk-f1/subject`, the tree the
authoritative gate built:

```text
verify_rc=0   ok=596   failed=0
```

So the gate's production artifact **is** the artifact of committed subject
`6c707c1`, and reusing it is reuse of the accepted gate subject rather than an
unrelated binary.

## The staged candidate

`/root/irk-stage/final-6c707c1/`

```text
ironkeeper                 a11c3a50d984d98f5b0cefd1aea378a219f8df77d0007e44b2f9d853d48a5070   3 697 168 bytes
residual-detectors.record  9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c         919 bytes
MANIFEST.txt, sha256sums.txt, SUPERSEDED.md
```

The executable is ELF 64-bit LSB pie x86-64, `version --json` reports
`build_variant: production`, it resolves `libblkid.so.1` →
`/lib/x86_64-linux-gnu/libblkid.so.1` (object sha256 `116b712c…`), and the
incumbent forbidden check finds **no** metadata-writing interface. The 15
libblkid interfaces it references are all probe/read (`do_probe`, `do_safeprobe`,
`free_probe`, `get_library_version`, `known_fstype`, `new_probe`,
`probe_enable_partitions`, `probe_enable_superblocks`, `probe_get_value`,
`probe_numof_values`, `probe_set_device`, `probe_set_partitions_flags`,
`probe_set_superblocks_flags`, `reset_probe`, `superblocks_get_name`).

Seam absence was settled with the incumbent probe from
`tests/operational/w1_receipt_crash.sh:27` **and a non-vacuity control**:

```text
build/ironkeeper          fixture_authority=absent     build_variant=production
build/ironkeeper-testing  fixture_authority=PRESENT    build_variant=testing
```

The same probe detects the seam when it is present, so its silence about the
production artifact is evidence rather than a broken test.

The superseded artifact is marked, not deleted:
`/root/irk-stage/ae495a2/SUPERSEDED.md` states that it was built from
implementation subject `ae495a2`, carries none of the finalization corrections,
is accompanied by no qualified detector record, and must not be deployed.

## Settlement of invocation-owned resources (F17)

Custody was established **before** any removal. Every target root was checked
for referencing processes and every loop for its backing file:

```text
/root/irk-w2            references_pids=[none]     /dev/loop5 backing=/root/irk-w2/fixture.img
/var/lib/irk-w2         references_pids=[none]     /dev/loop6 backing=/root/irk-w2/fixture.img
/root/irk-w1-base       references_pids=[none]     /dev/loop7 backing=/root/irk-w2/fixture.img
/root/irk-w1-run        references_pids=[none]
/root/irk-w5            references_pids=[none]     (5 fixture invocation dirs: all [none])
```

Settlement, one named identity at a time — no wildcard `systemctl stop`, no
`reset-failed`, no `losetup -D`, no blanket kill, no recursive delete of an
unverified root:

* `/dev/loop5`, `/dev/loop6`, `/dev/loop7` detached individually, each guarded
  by a check that its backing file **is** `/root/irk-w2/fixture.img`; a device
  whose backing did not match would have been refused rather than detached.
  This is the same triple attachment that reproduced the W4.1 defect.
* `/root/irk-w2`, `/var/lib/irk-w2`, `/root/irk-w1-base`, `/root/irk-w1-run`,
  `/root/irk-w5` removed by explicit name.
* The five `/var/lib/ironkeeper-fixture/irk-w2-inv-20261214T0715*` invocation
  directories removed by explicit name.

After settlement the attachment table holds only predecessor resources —
`loop0 /root/irk-m2lite-fixture.img`, `loop1 /root/irk-lvm-witness.img`,
`loop2 /root/irk-zfs-witness.img`, `loop3 /root/ms-fixture.img`,
`loop4 /var/lib/ironkeeper-fixture/campaign.img` — all preserved and none of
them invocation-owned.

**Preserved deliberately:** `/root/irk-w0-preserved` (17 receipts plus
`receipts.sha256`, logs, qualification), `/root/irk-f1` (the build and gate
tree), `/root/irk-stage` (it now holds the deployment candidate — the W0 plan
to remove it predates the staging that W6 requires, and the candidate must stay
available), `/root/irk-staging` (the historical `79562ff` staging),
`ironkeeper-fixture.service` (active), and all 47 transient job units. The
transient units were **not** reset: they are the historical job evidence.

## Production re-observed after settlement (F18)

```text
ActiveState=active   SubState=running   MainPID=369830
InvocationID=a0cceda3084045b7ba5edb2eeb21a9c9
ExecStart=/usr/local/bin/ironkeeper serve --config /etc/ironkeeper/ironkeeper.json
/usr/local/bin/ironkeeper  107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303  3 682 856 bytes
/etc/ironkeeper/maintenance-scope.json  868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781
/etc/ironkeeper/ironkeeper.json         57c3e6fef5029ef1c09edaae186a83060155ec35656b80a51ced3aec1a4e8321
/var/lib/ironkeeper/qualification/residual-detectors.record  06f55ea2…  539 bytes
```

The deployed executable is exactly the digest the ACT requires it to remain; the
operator authority documents are unchanged; and the installed detector record is
unchanged at 539 bytes and 4 rows — the reconciled candidate was **not**
installed over it. Nothing was deployed and no service was restarted.

## Disposition reasoning recorded with the evidence

Every acceptance condition F01–F19 is established with a witness: the CLI
correction with its reversal, transport containment with nine negatives and two
reversals, the qualification admission boundary with its reversal, the truthful
refusal receipt with its reversal, the fixture lifecycle and crash boundaries,
the pinned compiler, the 77-check campaign, the authoritative gate, and now the
staged artifact, the settlement and the conserved production identity.

One boundary is **not** established, and it is stated plainly rather than
absorbed: six incumbent CI gates could not be executed to a verdict on the lab
host, which has no `git`, no `gitleaks` and no `check-jsonschema`. They are
recorded as environment failures in `w5-toolchain-and-gate.md`, never as passes,
and no gate was weakened. Because a mandatory condition therefore remains
unresolved, the terminal disposition is `INCOMPLETE` with that boundary named,
rather than `QUALIFIED` on evidence that was not obtained.
