# W2 — the operational witness safety boundary

Raw evidence: `w2-harness-run.log` (this session's campaign run: 23 checks,
3 failed, all three failures on the positive path), `w2-terminal-receipt.json`
(the preserved predecessor refusal).

## A06 — the production maintenance authority is never modified

`tests/operational/w2_witness.py` no longer names `/etc/ironkeeper` as a write
target. It reads that document **only** to record its digest, and it writes its
own authority under a root the invocation owns.

The enabler is a test-build-only location seam, compiled out of production:

* `maintenance.scopeRoot()` answers `"/"` in a production build and the root
  named by `IRONKEEPER_TEST_AUTHORITY_ROOT` only when compiled with
  `ironkeeperTestSeams`;
* `operations.authorityDirectory()` answers `"/etc/ironkeeper"` in production
  and `<root>/etc/ironkeeper` under the seam;
* `worker.nim` builds its `MaintenanceSource` from `scopeRoot()`.

Production resolution is unchanged: `nim check` of `src/ironkeeper.nim`
**without** the seam compiles clean, and the constant `AuthorityRoot` still
holds `/etc/ironkeeper`.

Execution evidence from this session's run:

```text
production authority /etc/ironkeeper/maintenance-scope.json sha256 868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781
PASS the campaign authority is not the production document :: /var/lib/irk-w2-inv/inv-20261214T022646Z/authority-root/etc/ironkeeper/maintenance-scope.json
PASS the production authority is unchanged before the campaign :: 868c96cb...
PASS the production authority is unchanged during the campaign :: 868c96cb...
PASS the production authority is unchanged after the campaign :: 868c96cb...
```

The digest is observed **before, during and after** the campaign, which is what
the requirement asks for: a single matching final digest would not distinguish
"never written" from "written and restored". The harness has no restore step
because it has no write.

## A07 — invocation-owned fixture custody

`tests/operational/w2_witness.py` now:

* derives its root from the invocation (`/var/lib/irk-w2-inv/inv-<UTC>`),
  creates it with `os.makedirs(W)` (**exclusive**: an existing root raises and is
  never reused), and never recursively deletes a state root (`shutil.rmtree`
  and the `ignore_errors` sweep are gone);
* creates its fixture image inside that root with `open(..., "xb")`, so the
  image cannot be an existing file;
* registers the image itself and **verifies** that the loop is backed by it
  (`losetup --output BACK-FILE`) before the device is used, refusing and
  detaching if it is not;
* detaches through `detach_owned_loop`, which re-verifies the backing file and
  refuses to detach a loop it does not own (so a borrowed fixture is never
  detached);
* no longer accepts an externally supplied device selector: the `W2_SUBJECT`
  override, which let a caller name any `/sys/block` device, is removed.

Execution evidence:

## A10 — the refusal receipt is versioned and internally consistent

The preserved predecessor receipt (`w2-terminal-receipt.json`) carried
`schema_version = 0`, a thirteen-question plan, an all-zero `assessment`, and a
`stop` of `gsAuthorised`. Those fields were the **zero-value report** serialised
by `toJson(execution.report)` for an operation that was refused before a single
question was asked: the document claimed a completed diagnostic with no findings
when nothing had been observed at all.

`service/diagnostic_receipt.diagnosticReceipt` now publishes, for an execution
that asked no question and did not complete, a **versioned** refusal-shaped
document:

* top-level `schema_version = 1`;
* the requested identity only (`operation`, `job_id`), with the observed
  subject/registration/campaign omitted rather than filled with requested
  values;
* `execution.questions_asked = 0`, `execution.planned_questions` = the intended
  roster length, `execution.state` from `executionStateOf` (the incumbent rule),
  `execution.stop` from the guard decision actually taken, and
  `execution.roster_exhausted = false`;
* the admission reasons and the provider rows the boundary observed;
* **no** `observations`, `assessment`, `capabilities` or `completeness`, because
  none were established.

`classifyReceipt` remains the only execution classifier; the receipt states
facts and the classifier decides the disposition.

