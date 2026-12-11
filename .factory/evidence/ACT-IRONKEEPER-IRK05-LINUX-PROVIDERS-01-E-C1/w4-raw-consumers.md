# W4 — the exact-descriptor exclusion in the real collection path

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1.

## The defect at `802e546`

The raw-consumer provider knew how to exclude an **exact descriptor**
(`ownedDescriptors` keyed by `pid:deviceKey:descriptor`), and its own witnesses
proved it. But the production collection called it as

```nim
rawconsumers.ownedDescriptors(@[request.subjectKey])
```

with no descriptor numbers and no owning process, which returns an **empty**
exclusion set. The production pass therefore excluded **nothing** - not even
the descriptor the guard itself had just verified - so the composition, not the
helper, was unqualified. A test that drives `observeRawConsumers` directly
proves the helper agrees with itself; it does not prove the pass uses it.

## What changed

* `rawconsumers.OwnedDescriptor` names one descriptor this invocation opened:
  `pid`, `deviceKey`, `descriptor`. `ownedDescriptorOf(deviceKey, fd, pid)` and
  `ownedDescriptorKeys(items)` produce the exact-exclusion set; an entry with
  any empty part is skipped, which excludes nothing.
* `collectSubjectOwnership(request, ownedDescriptorsNamed = @[])` and
  `observePass(..., ownedDescriptorsNamed = @[])` **thread** the identities into
  the raw-consumer section. The default is empty, so an ordinary CLI collection
  excludes nothing - the fail-closed direction.
* The identities are **not** taken from `CollectionRequest`. A caller that could
  name arbitrary descriptors could hide a real consumer. They are supplied by
  the code that owns the descriptor:
  * the guard's post-acquisition revalidation passes
    `ownedDescriptorOf(context.subject, handle.fd)` - the handle it verified;
  * the guard's consumer-entry collection passes
    `ownedDescriptorOf(capability.subject, capability.handle.fd)`.
* The initial evaluation, which runs **before** any descriptor is opened,
  passes nothing: a descriptor that does not exist yet cannot be excluded.

## The witness (production path)

`tests/unit/storage_ownership_tests.nim`, witness (11). A procfs fixture holds
process `700` with two descriptors on `8:16`: `7` (the invocation-owned one)
and `9` (unrelated). The **production collector** runs, not the helper.

| Assertion | Result |
| --- | --- |
| `the invocation-owned verified descriptor is excluded by the pass` | descriptor 7 is not a blocker |
| `an unrelated descriptor for the same device remains a blocker` | descriptor 9 blocks |
| `a pass that names no owned descriptor reports the verified one too` | fail-closed: 7 blocks when nothing is named |
| `a pass that names no owned descriptor reports the unrelated one` | 9 blocks |
| `an unknown descriptor identity excludes nothing` | `(8:16, fd 42)` excludes nothing |

The incomplete-enumeration fail-closed behaviour stays witnessed against the
observation helper (an unenumerable procfs root yields `poUnavailable` and a
coverage entry, never a complete answer) rather than through the composed pass,
because this suite's seam supplies the pass's observation environment. The
composed-pass assertion that would have duplicated it was removed rather than
kept as a check that cannot fail.

## Results

```
ok   storage-ownership (497 checks, 886 ms)     # was 492 after W3, 462 at 802e546
ok   storage-devicehandle (78 checks)
ok   unit-suites
```

## Non-vacuity (targeted)

In a disposable copy, only the wiring was changed - the pass ignores the
supplied identities:

```nim
let owned = initTable[string, bool]()   # mutation
```

```
FAIL storage-ownership (1 of 497 checks failed)
  - T: expected the invocation-owned verified descriptor is excluded by the pass
FAIL unit-suites (1 suite(s) failed)
```

Restoring the wiring makes the suite green. The witness discriminates the
composition, not the helper.

## Qualification restrictions

* macOS arm64 workstation only; procfs is an invocation-owned fixture and the
  native `/proc` end remains pending on native Linux.
* Unknown descriptor ownership and an enumeration that did not run remain
  fail-closed: nothing is excluded unless the exact identity is supplied.
