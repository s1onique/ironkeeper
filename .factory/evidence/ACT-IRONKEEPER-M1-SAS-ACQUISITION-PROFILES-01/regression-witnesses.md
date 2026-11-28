# The regression witnesses

The witnesses exercise the **compiled CLI** and the **evidence export**
of the production build. They use the repository fixture in
`tests/fixtures/storage/` and the controlled backend executables in
`tests/fixtures/storage/tools/`.

* the compiled-CLI witnesses are in
  `tests/integration/storage_profiles_tests.nim`;
* the normalisation witnesses are in
  `tests/unit/storage_profiles_tests.nim`.

## The scenarios

| Scenario | Expected | Witness |
|---|---|---|
| core SMART exit 0 | complete core acquisition | `the core scope of a healthy device is complete` |
| core SMART health-only nonzero status | complete if the mandatory evidence was obtained | `the core scope of the device is complete` (the fixture device with the failing-status bit) |
| core SMART acquisition failure | incomplete core acquisition | `a complete failing-health response is a complete acquisition` and the acquisition-failure witness of the unit suite |
| core succeeds, extended fails | core retained, extended incomplete | `the core scope is complete`, `the failing extended scope is partial` |
| core-only requested | no extended command executed | `a core-only request runs exactly one command`, `the core command does not ask for the background log` |
| a requested extended group succeeds | its observations and evidence retained | `the background scope is complete`, `the background scan result is observed` |
| extended capability explicitly unsupported | unsupported, never a fabricated success | `the unsupported scope is unsupported`, `the unsupported scope is never a fabricated success` |
| extended exit 4 with an unknown cause | partial or failed, not assumed unsupported | `the failing extended scope is partial`, `the failing extended scope is not reported as unsupported` |
| identity contradiction during an extended group | attribution refused, continuation stops | `the attribution of a contradicted extended scope is refused`, `the extended scope that was not run is not invoked` |
| an unresolved backend process | subsequent commands suppressed | the fault-injection gate of the execution boundary, unchanged |
| multiple acquisition groups | no evidence artefact overwrite | `the extended scope does not overwrite the core evidence`, `the core scope does not overwrite the extended evidence` |
| a non-medium count of zero | observed zero | `the non-medium error count is an observed zero` |
| an absent non-medium count | unavailable | `a non-medium error count that the tool did not report is unavailable` |
| a contradictory non-medium count | explicit conflict | `two sources that disagree are a conflict` |
| an extended scope that observed nothing | partial, never a vacuous complete coverage | `an extended scope that observed nothing is partial` |
| the existing ATA and NVMe behaviour | preserved | `the core profile of an ATA device keeps its behaviour`, and the unchanged storage suites |

## The live pattern

The live pattern of the operator - a core acquisition that succeeds next
to an extended acquisition that fails with the exit status 4 - is
reproduced by the fixture device `sdx`: its core invocation succeeds and
its three extended invocations exit with the status 4. The witness
`the failing extended scope is partial` pins that pattern down.

## The suites

```text
ok   storage-profiles (43 checks, 0 ms)
ok   storage-profiles (46 checks, 883 ms)
```

The unit suite covers the profiles, the extraction and the exit-bit
classification; the compiled-CLI suite covers the scopes, the
observations, the attribution, the continuation and the evidence.
