# W1 — Stale `daemon` integration expectation corrected (F02)

## Scope of the change — one hunk, one file

`git diff tests/integration/cli_tests.nim` contains exactly one hunk, inside the
obsolete-`daemon` block. No other file was touched: `tools/` (gate scripts, test
selection, failure handling, mandatory-step definitions) is unchanged, and the
production message in `src/ironkeeper/cli/app.nim` is unchanged.

```text
src/ironkeeper/cli/app.nim          dd9ce628e3bbbb039637bb06488925562a851572cf952a9a51b09a9f03dd214b
```

`app.nim` is byte-identical before and after the witness: the obsolete
production message was **not** restored to satisfy the old assertion.

## The incumbent contract, observed directly

```text
$ ./build/ironkeeper daemon
error: there is no `daemon` command; the persistent service is `ironkeeper serve --config <path>`
error code: unsupported_operation
exit=8
```

Exit `8` is the incumbent unsupported-operation status (`app.nim` exit-code
table: `8   unsupported operation`), produced by
`raise newIrkError(EUnsupportedOperation, …)`. stdout is empty, so the obsolete
command starts no daemon.

## The five assertions, preserved or strengthened

| # | Requirement | Assertion in `cli_tests.nim` |
|---|---|---|
| 1 | obsolete `daemon` is refused | `checkEq("the obsolete daemon command exits with the unsupported-operation status", r.exitCode, 8)` |
| 2 | exit status is the incumbent unsupported-operation status | the same `checkEq … 8` |
| 3 | diagnostics explain the command no longer exists | `checkContains(… "there is no \`daemon\` command")` |
| 4 | diagnostics identify the supported interface | `checkContains(… "ironkeeper serve --config <path>")` |
| 5 | the obsolete command starts no daemon | `checkEq(… r.stdoutText, "")` |

Strengthened beyond the stale form: the block added
`checkNotContains("the refusal does not use the removed production message",
r.stderrText, "is not implemented")`, which forbids regression to the removed
message, and the assertions are now message-specific rather than
substring-permissive.

## Focused integration run — green (Linux amd64, pinned Nim 2.4.2)

```text
ok   integration (105 checks, 295 ms)
ok   storage-integration (179 checks, 1643 ms)
ok   storage-profiles (101 checks, 1530 ms)
ok   integration-suites
restored_integration_exit=0
```

## Non-vacuity: the corrected expectation distinguishes the two contracts

With the **removed** production message temporarily restored in `app.nim`
(`"the daemon is not implemented"`, digest
`d7390c80ea8e8a8d4d69b2ac5d3334b370042d7b213f12a987839de50dfb0bb1`), the same
suite produces:

```text
error: the daemon is not implemented
exit=8
FAIL integration (3 of 105 checks failed)
  - T: the refusal reports that the daemon command no longer exists: expected to find there is no `daemon` command in error: the daemon is not implemented
  - T: the refusal names the supported service interface: expected to find ironkeeper serve --config <path> in error: the daemon is not implemented
  - T: the refusal does not use the removed production message: expected not to find is not implemented in error: the daemon is not implemented
FAIL integration-suites (1 suite(s) failed)
reversed_integration_exit=1
```

The exit status is `8` in **both** contracts, which is precisely why the stale
expectation (exit status + `"not implemented"`) could not distinguish them and
why the message assertions had to be corrected. The accepted implementation was
then restored (`dd9ce628…`) and the suite returned to green.

## Why the predecessor baseline showed two extra failures

`w4-baseline-integration.log` records three suite failures at the entry
baseline; only the first is substantive:

```text
FAIL integration (1 of 102 checks failed)
  - T: the daemon says it is not implemented: … there is no `daemon` command; …
FAIL storage-integration (1 of 1 checks failed)
  - T: expected the binary under test exists (/root/irk-base-src/build/ironkeeper-testing)
FAIL storage-profiles (1 of 1 checks failed)
  - T: expected the binary under test exists (/root/irk-base-src/build/ironkeeper-testing)
```

The two `storage-*` entries are not product failures: that ad-hoc baseline build
never produced the test-enabled `build/ironkeeper-testing`, so those suites
stopped at their own precondition. `tools/build.sh` does produce it, and with it
present host both suites pass (179 and 101 checks above). The single substantive
integration failure at entry was the stale `daemon` expectation, now corrected.

Note for future runs: `storage_cli_tests.binaryPath()` reads `IRONKEEPER_BIN`
first and needs the **test-enabled** binary, so exporting `IRONKEEPER_BIN` to the
production artefact makes those suites fail spuriously. The gate invokes the
suite without that variable.
