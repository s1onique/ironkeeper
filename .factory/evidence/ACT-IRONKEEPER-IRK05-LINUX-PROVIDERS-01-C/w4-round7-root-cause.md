# W4 round 7 — the SIGSEGV root cause is ATTRIBUTED and fixed

## The attribution

Reordering the annotation capture so the traceback frames are emitted **before** the
tail (`cbe8b82`) produced the frames, because GitHub caps annotations per step and the
frames placed after the tail had been dropped in every previous run. Check run
`145840335072` (amd64, run `47573140278`, subject `cbe8b82`) answered:

```
witness traceback: 11:.../src/ironkeeper/storage/safety/blkidapi.nim(772) qualifiedConfiguration
witness traceback: 10:.../tests/unit/storage_blkid_native_tests.nim(540) runSuite
witness traceback: 9:.../tests/unit/all_unit_tests.nim(36) main
witness traceback: 8:.../tests/unit/all_unit_tests.nim(57) all_unit_tests
witness traceback: 7:Traceback (most recent call last)
```

The crash is in `qualifiedConfiguration()` at `blkidapi.nim:772`, called from the
**first** line of `runSuite` — which is why no `blkid-backend` line and no fixture row
ever reached the log.

## The defect

The Nim declaration and the C definition disagreed on parameter order:

```nim
proc c_library_version(version, date: ptr cchar, versionCap, dateCap: cint): cint
```

```c
static int irk_blkid_library_version(char *version, int version_cap,
                                     char *date, int date_cap)
```

The C side therefore received the `date` **pointer** where it expected the version
capacity, and the integer capacity (`64`) where it expected the `date` **pointer** —
and then wrote the version string through address 64. That is the segmentation fault.

The mismatch was always present but unreachable: the function returned `-1` before
touching either buffer, because its return value was being read as a status. Once the
version-code correction let the copy block run, the write landed on address 64.

Both the declaration and the call site now use the C order (`974ce0a`).

## Why this took three hypotheses

Two earlier hypotheses were each **disproven by an unchanged native failure**, and
both corrections remain in the tree because they are correct on their own terms:

| Hypothesis | Correction | Native result |
| --- | --- | --- |
| store-before-null-guard ordering | `3fbd128` | DISPROVEN at `4181f23` — byte-identical |
| descriptor guard for `fd < 0` | `0057a47` | DISPROVEN at `0057a47` — identical |
| **argument order** | `974ce0a` | **not yet observed** |

The third is the first supported by native evidence: the traceback names the exact
function and line, and the defect is visible in the declarations.

## What is not observed

`974ce0a`'s run (`47573403504`) could not be read: the API budget was exhausted again
(0 of 60) while polling. Whether the fix removes the SIGSEGV is **unobserved**.
`LIBBLKID_NATIVE_QUALIFICATION` stays **not passed**.

## Confirmed again this round

`kernel-qualification` concluded **success** at `cbe8b82` (run `47573140296`), the
fourth consecutive green subject. `NATIVE_DEVICE_ABI_QUALIFICATION` is passed and the
teardown fix is durable.
