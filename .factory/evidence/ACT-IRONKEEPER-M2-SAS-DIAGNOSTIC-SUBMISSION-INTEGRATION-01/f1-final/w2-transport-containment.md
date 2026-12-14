# W2 — Synthetic transport containment: A08/A09 closed (F03, F04, F05)

## The invariant

**A worker operating in synthetic diagnostic fixture mode has no execution path
to native SG_IO.**

It is established structurally, not by convention. In
`src/ironkeeper/service/diagnostic_executor.nim`:

* `deviceTransport` chooses the transport **once**. When
  `syntheticFixtureModeActive()` is true it `return`s `fixtureTransport(...)`
  before the native closure is ever constructed, so there is no fall-through
  edge from fixture mode to `execute(fd, …)`.
* `syntheticFixtureModeActive()` is `when defined(ironkeeperTestSeams)`-gated and
  in a production build is the constant `false`, so the fixture construction is
  not even present in the production artefact.
* Every fixture defect is returned as `fixtureRefusal(...)` /
  `refusedResponse(...)` — a refusal that reaches no descriptor — and never as a
  fallback selection of the physical transport.

## Enforcement points (all present in the production source)

| Requirement | Enforcement |
|---|---|
| canonical containment under the trusted state root | `canonicalFixturePath` (`realpath`) + `withinStateRoot`, applied to the document, the optional `backing` binding and the journal directory |
| symlink escape / unsafe path rejection | the document is canonicalised before containment, so a symlink resolving outside the root fails `withinStateRoot` |
| exact fixture subject and registration binding | `context.subject == subject and context.registration == registration`; mismatch refuses at command time |
| invocation-owned loop/backing-file identity | optional `backing` must be a non-empty string that canonicalises inside the same root |
| required and writable journal | `FixtureJournalEnv` must be set, contained, and `writablePath` (read-only observation, no create/truncate) |
| bounded document and response sizes | `MaxFixtureDocumentBytes = 1024*1024`, `MaxFixtureResponseBytes = 65536` |
| strict hexadecimal decoding | `fixtureBytes` rejects odd length, over-bound length and any `parseHexInt` `ValueError` |
| response ≤ validated command allocation | `data.len > built.transferLength` refuses |
| actual enforcement of the configured maximum delay | `MaxFixtureDelayMs = 5000`; a delay above it refuses, and an accepted delay is enforced with `sleep(delayMs)` |
| no success when evidence publication fails | if the journal append raises, the command is refused with "could not be published" rather than answered |

The incumbent closed command validator is untouched: the witness drives
`planQuestions()`' `built` command and `transferLength`, which the same closed
validator produced.

## Witnesses — 9 required negatives, each naming its boundary

`tests/unit/service_diagnostic_tests.nim`, `transportContainmentWitnesses()`
drives the **production transport selection**
(`selectDeviceTransportForWitness` → `deviceTransport`) and then the transport it
returns.

| # | Case | Expected detail boundary |
|---|---|---|
| — | positive control | well-formed fixture answers `sooCompleted`; journal holds the issued command |
| 1 | missing fixture configuration | `no document` |
| 2 | wrong fixture subject | `not authorised for subject` |
| 3 | wrong registration | `not authorised for subject` |
| 4 | path escape (symlink out of root) | `outside the worker state root` |
| 5 | malformed response document | `incomplete` |
| 6 | malformed hexadecimal literal | `not hexadecimal data` |
| 7 | oversized response | `exceeds the validated command allocation` |
| 8 | excessive delay (`6000` ms) | `delay exceeds the transport bound` |
| 9 | missing journal | `no command journal` |
| 9b | unwritable journal | `journal is not writable` |
| + | publication failure at command time | `could not be published` |

Every negative asserts **two** things: the refusal outcome/detail *and*
`nativeTransportEntriesObserved() == 0`. The forbidden boundary is therefore
observed directly — the native SG_IO closure increments a probe when it is
entered — rather than inferred from a missing journal.

Result on Linux amd64, pinned Nim 2.4.2:

```text
ok   service-diagnostic/transport (38 checks, 1 ms)
ok   service-diagnostic-submission (27 checks, 3231 ms)
UNIT_EXIT=0
```

## Non-vacuity — two reversals of the implementation, not of the test

**Reversal A — fixture-to-native fallback reintroduced.** The fixture-transport
selection was disabled (`if false and syntheticFixtureModeActive(): …`), so
synthetic mode falls through to the native closure:

```text
FAIL service-diagnostic/transport (36 of 38 checks failed)
FAIL unit-suites (1 suite(s) failed)
transport_suite_exit=1
```

36 of 38 checks fail, i.e. the probe fires and the containment assertions bite.
Without the containment branch the witness is not satisfied.

**Reversal B — invalid-response handling made permissive.** The `ValueError`
branch of `fixtureBytes` was changed to accept garbage (`decoded.add byte(0)`):

```text
FAIL service-diagnostic/transport (2 of 38 checks failed)
transport_suite_exit=1
```

Exactly the two malformed-literal assertions fail.

**Restored:**

```text
ok   service-diagnostic/transport (38 checks, 1 ms)
transport_suite_exit=0
```

## Test-specific behaviour is compiled out of production

Artefact scan (`grep -c -a` over the built binaries):

```text
                     build/ironkeeper   build/ironkeeper-testing
IRONKEEPER_TEST_DIAGNOSTIC_TRANSPORT      0                    2
IRONKEEPER_TEST_DIAGNOSTIC_JOURNAL        0                    -
IRONKEEPER_FIXTURE_AUTHORITY              0                    3
ironkeeperTestSeams                       0                    -
ironkeeperTesting                         0                    -
IRONKEEPER_TEST_TOOL_DIR                  0                    -
```

The production artefact contains none of the seams; the test-enabled artefact
contains them, which is the control proving the scan can see them.
