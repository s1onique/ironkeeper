# The witnesses of the corrections

The witnesses exercise the **production** modules. They never
reimplement the logic they test.

## The native ABI

| witness | where |
|---|---|
| an ordinary directory opens successfully | `tests/unit/storage_native_tests.nim` |
| a regular file is refused by the directory-only operation | the same |
| a symbolic link is refused under the no-follow policy | the same |
| the returned descriptor identifies a directory | the same |
| close-on-exec is established | the same |

## The evidence authority

| witness | where |
|---|---|
| an unsafe parent permission is refused | `tests/unit/storage_native_tests.nim` |
| an invalid artefact name is refused and nothing escapes | the same |
| the parent is replaced after the acquisition of its descriptor | the same |
| the invocation directory is replaced between its creation and its acquisition | the same |
| an existing manifest destination is preserved | the same |
| an unexpected symbolic link is refused | the same |
| an invalid manifest produces no published manifest anywhere | the same |

The replacement witnesses replace the pathname at the **intended
execution boundary**, through the compile-time test seams of the
evidence module. The predecessor's witness created two directories and
performed no replacement; that defect is gone.

## The identity wire formats

The compiled-CLI suite witnesses the actual shapes:

| witness | where |
|---|---|
| a matching SAS logical unit identifier | `tests/integration/storage_cli_tests.nim` |
| a matching ATA world-wide name | the same |
| a contradicting ATA world-wide name refuses the attribution | the same |
| the capacity command never runs after an ATA contradiction | the same |
| the raw response is retained as unbound evidence | the same |
| a malformed ATA world-wide name refuses the attribution | the same |
| an unavailable ATA world-wide name is not a confirmation | the same |
| a contradicting SAS logical unit identifier | the same |
| a malformed SAS logical unit identifier | the same |
| an unavailable SAS logical unit identifier | the same |

## The separation of health and acquisition

| witness | where |
|---|---|
| a complete healthy response is a complete acquisition | both suites |
| a complete failing-health response is a complete acquisition | the same |
| a complete response with historical errors is complete | the same |
| a complete response with self-test error records is complete | the same |
| a mixed health and acquisition failure is incomplete | the same |
| a health-only status never manufactures a completeness | the same |

## The namespace ABI and the numeric authority

| witness | where |
|---|---|
| an EUI-64 of the Linux ABI is distinguished from an NGUID | `tests/unit/storage_native_tests.nim` |
| a UUID of the Linux ABI is classified | the same |
| the composite fallback of the kernel names no identifier | the same |
| a name of an unknown transport is never judged | the same |
| an extended SCSI name is not an ATA name | the same |
| a contradictory normalised observation makes the acquisition incomplete | the same |

## The bounded executor

| witness | where |
|---|---|
| a child that has not terminated exhausts the reap deadline | `tests/unit/storage_native_tests.nim` |
| a permanent wait error is reported | the same |
| an interrupted wait is answered by asking again | the same |
| the measurement of the bound is independent of the result | the same |
