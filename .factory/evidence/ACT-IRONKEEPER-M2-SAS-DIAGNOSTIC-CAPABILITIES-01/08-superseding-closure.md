# Superseding closure account — CONTINUATION-02

This account supersedes `06-closure.md`, which closed the *protocol layer* of
this ACT and left the service integration open. It states what the integrated
subject now is.

* **Entry HEAD:** `61ee61cf14d158c5a7159fd6db200933389c6556`
* **Branch:** `act/ironkeeper-device-ownership-safety-01`
* **Subject commit:** `69e7aed89edf0005f0e225327013dcee0fbc353b`
* **Verdict:** `SAS_DIAGNOSTIC_PRODUCTION_COMPOSITION_QUALIFIED` —
  AC01–AC18 satisfied, source committed, native tests passed, the exact
  production executable built from that commit and staged. Operator
  authorisation for the physical operation is **pending and not implied**.

No physical device was opened. No production deployment was performed. No
profile was activated. No historical verdict was modified.

## 1. Correction matrix

| finding | correction | witness |
| --- | --- | --- |
| R01 report finalization | `runDiagnosticComposition` performs acquisition, decoding, observation emission and assessment and returns the finalized report; the executor only calls it and copies the result | AC01, `service-diagnostic/composition`, `service-diagnostic/executor` |
| R02 enumeration grammar | enumeration records are dispatched to `decodeSupportedPages` immediately after transport validation and never to the generic log-parameter parser; page code, SPF, subpage, declared length and pair boundaries are validated; golden forms 00 00 / 40 FF / 55 01; oracle document corrected for SP and the descriptor-sense header | AC02–AC05, protocol suite (208 checks) |
| R03 single question plan | one `planQuestions()` of thirteen questions drives commands, order, allocations, timeout, roster and completeness | AC06 (roster identity, command by command), `service-diagnostic/plan` |
| R04 observation truthfulness | decoded-outcome establishment, duplicate/conflicting singletons refused, truncated pages partial with independently valid quantities kept, error counters counted, refused commands never counted as issued | AC07–AC10, `service-diagnostic/lifecycle` |
| R05 terminal lifecycle | the diagnostic receipt is classified by the incumbent `classifyReceipt`; cancelled stays cancelled, refusal is refused, completed-with-partial stays completed, publication failure establishes no durable completion | AC12, AC13, AC15, AC16 |
| R06 capability support | opcode rejection (5/20), page rejection (5/24) and indeterminate field rejection are distinct; advertisements compared only when complete; direct observations survive a failed enumeration | AC05, AC11 |
| R07 evidence conservation | production clock per command, `cmd-N` evidence identity on observations and capability rows, background-event lifetime reference, transport evidence and raw digests preserved, admission provider table published row by row | AC17, AC15 |
| W2 dispatch | the worker dispatches `sas_diagnostics` to its own executor before any surface option is built | AC14 (actual worker dispatch, native Linux) |

## 2. Native results

Focused diagnostic suite on the laboratory host (Linux 7.0.2-6-pve, x86_64):

```
ok   service-diagnostic/plan (7 checks)
ok   service-diagnostic/guard (16 checks)
ok   service-diagnostic/boundary (11 checks)
ok   service-diagnostic/executor (7 checks)
ok   service-diagnostic/composition (29 checks)
ok   service-diagnostic/lifecycle (19 checks)
ok   service-diagnostic/dispatch (7 checks)
FOCUSED_EXIT=0
```

Aggregate unit suite, native Linux: 39 suites reported `ok`,
`AGGREGATE_EXIT=0`.

The workstation (darwin) runs every suite except `dispatch`, which needs
`/proc` for the worker's custody identity and therefore reports a skip there
rather than an approximation.

Non-vacuity: six reversals were applied to production source, built, run and
restored — report finalization removed, generic parser applied to
enumeration, execution plan diverged from the validated plan, truncated
evidence promoted to completeness, cancellation mapped to failed, and the
diagnostic dispatch falling through to the surface reader. Each failed the
witness named in `07-w3-qualification.md` §4, and every source was restored
and re-verified.

## 3. Defects the correction found

* The assessment read establishment from the transport outcome, so a page
  that answered without its quantity counted as established (R04).
* The golden fixtures omitted the log-parameter control byte, so the
  corrected grammar was being measured against malformed pages (R02).
* A divergent roster crashed the witness instead of reporting it; the roster
  comparison now bounds by both lengths and asserts roster-length equality.
* Only a native run exposed that the worker's custody identity needs `/proc`
  and that `manifestField` raises on an absent `authorized` key. The witness
  supplies an explicit `"authorized":"false"`. The second is recorded as a
  residual observation outside R01–R08 and is not changed here.

## 4. The exact production artefact

Built on the laboratory host `root@192.168.50.201` (Linux 7.0.2-6-pve,
x86_64) from a `git archive` of the subject commit — not from the working
tree — using the project's own recipe with the native backend requested:

```
git archive 69e7aed | tar -x -C <clean directory>
IRK_BLKID=1 IRK_DEPS_PATH=$PWD/.deps/jschema sh tools/build.sh
BUILD_EXIT=0
==> build/ironkeeper links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1
    and references no libblkid writing interface
```

Artefact identity:

| property | value |
| --- | --- |
| source identity | `69e7aed89edf0005f0e225327013dcee0fbc353b` |
| SHA-256 | `692efdf9a35fdd0a8b44bbf0d055895b0eb2836fe024725050235077533e5a6f` |
| GNU build id | `667581d2aee777a3a84525cdf7c4ed1859a37224` |
| build variant | `production` (`ironkeeper version --json`) |
| native linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces | none referenced (`nm -D --undefined-only` check in the recipe) |
| test seams | none: `strings -a` finds zero occurrences of `IRONKEEPER_TEST_TOOL_DIR` or `ironkeeperTestSeams` |
| size | 3 639 992 bytes |

The digest of the staged copy and of the build output are identical
(`692efdf9…` in both), so the staged file is the built file, not a rebuild.

## 5. Staging, and what was not done

Staged at `/var/lib/ironkeeper/staging/continuation-02-69e7aed/` with a
`STAMP` file recording the subject commit, digest, build id, variant, linkage
and the absence of test seams. **Not deployed:** the staged directory is not
referenced by any unit, no unit file was written, changed, started or stopped,
and `/usr/local/bin/ironkeeper` — the incumbent production executable — is
unchanged at
`aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`.

Historical conservation re-observed after staging, identical to
`07-w3-qualification.md` §5:

```
09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a  …/job-20261213T153619Z-0001/terminal.json
0f8726f95026e2324b3e7366340dbb122cda23298564523ed5dc51f0aab9bdf9  …/job-20260101T000000Z-9001/job.json
```

The fixture control plane (`ironkeeper-fixture.service`) remains active; the
failed `ironkeeper-job-*` units of the earlier durability campaign were left
exactly as they were found.

## 6. What remains, and who must decide it

Nothing in this continuation authorises a physical operation. The next step
is an operator decision: authorise one `sas_diagnostics` job for
`naa.5000c50059ad07db` / `6XS362L10000B2399EB6` / `IBM-ESXS ST9900805SS`
inside a stated maintenance window, including explicit wake authorisation,
after a fresh identity and registration reconciliation. Until that
authorisation exists, the operation remains unexecuted and the medium's
diagnostic state is unknown rather than good.

