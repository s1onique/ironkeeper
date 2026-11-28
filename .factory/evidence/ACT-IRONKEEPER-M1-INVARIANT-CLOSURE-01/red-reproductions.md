# Red reproductions

Every counterexample below was reproduced against the **production**
functions of the entry head `d7461238234e3e4e31afbf38c610e3e3153f2e20`.
The reproductions are the state that the corrections of `repairs.md`
change.

## W1 - the evidence export authority

### R1.1 - a mkdir failure for a non-collision reason caused an unbounded retry

`src/ironkeeper/storage/evidence.nim` at the entry head:

```nim
while directory.len == 0:
  var candidate = parent / uniqueDirectoryName()
  ...
  if createExclusiveDir(candidate):
    directory = candidate
```

`createExclusiveDir` returned `false` for **every** failure, and the loop
retried without a bound. A parent directory that permits the `stat` but
not the `mkdir` therefore made the export spin forever. The reproduction
is the permission-denied witness of the unit suite: at the entry head it
does not return at all.

### R1.2 - the parent or the invocation directory could redirect the writes

At the entry head the artefacts were written with
`posix.open(directory / a.name, ...)`, that is by **pathname**. The
parent was checked by comparing the device and inode numbers before and
after the export, which is a comparison of two pathnames and not an
authority over the directory: a replacement between the check and the
open was not detected, and a replacement of the *invocation* directory
was never detected at all.

### R1.3 - the manifest could precede the complete publication

At the entry head the manifest was written with the same exclusive
`writeExclusive` as the artefacts, directly under its final name. A
reader that observed the name between the creation and the end of the
write saw an **incomplete** manifest under the published name.

### R1.4 - an invalid manifest could be published

At the entry head `writeBundle` never validated the manifest it
published. The predecessor validated the *observation* document at the
CLI boundary, but the manifest itself was written unvalidated.

## W2 - the process execution deadline authority

### R2.1 - the launch handshake escaped the deadline

At the entry head the launch-status pipe was read with a **blocking**
`posix.read` before the deadline-controlled loop was entered. A child
that neither started nor reported an error kept the parent in that read
indefinitely.

### R2.2 - an unbounded wait remained on the final reap path

At the entry head:

```nim
if not reaped:
  discard kill(-pid, SIGKILL)
  let got = waitpid(pid, status, 0)
```

The blocking `waitpid` was the last statement of the function, and it was
unconditional. A `SIGKILL` is a request and not a guarantee, so this
path could block forever. The same blocking call was also on the
launch-failure path.

### R2.3 - a capture failure did not reach the authoritative outcome

`ExecResult.ioFailed` existed at the entry head, but nothing in
`collect.nim` consulted it: a failed capture produced a complete
acquisition.

### R2.4 - an exit status of 127 was distinguishable from a launch failure

This invariant **held** at the entry head and is preserved: the
launch-status pipe separates the two. The witness is kept.

## W3 - the single continuation authority

### R3.1 - a SMART identity contradiction did not stop the capacity command

At the entry head the contradiction between the tool-reported identity
and the selected identity set `attributionBound = false` and **not**
`changed = true`. The capacity command therefore still ran against a
device that the SMART response had just contradicted.

### R3.2 - only the serial number was reconciled

At the entry head `collect.nim` compared the tool-reported **serial
number** with the serial number of the selected device and nothing else.
A persistent identifier that contradicted the selected identity was not
detected at all, and a serial number that agreed was enough to keep the
attribution.

## W4 - the acquisition completeness authority

### R4.1 - an unfulfilled mandatory observation yielded a complete acquisition

At the entry head:

```nim
proc require*(result: var AcquisitionResult, name: string) =
  result.mandatory.add MandatoryObservation(name: name, obtained: false,
                                            reason: "")
```

The declaration of a requirement did not change the state, so:

```nim
var a = newAcquisitionResult()
a.require("mandatory.counter")
a.isComplete   # true - the acquisition claims complete coverage
```

### R4.2 - an explicit failure was not sticky

`obtained` overwrote the record of a missing mandatory observation and
restored the completeness. A failure that was recorded was therefore
erasable by a later observation.

### R4.3 - a nonzero exit of the capacity tool could still yield a complete acquisition

At the entry head `collectCapacity` inspected the outcome only for a
launch failure, a timeout and an output-limit violation. A **nonzero
exit** with a parseable JSON document produced a complete acquisition.

### R4.4 - a kernel/device capacity disagreement could yield a complete acquisition

At the entry head the disagreement was reported as a finding and as a
conflicting observation, but the acquisition stayed complete.

## W5 - the normalisation consumers and the identifier namespaces

### R5.1 - the SAS counters bypassed the companion consistency checks

`addNumber` in `smartnorm.nim` read the value directly and never
compared it with the `KEY_s` and `KEY_le` companions, while the other
readers (`addField`) used the companion-aware reader. A counter whose
companion disagreed was reported as observed telemetry.

### R5.2 - an invalid numeric string became observed numeric telemetry

`addNumber` accepted any string as a number, so a counter whose value
was `"twelve"` was published as the observed value `twelve`.

### R5.3 - the identifier namespaces were not protocol specific

At the entry head every identifier of the `wwid` of a device was
recorded as a **SCSI logical-unit WWN**, every NVMe namespace
identifier was recorded as an **NGUID**, and `isUsableWwn` accepted any
hexadecimal string of at least eight digits. An EUI-64 was therefore an
NGUID, an NVMe UUID was an NGUID, and an eight-digit string was a
world-wide name of every protocol.