Regression: nine checks were added to `service_diagnostic_tests`
(`lifecycleWitnesses`): versioned document, no report observations, no report
assessment, no report capabilities, planned roster stated, zero commands issued,
the guard decision stated as taken, state `refused`, and classification as a
refusal by the incumbent. The focused suite passes (plan 7, guard 16, boundary
11, executor 7, composition 29, lifecycle 43, capability 16, receipt 18,
dispatch 19).

**Limitation, stated rather than glossed:** non-vacuity was **not** demonstrated.
A negated build (the new condition replaced by `if false:`) reported the same
43 lifecycle checks, so the probe was inconclusive rather than a witness. The
checks are therefore pinned but their discriminating power is unproven.

## A11 — compiler provenance reconciled

| Where | Compiler |
|---|---|
| laboratory host `/root/nim-2.2.4` (the only toolchain present) | Nim 2.2.4, Linux amd64, built 2025-04-22 |
| this workspace | Nim 2.2.4, MacOSX arm64, built 2025-04-22 |
| repository CI pin (`ci.yml`, `install_nim_toolchain.sh`, `verify_nim_toolchain.sh`) | 2.4.2 |
| `ironkeeper.nimble` minimum | 2.2.10 |
| build recipe | `--mm:orc` |

Upstream `nim-lang/Nim` issue **#26247**, *"Closure environment is moved
(`=wasMoved`) while still live: SIGSEGV on a later read"*, was consulted
directly. It reports exactly the generated pattern observed in the crash: under
`--mm:arc`/`--mm:orc` a proc whose closure environment is captured by closures
created in each branch emits `nimMarkCyclic(:env)` followed by `=wasMoved(:env)`
although the environment is read again later, and the later read dereferences
the nil'd environment. The issue states the crash reproduces on 2.2.12 and on
2.3.1-devel under ARC/ORC and **not** under `--mm:refc`, and that it was fixed
by commit `6ee10ca` (with backports). That matches the observed
`eqwasMoved(&:colonenv_1)` followed by the nil read in `identityOf`, so the
observed generated-C behaviour is explained by the upstream defect rather than
by a defect in the receipt constructor.

Nim **2.2.14 is not present** in the isolated build environment, so the focused
crash witness could not be re-run with it; no global compiler upgrade was
performed. The explicit-argument workaround in `worker.nim` is **retained
regardless of version**, because it removes the nested closure that captured the
identity and therefore removes the trigger rather than relying on a fixed
compiler.

## The two remaining transport conditions — NOT established

The test-build fixture transport was hardened in `service/diagnostic_executor`:

* a malformed or oversize hexadecimal literal is **refused**
  (`fixtureBytes` returns a decoding verdict, not an empty answer), so a broken
  witness can never be read as a medium that returned nothing;
* a journal publication failure now **fails the command** instead of being
  silently discarded, because a command whose own record of issue was lost
  cannot be counted;
* the fixture delay is bounded (`MaxFixtureResponseDelayMs = 5000`) and the
  response literal is bounded (`MaxFixtureResponseBytes = 65536`).

Both the test-seam and the production builds compile and the focused suite
passes with these changes.

**However, the two acceptance conditions themselves are not established.** They
require the synthetic transport to be driven through the real admission and
executor, and that cannot happen in this environment:

```text
FAIL the diagnostic submission is accepted over the control socket ::
  {"code": 1002, "message": "the submission was refused",
   "data": "no physical device matches 7:8"}
```

`inventory.findDevice` resolves a selector only against the **observed
inventory**, and the service has no fixture-subject seam: `--fixture-authority`
is accepted by `attest run` and `media qualify` only, and
`IRONKEEPER_FIXTURE_AUTHORITY` is read by the **worker** only. An
invocation-owned loop is therefore not a submission candidate at all, so no job
reaches the guard, the executor or the transport. Without that, there is no
negative witness that malformed or missing fixture authority cannot reach the
physical transport, and none that malformed fixture data fails closed.

The three failures in the campaign run are exactly this: acceptance over the
control socket, the fixture-controlled active submission, and the restart
conservation that depends on them. The other twenty checks pass, including all
four authority-isolation observations.

