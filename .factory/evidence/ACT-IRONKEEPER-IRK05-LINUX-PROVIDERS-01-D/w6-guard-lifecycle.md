# W6 — The native guarded capability lifecycle

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## The gap, established by reading the production source

The kernel device-handle ABI qualification is accepted at its earlier tested
subject. It is **not** the guarded lifecycle qualification, and the two were
being confused.

```
$ grep -n 'acquireGuard\|runGuarded\|GuardContext' tests/unit/storage_devicehandle_tests.nim
(no output)

$ grep -rln 'acquireGuard' tests/
tests/unit/storage_ownership_tests.nim
```

So:

* the **native** witness never exercised the guard at all — it qualified the
  descriptor ABI: that the descriptor names the device the kernel says it
  names, at the right widths, with the right geometry;
* the **guard lifecycle** was witnessed exclusively over synthetic **seam**
  observations — a synthetic sysfs graph, a synthetic mount table, a
  synthetic procfs tree — never against a real block device.

The guard lifecycle is the claim that matters for an intrusive operation: that
the *real* boundary grants a capability over a *verified* descriptor, that one
authorised consumer runs under it, and that everything the capability owns is
released afterwards.

## The witness

`tests/unit/storage_devicehandle_tests.nim` gained
`nativeGuardLifecycleWitnesses`, which runs in the **native** half of the
suite, over the **invocation-owned** fixture of the qualification — the loop
device the job allocated, never a pre-existing runner disk.

It drives the **real** guard boundary: `acquireGuard`, `runGuarded`,
`isAuthorized`, `heldReservation`.

The guard reads the **real** roots of the host, so the pass observes the
fixture in the host's own sysfs, procfs and udev data. **There is no seam
observation in this witness**, and no seam can fabricate a grant.

The rows:

| Row | What it establishes |
| --- | --- |
| the fixture is a real block device | `S_ISBLK` of the node the job allocated |
| actual eligible acquisition | `acquireGuard` granted a capability over the **verified** descriptor |
| successful admission reservation | `heldReservation` is true for the granted capability |
| verified native descriptor identity | the consumer reads `identityOfDescriptor` on the handle it receives and compares the capacity and the disk sequence with the **kernel's own** statement of them |
| one authorised no-op consumer invocation | the consumer ran exactly once |
| revocation on normal completion | the capability is not reusable, `isAuthorized` becomes false, the reservation is released |
| revocation on consumer failure | the failing consumer ran once, the capability is revoked, the reservation is released |
| revocation on consumer exception | the exception reaches the caller, the capability is revoked, the reservation is released |
| refusal of repeated entry | the second entry ran no consumer |
| invocation-owned cleanup | no descriptor of the fixture is left open |

The three tiers the ACT asks to distinguish are distinguished **in the code
and in the witness**:

* **native kernel qualification** — the ABI rows in the same native half;
* **production orchestration over controlled inputs** — the seam rows in
  `storage_ownership_tests.nim`;
* **real-provider end-to-end** — this witness, over an invocation-owned
  device, through the real boundary.

## The two prerequisites the fixture had to satisfy

Both were found by reading the production source, and both are CI-workflow
changes rather than production changes.

### 1. The subject needs an authoritative persistent identity

The guard refuses a subject whose identity confidence is not authoritative:

```nim
# guard.nim
if report.identityConfidence != "authoritative":
  result.failures.add phrase & " reported the identity confidence " & ...
```

and the reconciliation grants authoritative confidence only for a **usable
world-wide name** in the logical-unit namespace or a namespace identifier:

```nim
# identity.nim
if id.namespace == inNamespace and id.kind in {ikNguid, ikEui64, ikNvmeUuid}:
  authoritative = true
elif id.namespace == inLogicalUnit and id.kind == ikScsiWwn and
     isUsableWwn(id.value):
  authoritative = true
```

A **loop device carries no world-wide name**, so on its own the fixture can
never satisfy that requirement. The workflow now publishes one: a new step,
*Publish the persistent identity of the fixture*, writes the udev record the
project's own accepted source of the persistent identity reads:

```
/run/udev/data/b<major>:<minor>
```

with `ID_WWN` naming a sixteen-hexadecimal-digit world-wide name derived from
the fixture's **own device number**, so the name is unique to this invocation
and cannot collide with a real device of the runner.

This is **data, not hardware**: nothing is written to the medium and no
device is modified. The name is synthetic and the workflow says so —
`fixture_identity_note: the name is synthetic and names the fixture, not
hardware` — so a reader of the evidence can tell it from a hardware
world-wide name.

### 2. The witness must link the residual-signature backend

The guard also refuses a subject whose residual metadata was never probed:

```nim
# guard.nim
let signature = resultFor(report.providers, pvResidualSignature)
if signature.outcome == poUnavailable:
  result.failures.add "the residual metadata of the device has not been probed: " & ...
```

The kernel workflow built its witness **without** libblkid, so the backend
was unavailable, the obligation was uncovered, and the guard would have
refused the acquisition — and the refusal would have looked like a property
of the guard rather than of the build.

The workflow now installs `libblkid-dev` and builds the witness with the same
flags the `libblkid-qualification` job in `ci.yml` uses:

```
-d:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread
--passL:-pthread --passL:-lblkid
```

## The refusal is witnessed, not worked around

The ACT says plainly that *an unsuccessful acquisition is not a substitute for
successful capability lifecycle qualification*. The witness applies that rule
to itself: if the guard refuses, the witness says so **by name** and fails
under mandatory mode.

```
ok   the guarded lifecycle over the fixture was refused: <the guard's own reasons>
```

and

```
ok   mandatory guarded-lifecycle qualification needs a subject with an
     authoritative persistent identity
```

The eligibility evaluator was **not** weakened, and the guard was **not**
given a seam that could fabricate a grant.

## The local result

```
ok   storage-devicehandle (47 checks, 1 ms)
ok   storage-ownership (454 checks, 908 ms)
ok   unit-suites
exit 0
```

On this host — macOS, no Linux fixture — the native half reports
not-executed, exactly as the existing ABI half does. Under
`IRONKEEPER_KERNEL_QUALIFICATION=mandatory` the suite fails, which is the
pre-existing mandatory gate and is unchanged.

`nim check` on the witness file is clean, and the workflow YAML parses.

## What is not claimed

* **The native run itself is pending.** The guarded lifecycle over an
  invocation-owned device has not yet been executed on the authorised Linux
  runner; the witness and the fixture it needs are in place, and the run
  belongs to the final qualification item.
* **No physical surface read, device self-test or metadata mutation** was
  performed or is authorised. The witness performs no read of the medium
  beyond what the guard's own qualification performs, and it is the guard
  that decides what is read.
* The persistent identity the fixture carries is **synthetic**. It establishes
  that the lifecycle works over a real device through the real boundary; it
  is not evidence about any hardware.

