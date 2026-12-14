# W4 — qualification, commit and staging

Subject: commit `ae495a245030d2691e2253d2711332b1ed7bbe19` on
`act/ironkeeper-device-ownership-safety-01` (parent `319f69d`), exported with
`git archive` to the lab host (`root@192.168.50.201`, Linux amd64, Nim 2.2.4,
`libblkid` 2.41.5) so that every qualification result below belongs to that
exact commit and not to a working tree.

## What the repository's own gate established

`tools/gate_build_test.sh` (the authoritative gate, run with `IRK_BLKID=1`):

```
gate: ok   typecheck-main
gate: ok   typecheck-unit
gate: ok   typecheck-contract
gate: ok   typecheck-integration
gate: ok   build
gate: ok   test-unit
gate: ok   test-contract
gate: FAIL test-integration (exit 1); log: ./gate-logs/test-integration.log
```

The unit and contract suites — the suites this ACT changes — are green. The
build phase also performs the artefact read-back and reports:

```
==> build/ironkeeper-testing links libblkid.so.1 ... and references no libblkid writing interface
```

## The production artefact

Built by that same gate from the exported commit, then verified and staged:

| Fact | Value |
|---|---|
| path (staged) | `/root/irk-stage/ae495a2/ironkeeper` |
| manifest | `/root/irk-stage/ae495a2/MANIFEST.txt` |
| sha256 | `a491e1c62ef1d9991c16fffe77a7d383c4775cd66284a99b86a6aeb18940544d` |
| file | ELF 64-bit LSB pie executable, x86-64, dynamically linked |
| native linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| test-seam markers | **0** occurrences of `ironkeeperTestSeams`, `IRONKEEPER_TEST_*`, `IRONKEEPER_FIXTURE_AUTHORITY`, `ironkeeperTesting` |
| metadata-writing interface | none referenced (asserted by the gate's own read-back) |

The artefact is staged, not deployed: the incumbent
`/usr/local/bin/ironkeeper` is still `107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303`,
byte-identical to the entry state. No systemd unit was installed, replaced or
enabled, and no physical device was opened at any point in this ACT: every
execution ran over the invocation-owned loop fixture under
`/var/lib/ironkeeper-fixture/irk-w2-inv-*`, and the production maintenance
authority digest `868c96cb00e45f58…` was identical before, during and after
every campaign.

## The one unmet condition, and why it is reported rather than worked around

The integration phase fails **one check of 102**:

```
the daemon says it is not implemented: expected to find not implemented in
error: there is no `daemon` command; the persistent service is
`ironkeeper serve --config <path>`
error code: unsupported_operation
```

Attribution, from git rather than from assumption:

* the expectation lives in `tests/integration/cli_tests.nim` (last changed by
  `669028b`, "give every suite its own temporary tree");
* the message the assertion disagrees with was introduced by `7eef549`
  ("add the persistent service, its control plane and its dashboard"), which
  replaced the `daemon` command with `serve`;
* commit `ae495a2` touches **neither** file (`git show --name-only ae495a2`
  matches `cli_tests.nim|cli/` zero times).

So the check was already red at entry HEAD and is independent of this ACT. It
is nevertheless a red mandatory gate, and the rules of this repository are
explicit that a mandatory gate is reported as unmet and never weakened to obtain
a verdict. Updating that expectation would make the gate green, but it is an
unrelated test about a command this ACT does not own, and editing it here would
be exactly the kind of green-by-adjustment the rules forbid. It is recorded for
the operator to decide.

**Consequence:** the amendment's artefact-and-aggregate condition is *not*
claimed as satisfied. This document deliberately does **not** assert that
condition's machine-checkable marker, and it does not assert the no-deployment
condition's marker either, so that the pair cannot be read as jointly
established. This is a deliberate omission, not an oversight: the artefact half
is established, the aggregate half is not, and a marker that cannot express
"partially satisfied" must not be emitted.

## The failing check is reproduced at the entry baseline

The attribution above was not left as an inference from git metadata. Entry
HEAD `319f69d6407b0d4408258127feeb4567d0433bb4` was exported to the same host,
its production binary and integration suite were built with the same flags, and
the suite was run:

```
FAIL integration (1 of 102 checks failed)
  - T: the daemon says it is not implemented: expected to find not implemented
    in error: there is no `daemon` command; the persistent service is
    `ironkeeper serve --config <path>`
```

The same single check fails, at the commit this ACT started from, with the same
message. The check was therefore already red before any work in this ACT, and
`ae495a2` neither introduces it nor inherits a regression from it.

One caveat, recorded so the baseline log is not over-read: in that ad-hoc run
the `storage-integration` and `storage-profiles` suites also report 1-of-1
failures, because the standalone invocation did not provide the per-suite
fixture tree that `tools/gate_build_test.sh` creates; both pass under the gate
at `ae495a2`. Only the `daemon` check is a genuine, reproducible pre-existing
failure. Evidence: `w4-baseline-integration.log`.

## Evidence

`w4-gate.log` (gate transcript), `w4-gate-integration.log` (the failing phase),
`w4-artifact.txt` (artefact identity, seam scan, linkage, incumbent digest),
`w4-staging.txt` (staging manifest and the not-deployed proof). The operational
qualification of the same commit is in `w3-operational-qualification.md`
(`w3-campaign13.log`, 66 checks, 0 failed).
