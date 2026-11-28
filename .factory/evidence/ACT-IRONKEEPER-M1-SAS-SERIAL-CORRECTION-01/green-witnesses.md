# Green witnesses

Every witness below exercises a **production** path. The unit witnesses
read the passive interfaces of the discovery adapter through
`discover` and `reconcile`; the compiled-CLI witnesses read the
documents that the shipped binary produces. No witness injects a
`DeviceRecord` that carries the expected answer.

## The unit witnesses — `tests/unit/storage_scsi_serial_tests.nim`

| Case | Expected behaviour | Witness |
|---|---|---|
| the generic udev identifier of a SCSI unit carries the world-wide name, and the unit serial is the udev-recorded unit serial | the unit serial is the unit serial, and the provenance is preserved | `the unit serial of a SCSI device is the udev-recorded unit serial` |
| the cached page 0x80 agrees with the udev unit serial | a consistent identity, and both observations are kept | `the cached page 0x80 and the udev unit serial agree` |
| the two genuine serial sources disagree | an explicit identity contradiction, and the unit is never selected | `two genuine serial sources that disagree are an identity contradiction` |
| no genuine SCSI serial, but a world-wide name | the serial is unavailable and the world-wide name is preserved | `a SCSI device without a genuine serial reports no serial` |
| the cached page 0x80 is malformed | the serial is unavailable and the page is reported | `a malformed cached page never yields a serial number` |
| the SMART response carries the unit serial and the matching logical unit identifier | the attribution stays bound | `a matching SMART serial and world-wide name keep the attribution bound` |
| the SMART response carries a contradicting serial | the attribution is refused | `a contradicting SMART serial refuses the attribution` |
| the SMART response carries a contradicting logical unit identifier | the attribution is refused | `a contradicting SMART world-wide name refuses the attribution` |
| an ATA disk exposed through the SCSI subsystem | the ATA serial keeps its ATA semantics | `the ATA serial keeps its ATA semantics` |
| an NVMe namespace | the controller serial is not a namespace serial | `the NVMe controller serial is not a namespace serial` |

The decoder of the cached page is witnessed separately: the page code,
the declared length, the available bytes and the text representation are
each checked, and the padding of the payload is removed.

## The compiled-CLI witnesses — `tests/integration/storage_cli_tests.nim`

| Case | Expected behaviour | Witness |
|---|---|---|
| the inventory of the synthetic unit | the unit serial is the unit serial, and the world-wide name is preserved | `the unit serial of the SAS unit is the unit serial` |
| a unit without a genuine serial | no serial is published | `a unit without a genuine serial reports no serial` |
| the interrogation of the unit | the attribution stays bound and the acquisition is complete | `the unit serial yields a complete acquisition` |
| an accepted identity with `--smart --capacity` | the capacity command executes | `the capacity command executes after an accepted identity` |
| two genuine serial sources that disagree | the unit is refused and no observation is taken of it | `a contradicted unit identity is not a CLI success` |
| a unit that cannot be opened | the acquisition is partial, and the status of the **process** decides | `the status of the SMART process is authoritative` |

## The suites of the predecessor

The suites of the predecessor were not weakened. The complete unit
suite, the complete contract suite and the complete compiled-CLI suite
run against the subject of this ACT, and the only fixture that had to
change is the synthetic udev record of the unit-serial suite, which now
carries the **unit** serial (`ID_SCSI_SERIAL`) in addition to the
generic page 0x83 identifier (`ID_SERIAL`).

The observation of the predecessor suite that the duplicated serial is
ambiguous therefore still holds, and it now holds through a genuine unit
serial.

## The witnesses of the wire-format correction

| Case | Expected behaviour | Witness |
|---|---|---|
| the cached page of the real four byte header form | the page decodes and the padding of the payload is removed | `a valid cached page decodes`, `the padding of the payload is removed` |
| the invented three byte header | the page is refused and is not accepted as a compatibility format | `the invented three byte header is refused` |
| a cached page without a udev record | the unit serial is discovered from the cached page alone, with its provenance | `a valid cached page without a udev record yields the unit serial`, `the provenance of the cached page is preserved` |
| a truncated page | the page is refused | `a page that is shorter than its header is refused` |
| a page that declares more payload than it carries | the page is refused | `a page whose declared length does not match is refused` |
| a page that is larger than the supported bound | the page is refused | `a page that is larger than the supported bound is refused` |
| a page that is not the unit serial page | the page is refused | `a page that is not the unit serial page is refused` |
| a page whose payload is not printable text | the page is refused | `a page whose payload is not printable text is refused` |
| a cached page that contradicts the udev unit serial | the identity of the unit is ambiguous and the unit is never selected | `two genuine serial sources that disagree are an identity contradiction`, `a contradicted identity is never selected` |
| a SMART response that matches the unit serial and the world-wide name | the attribution stays bound and the capacity command executes | `a matching SMART serial and world-wide name keep the attribution bound`, `the capacity command executes after an accepted identity` |

The compiled-CLI witnesses read the documents that the shipped binary
produces, so the correction is exercised through the **production**
discovery and not through an injected device record.
