# FINALIZATION-C1 — sense-key-specific field pointer correction

ACT: ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01 — FINALIZATION-C1

Disposition under correction: `SAS_DIAGNOSTIC_NARROW_PROTOCOL_CORRECTION_REQUIRED`

Entry head: `7d79f3a767e89b256ef6a93b64ccb05ff8d1d76a`
Predecessor implementation: `d12dcd448f465f0735c867bf2ebf332568f24f94`

Scope: `fieldPointerOf()` and the page-field branch of `classifyProbe()` in
`src/ironkeeper/storage/scsicapability.nim`, plus the golden fixtures that
depended on the rejected interpretation. Lifecycle, registry, executor,
dashboard, ownership, scheduling and durable-worker architecture were not
reopened. No SCSI command, retry policy or physical probe was added. No
device was opened, no service was invoked, no historical evidence was
modified.

## 1. Independent reference bases

Fetched and read for this correction (never from Ironkeeper's own builders):

| Reference | Identity | Used for |
| --- | --- | --- |
| Linux `drivers/scsi/scsi_common.c` | `e1a93c1918306748a44cba93fdb3acc0cbfc2c68` | `scsi_set_sense_field_pointer()`: the exact fixed-format and descriptor-format layouts, flags, pointer width and endianness, descriptor type numbering |
| sg3_utils `lib/sg_lib.c` | `refs/heads/master` (read 2026-12-14) | `sg_get_sense_progress_fld()` and `decode_sks()`: descriptor type `0x02` with additional length `0x6`, flags at descriptor-relative byte 4, `sg_get_unaligned_be16(descp + 5)`, C/D meaning, `sb_len >= 18` and `sbp[15] & 0x80` for fixed format |
| T10 ASC/ASCQ assignments | `ASC-NUM.TXT`, as of 2024-11-28 | `24h/00h INVALID FIELD IN CDB`; `24h/01h CDB DECRYPTION ERROR`, `24h/08h INVALID XCDB`, `24h/09h INVALID FAST FORMAT` are distinct assignments |

Transcribed from `scsi_set_sense_field_pointer()`:

```c
/* fixed format, response code 0x70/0x71 */
buf[15] = 0x80;                      /* SKSV */
if (cd) buf[15] |= 0x40;             /* C/D */
if (bp < 0x8) buf[15] |= 0x8 | bp;   /* BPV | bit pointer */
put_unaligned_be16(fp, &buf[16]);
if (len < 18) buf[7] = 18;           /* the field must be declared */

/* descriptor format, response code 0x72/0x73 */
ucp = scsi_sense_desc_find(buf, len + 8, 2);   /* type 2, not 0 */
ucp[0] = 2; ucp[1] = 6;
ucp[4] = 0x80; if (cd) ucp[4] |= 0x40;
if (bp < 0x8) ucp[4] |= 0x8 | bp;
put_unaligned_be16(fp, &ucp[5]);
```

and from `sg_lib.c`:

```c
/* decode_sks(), sense key ILLEGAL REQUEST */
if (add_d_len < 6) { /* too short */ }
"Error in %s: byte %d", (descp[4] & 0x40) ? "Command" : "Data parameters",
                        sg_get_unaligned_be16(descp + 5);
if (descp[4] & 0x08) " bit %d", descp[4] & 0x07;
```

The bit pointer is numbered directly: the three low bits are the bit position
inside the addressed byte, counted from the least significant bit, and the
resolved position is the encoded value itself. Linux
`drivers/scsi/scsi_debug.c` (`resp_start_stop()`, `mk_sense_invalid_fld()`)
encodes that convention - the START field (mask `0x01`) is reported with bit
pointer `0`, and the power condition field (mask `0xf0`) with bit pointer `7` -
so a complement (`7 - bitPointer`) names the wrong bit of the byte. The decoder
records both the encoded value and the resolved bit, so a reader can check the
mapping instead of trusting it.


## 2. Correction matrix

| # | Predecessor behaviour | Wire format | Corrected behaviour |
| --- | --- | --- | --- |
| F1 | read the pointer as the single byte at offset 16 | `put_unaligned_be16(fp, &buf[16])` | the pointer is one unsigned **big-endian 16-bit** value from bytes 16-17 |
| F2 | accepted the field whenever `raw.len >= 17` | `if (len < 18) buf[7] = 18` | the field must be complete in the response **and** in the additional sense length the response declares |
| F3 | ignored C/D | bit 6 of byte 15 | C/D selects the address space; only a command-field pointer can name a CDB byte, and `cdbByte` is `-1` for a parameter-data pointer |
| F4 | ignored BPV and the bit pointer | bit 3 and bits 2:0 of byte 15 | BPV and the bit pointer are preserved; BPV clear means *no* bit pointer, not bit 0 |
| F5 | byte 2 alone established "page code" | byte 2 carries PC (7:6) and PAGE CODE (5:0) | only a valid bit pointer into bits 0-5 is page-code evidence; bits 6-7 are page control; no pointer at all leaves the byte ambiguous |
| F6 | resolved the bit position as `7 - bitPointer` | the bit pointer is numbered directly: `scsi_debug.c` reports the START field (mask `0x01`) with bit pointer 0 and the power condition field (mask `0xf0`) with bit pointer 7 | the resolved bit is the encoded pointer itself; all eight values `c8`-`cf` are witnessed in both sense layouts, `c0` (no bit pointer) stays ambiguous |
| D1 | looked for descriptor type `0x00` | type `0x02` is sense-key-specific, `0x00` is information | only type `0x02` can carry a field pointer |
| D2 | read the pointer from descriptor-relative byte 6 | offsets 5-6, flags at 4 | flags from descriptor-relative byte 4, pointer from offsets 5-6 big-endian |
| D3 | accepted any additional length `>= 6` | the additional length is `0x06` | any other length is refused |
| D4 | walked descriptors over the raw bytes | descriptors live inside the declared additional sense length | the walk is bounded by header byte 7 and by the bytes present; a descriptor past the envelope is refused |
| D5 | the first match won | one descriptor of each type | a second sense-key-specific descriptor is ambiguous and refused |
| D6 | validated the extent only of the type `0x02` descriptor | every descriptor declares its own additional length | every descriptor's extent is validated before the cursor advances, so a malformed trailing descriptor refuses the whole chain and never establishes capability evidence |
| C1 | any ASC `0x24` qualified | `24h/00h` is INVALID FIELD IN CDB | only a current ILLEGAL REQUEST `24/00` is eligible; `24/01`, `24/08`, `24/09` and an unobserved ASCQ are refused |
| C2 | a deferred sense could reach the pointer | response codes `0x71`/`0x73` are deferred | a deferred sense establishes nothing about this command |

`fieldPointerOf()` also carries a `refusal` string, so pointer-shaped
evidence the format does not permit stays distinguishable from an absent
pointer. Both leave the capability indeterminate, but the record says which
of the two happened.

## 3. Golden witness matrix

The witnesses live in `tests/unit/storage_scsi_protocol_tests.nim`, procedure
`senseFieldPointerWitnesses`, and call the production `fieldPointerOf()`, the
production `interpretSense()` and the production `classifyProbe()`. Every
buffer is a hand-written hex literal derived from the layouts above.

| # | Required witness | Golden sense bytes | Expectation |
| --- | --- | --- | --- |
| 1 | fixed `C0 00 02`: command byte 2, no bit pointer, page-control ambiguity preserved | `700005000000000a 00000000 24 00 00 c0 0002` | pointer 2, command field, no bit pointer, `cdbBit -1`, classifier `csUnknown`, no field named |
| 2 | fixed `80 02 00`: parameter-data pointer 512, not CDB byte 2 | `700005000000000a 00000000 24 00 00 80 0200` | pointer 512, `commandField false`, `cdbByte -1`, classifier `csUnknown` |
| 3 | fixed `C0 00 03`: command byte 3 | `700005000000000a 00000000 24 00 00 c0 0003` | pointer 3, `cdbByte 3`, classifier `csObservedUnsupported`, field `subpage code` |
| 4 | fixed pointer with a nonzero high byte | `700005000000000a 00000000 24 00 00 c0 0200` | pointer **512**, `cdbByte 512`, classifier `csUnknown` |
| 5 | fixed SKSV clear | `700005000000000a 00000000 24 00 00 40 0002` | no pointer, `fieldPointer -1`, classifier `csUnknown` |
| 6 | fixed truncated field and insufficient declared length | `…000a … c0 00` (17 bytes) and `7000050000000006 … c0 0002` | both refused (`refusal` non-empty), classifier `csUnknown` |
| 7 | fixed byte-2 pointer, BPV, page-code bit 3 | `700005000000000a 00000000 24 00 00 cb 0002` | `bitPointer 3`, `cdbBit 3`, classifier `csObservedUnsupported`, field `page code` |
| 8 | all eight byte-2 bit pointers, in both sense formats | fixed `c8`-`cf` with pointer `0002`; descriptor `0206 0000 c8`-`cf` `0002 00` | `c8`-`cd` (bits 0-5): `cdbBit` equals the encoded pointer, classifier `csObservedUnsupported`, field `page code`; `ce`/`cf` (bits 6-7): `csUnknown`, no field; `c0` (no bit pointer) stays ambiguous per witness 1 |
| 9 | descriptor `02 06 00 00 C0 00 03 00` | `7205240000000008 02060000c0000300` | pointer 3, `cdbByte 3`, classifier `csObservedUnsupported`, field `subpage code` |
| 10 | descriptor type `0x00` cannot establish a field pointer | `720524000000000c 000a80000000020000000000` | no pointer, `cdbByte -1`, classifier `csUnknown` (the predecessor read byte 2 here) |
| 11 | descriptor with invalid SKSV, a data pointer, or the wrong additional length | `…08 0206000040000300`; `…08 0206000080000300`; `…06 02040000c00003` | SKSV clear: no pointer; data pointer: `commandField false`, `cdbByte -1`; wrong length: refused |
| 12 | descriptor beyond the declared sense envelope | `7205240000000006 02060000c0000300` (16 bytes, declares 14) | refused, classifier `csUnknown` |
| 13 | generic `24/00` without a valid pointer | `…00 0000` and `7205240000000000` | classifier `csUnknown` in both layouts |
| 14 | deferred sense cannot establish a current-command rejection | `710005000000000a 00000000 24 00 00 c0 0002` | `deferred` true, pointer readable, classifier `csUnknown` |
| 15 | non-standard ASCQ is not `24/00` evidence | `700005000000000a 00000000 24 02 00 cb 0002` | classifier `csUnknown`, no field named |
| 16 | a malformed **trailing** descriptor refuses the chain | `720524000000000e 02060000c0000300 000600000000` (the second descriptor declares six bytes, four remain inside the envelope) | no pointer (`fieldPointer -1`, `present false`), `refusal` non-empty, classifier `csUnknown`; the converse `720524000000000c 02060000c0000300 00020000` leaves the chain walkable and the pointer is still read (`csObservedUnsupported`) |

## 4. Non-vacuity against the reversed interpretations

Each correction was reversed in place, the protocol suite was rebuilt and run,
and the implementation was then restored from a saved copy and re-run with the
same command. Two lineages were exercised:

* the predecessor layout interpretation - fixed: the single byte at offset 16
  and no length check; descriptor: type `0x00` with the pointer at
  descriptor-relative byte 6; the ASCQ gate removed;
* the reversed **bit numbering** (`7 - bitPointer`) with the extent check
  narrowed back to the type `0x02` descriptor.

Reversed bit numbering and type-`0x02`-only extent check (the lineage this
fix-forward corrects):

```
FAIL scsi_protocol_witnesses (32 of 313 checks failed)
  - T: fixed c8 resolves to bit 0: expected 0 but got 7
  - T: fixed ce resolves to bit 6: expected 6 but got 1
  - T: fixed ce classifies CDB byte 2 bit 6: expected csUnknown but got csObservedUnsupported
  - T: fixed cf resolves to bit 7: expected 7 but got 0
  - T: fixed cf classifies CDB byte 2 bit 7: expected csUnknown but got csObservedUnsupported
  - T: descriptor c8 resolves to bit 0: expected 0 but got 7
  - T: descriptor cd resolves to bit 5: expected 5 but got 2
  - T: descriptor ce classifies CDB byte 2 bit 6: expected csUnknown but got csObservedUnsupported
  - T: descriptor cf resolves to bit 7: expected 7 but got 0
  - T: the malformed chain carries no field pointer: expected -1 but got 3
  - T: expected a malformed trailing descriptor is refused
  - T: a malformed trailing descriptor establishes nothing: expected csUnknown but got csObservedUnsupported
  … 32 failures in total
REVERSED_EXIT=1
```

Restored implementation, same command:

```
ok   scsi_protocol_witnesses (313 checks, 3 ms)
RESTORED_PROTOCOL_EXIT=0
```

The boundary witnesses therefore fail without the correction and pass with it,
in both sense layouts. Witness 10 shows the converse direction of the layout
correction: the reversed descriptor rule finds a "field pointer" inside the
information descriptor and the corrected rule does not. Witness 16 shows the
converse direction of the extent correction: the type-`0x02`-only check walks
past a malformed trailing descriptor and reports `csObservedUnsupported`, while
the corrected check refuses the chain.

## 5. Affected golden fixtures

Two fixtures encoded the rejected interpretation and were corrected with the
decoder:

| Fixture | Was | Why it was wrong | Now |
| --- | --- | --- | --- |
| `rejectedPageFieldResponse()` (`storage_scsi_protocol_tests.nim`) | flags `80`, pointer `nn 00` | C/D clear (parameter data), and the CDB offset written into the pointer's **high** byte, so the field pointer was 512 | flags `cb` (SKSV, C/D, BPV, bit pointer 3 = page-code bit 3), pointer `00 nn` |
| `pageRejectedAt()` (`service_diagnostic_tests.nim`) | flags `80`, pointer `nn 00`, one caller on ASCQ `0x02` | the same two errors, plus a non-standard `24/02` qualifier treated as `24/00` | flags `cb`, pointer `00 nn`, both callers on ASCQ `0x00` |

The `24/24` call site was a witness of "a pointer at another CDB byte"; it now
carries the standard `24/00` qualifier, so it measures the pointer byte rather
than the ASCQ rule, which witness 15 measures on its own.

## 6. Execution results

Workstation (`darwin`, arm64, Nim 2.2.4), production flag set
`--mm:orc --hints:off --path:src --path:tests/unit --path:.deps/jschema
--passC:-I$PWD/src`:

```
ok   scsi_protocol_witnesses (313 checks, 4 ms)              PROTOCOL_EXIT=0
ok   service-diagnostic/plan (7 checks, 0 ms)
ok   service-diagnostic/guard (16 checks, 0 ms)
ok   service-diagnostic/boundary (11 checks, 0 ms)
ok   service-diagnostic/executor (7 checks, 0 ms)
ok   service-diagnostic/composition (29 checks, 4 ms)
ok   service-diagnostic/lifecycle (37 checks, 12 ms)
ok   service-diagnostic/capability (16 checks, 5 ms)
ok   service-diagnostic/receipt (18 checks, 35 ms)
skip service-diagnostic/dispatch (worker custody requires /proc)
                                                             DIAG_EXIT=0
```

Laboratory host (`root@192.168.50.201`, Linux 7.0.2-6-pve, x86_64, native - no
emulation), same flags:

```
ok   scsi_protocol_witnesses (273 checks, 4 ms)        PROTOCOL_LINUX_EXIT=0
```

The diagnostic suite on that host reports the same results as the workstation
for every suite except `service-diagnostic/dispatch`, which **fails there for
an environment reason**: those witnesses dispatch a real worker, and the
worker refuses with

```
service-worker: the job … names no supervising unit, so this process cannot
prove it is the worker the service submitted
```

An ad-hoc `ssh` root shell is not the supervising unit. To separate that
environment failure from a product failure, the identical suite was compiled
and run from a pristine `git archive HEAD` export (ENTRY_HEAD `7d79f3a`,
without this correction) on the same host:

```
ok   service-diagnostic/plan (7 checks, 0 ms)
ok   service-diagnostic/guard (16 checks, 0 ms)
ok   service-diagnostic/boundary (11 checks, 0 ms)
ok   service-diagnostic/executor (7 checks, 0 ms)
ok   service-diagnostic/composition (29 checks, 5 ms)
ok   service-diagnostic/lifecycle (37 checks, 13 ms)
ok   service-diagnostic/capability (16 checks, 7 ms)
ok   service-diagnostic/receipt (18 checks, 871 ms)
FAIL service-diagnostic/dispatch (16 of 19 checks failed)
PRISTINE_DIAG_EXIT=1
```

The same 16 dispatch checks fail at ENTRY_HEAD, so the failure belongs to the
execution environment and not to this correction. It is recorded as an
environment failure; the requirement it serves was not weakened, and the
authoritative native aggregate run is taken from the committed subject in W3.

## 7. Oracle document

`.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01/02-protocol-oracle.md`
gains section `R7`, which records the two sense-key-specific layouts, their
flags, their pointer width and endianness and their descriptor type numbering,
with the reference revisions the witness bytes were derived from. The witness
bytes in the protocol suite are derived from `R7`, not from the decoder.

## 8. The exact production artefact and staging

Committed as `87fefa1` on top of ENTRY_HEAD `7d79f3a` with explicit pathspecs
(`src/ironkeeper/storage/scsicapability.nim`,
`tests/unit/storage_scsi_protocol_tests.nim`,
`tests/unit/service_diagnostic_tests.nim`, the oracle document and this
document).

Built on the laboratory host (`root@192.168.50.201`, Linux 7.0.2-6-pve,
x86_64) from `git archive 87fefa1` - not from the working tree - with the
project's own recipe and the native backend requested:

```
git archive 87fefa1 | tar -x -C /root/irk-subject-87fefa1
IRK_BLKID=1 IRK_DEPS_PATH=$PWD/.deps/jschema sh tools/build.sh
==> build/ironkeeper links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1
    and references no libblkid writing interface
==> build complete
BUILD_EXIT=0
```

| property | value |
| --- | --- |
| source identity | `87fefa1`, from `git archive` of that commit |
| SHA-256 | `669908096e7bbec7f9f69bae91eae31de0537f2acd13c9f3004ad2dfd86aa340` |
| GNU build id | `d0e9f06f1439bb88e7a5056c6305c70ca0cc99e4` |
| build variant | `production` (`ironkeeper version --json`, `0.1.0-dev`) |
| native linkage | `libblkid.so.1 => /lib/x86_64-linux-gnu/libblkid.so.1` |
| metadata-writing interfaces | none (`blkid_do_wipe`, `blkid_wipe_all`: 0) |
| test seams | none (`IRONKEEPER_TEST_TOOL_DIR`: 0, `ironkeeperTestSeams`: 0) |
| size | 3 682 960 bytes |

Staged at `/var/lib/ironkeeper/staging/finalization-c1-87fefa1/ironkeeper`
with a `STAMP` recording the subject commit, digest, build id, variant,
linkage, size, the absence of test seams, the build recipe and `deployed=no`.
The staged digest equals the build digest (`669908096e7bbc…`), so the staged
file is the built file and nothing was rebuilt to stage it.

The `d12dcd4` artefact at `/var/lib/ironkeeper/staging/finalization-d12dcd4/`
is marked `SUPERSEDED`, naming `finalization-c1-87fefa1` as its replacement
and recording `deployed=no`, `deployment_authorised=no`. It is retained as
predecessor evidence only. The deployed incumbent, the historical physical
campaign, the maintenance authority and the job registry are untouched, and no
deployment, physical command, profile activation or storage admission was
performed.

## 9. Native aggregate run of the committed subject

From the same `git archive 87fefa1` tree, with the project's unit flag set
(`-d:ironkeeperTestSeams`, `--mm:orc`):

```
COMPILE_EXIT=0
…
ok   storage (74 checks, 836 ms)
ok   storage-witness (82 checks, 3317 ms)
ok   strictjson (82 checks, 100 ms)
ok   validator-adapter (51 checks, 41 ms)
ok   unit-suites
AGG_EXIT=0
```

41 suites reported `ok`; no suite reported `FAIL` and no suite was skipped. The
worker-dispatch witnesses, which fail in an ad-hoc `ssh` shell for the
environmental reason recorded in section 6, pass inside the aggregate run,
which is the environment the product's own gate provides.

Terminal disposition: `SAS_DIAGNOSTIC_READY_FOR_PHYSICAL_COMMISSIONING`.

## 10. FINALIZATION-C1 inline fix-forward

Sections 8 and 9 record the subject `87fefa1`, and that subject is
**SUPERSEDED**. It resolved the bit pointer as `7 - bitPointer`, which is the
complement of the numbering the wire format uses, and it validated the extent
only of the type `0x02` descriptor. The corrected subject is
`da0d60ae29f0cf48dfc1a2c75fbc16b9c6fd48f4` ("Correct the bit-pointer numbering
and the descriptor-chain extent check"), committed on ENTRY_HEAD
`35c6c8fa275ae35873bab9c5bbc9515b730032d8`. Nothing else was reopened: no
lifecycle, registry, executor, dashboard, ownership or worker module changed,
no SCSI command or retry policy was added, no device was opened, and no
historical evidence was modified in place.

### 10.1 What was corrected

| # | Correction | Evidence |
| --- | --- | --- |
| F6 | the resolved bit is the encoded bit pointer (`result.bitPointer`), not `7 - bitPointer`; Linux `scsi_debug.c` reports the START field (mask `0x01`) as bit pointer 0 and the power condition field (mask `0xf0`) as bit pointer 7 | witness 7 (`cb` -> bit 3) and witness 8, all eight pointers `c8`-`cf` in **both** sense formats |
| D6 | every descriptor's extent is validated before the cursor advances, not merely type `0x02`, so a malformed trailing descriptor refuses the chain | witness 16, with its well-formed converse |
| - | the oracle (`02-protocol-oracle.md`, R7) and section 1 of this document state the direct numbering; the witness tables and the two fixture comments follow the decoder | `02-protocol-oracle.md`, this document |
| - | the trailing blank lines at the end of this document are removed | the file ends after this section |

Byte 2 of a LOG SENSE CDB carries the page control in bits 7-6 and the page code
in bits 5-0, so with the direct numbering `c8`-`cd` (bits 0-5) remain page-code
rejection, `ce`/`cf` (bits 6-7) remain page-control evidence that establishes
nothing, and `c0` carries no bit pointer and stays ambiguous.

### 10.2 Non-vacuity of the boundary witnesses

Reinstating `7 - result.bitPointer` and narrowing the extent check back to type
`0x02` in the production file, rebuilding and running the protocol suite:

```
FAIL scsi_protocol_witnesses (32 of 313 checks failed)
  - T: fixed c8 resolves to bit 0: expected 0 but got 7
  - T: fixed cf classifies CDB byte 2 bit 7: expected csUnknown but got csObservedUnsupported
  - T: descriptor c8 resolves to bit 0: expected 0 but got 7
  - T: the malformed chain carries no field pointer: expected -1 but got 3
  - T: a malformed trailing descriptor establishes nothing: expected csUnknown but got csObservedUnsupported
  ... 32 failures in total
REVERSED_EXIT=1
```

The accepted file was then restored (`REVERSED_REMNANTS=0` in the source tree)
and the same command returned `ok scsi_protocol_witnesses (313 checks)`,
`RESTORED_PROTOCOL_EXIT=0`. The boundary and trailing-descriptor witnesses
therefore fail without the correction and pass with it.


### 10.3 Native execution results

Workstation (`darwin`, arm64, Nim 2.2.4), from `git archive da0d60a`, project
flag set:

```
ok   scsi_protocol_witnesses (313 checks, 3 ms)             PROTOCOL_EXIT=0
ok   service-diagnostic/plan (7 checks, 0 ms)
ok   service-diagnostic/guard (16 checks, 0 ms)
ok   service-diagnostic/boundary (11 checks, 0 ms)
ok   service-diagnostic/executor (7 checks, 0 ms)
ok   service-diagnostic/composition (29 checks, 4 ms)
ok   service-diagnostic/lifecycle (37 checks, 12 ms)
ok   service-diagnostic/capability (16 checks, 5 ms)
ok   service-diagnostic/receipt (18 checks, 35 ms)
skip service-diagnostic/dispatch (worker custody requires /proc)
                                                            DIAG_EXIT=0
```

Aggregate unit suite (`all_unit_tests`, `-d:ironkeeperTestSeams`, `--mm:orc`),
one run: **40 suites pass, `unit-suites` fails on one suite**, `service-durability`
(6 of 177 checks). That suite is not touched by this correction (it imports no
storage module) and its failing checks report that the state of a systemd unit
could not be observed. The identical suite, compiled from a pristine
`git archive` of ENTRY_HEAD `35c6c8f`, fails the same six checks:

```
FAIL service-durability (6 of 177 checks failed)
ENTRY_HEAD_DURABILITY_EXIT=1
```

so the failure is an **environment failure** (no systemd unit observation on
`darwin`), not a product failure and not a defect of this correction. The gate
it serves is reported as unmet on this platform, not weakened. The laboratory
host `root@192.168.50.201`, which provided the Linux native run for `87fefa1`,
is unreachable from this execution environment (the `ssh` key cannot be read:
`Load key ... Operation not permitted`), so no Linux native run and no
`/var/lib/ironkeeper` staging exist for this subject. That is recorded as an
environment failure as well; nothing here is reported as a native Linux result.

### 10.4 The exact artefact and staging

Built from `git archive da0d60a` - not from the working tree - with the
project's own recipe:

```
git archive da0d60a | tar -x -C /tmp/irk-subject-da0d60a
NIM="nim --nimcache:/tmp/irk-subject-da0d60a/nimcache" \
  IRK_DEPS_PATH=$PWD/.deps/jschema sh tools/build.sh
==> build complete
BUILD_EXIT=0
```

| property | value |
| --- | --- |
| source identity | `da0d60a`, from `git archive` of that commit |
| SHA-256 | `0e614e46e398167b0b34492990e698e46b2af9bc95a9ad5bed8a7a49ed184da6` |
| platform | `darwin` arm64, `Mach-O 64-bit executable arm64` |
| build variant | `production` (`ironkeeper version --json`: `0.1.0-dev`) |
| libblkid backend | not compiled (`IRK_BLKID` unset on this host; the provider reports **unavailable**, never a negative signature) |
| test seams | none (`ironkeeperTestSeams`: 0, `IRONKEEPER_TEST_TOOL_DIR`: 0) |
| size | 2 485 560 bytes |

Staged at `out/staging/finalization-c1-da0d60a/ironkeeper` (workspace-local,
because `/var/lib/ironkeeper` is not writable on this platform) with a `STAMP`
recording the subject, digest, variant, platform, size, the absence of test
seams, the build recipe, `deployed=no` and `deployment_authorised=no`. The
staged digest equals the build digest (`0e614e46...`), so the staged file is the
built file and nothing was rebuilt to stage it.

The subject `87fefa1` is marked **SUPERSEDED**, with `da0d60a` as its
replacement. Its staged directory
`/var/lib/ironkeeper/staging/finalization-c1-87fefa1/` is left untouched as
predecessor evidence (`deployed=no`; the host is unreachable from this
environment). No deployment, physical command, profile activation or storage
admission was performed.

Terminal disposition: `SAS_DIAGNOSTIC_READY_FOR_PHYSICAL_COMMISSIONING` at
`da0d60a`, with the `darwin` durability-suite failure and the unreachable
laboratory host recorded as environment failures.

### 10.5 Reproducibility of the digest, and the second staged artefact

The recording commit adds no compiled source: `git diff --stat da0d60a -- src tests`
is empty, and the extracted `src` trees of `da0d60a` and of the record tree are
byte-identical (`diff -r` reports no difference). Building the record tree
therefore builds the same program, but **not** the same bytes, because the
build root is embedded in the artefact. Measured:

| build | extraction directory | SHA-256 | size |
| --- | --- | --- | --- |
| `da0d60a` | `/tmp/irk-subject-da0d60a` | `0e614e46e398167b0b34492990e698e46b2af9bc95a9ad5bed8a7a49ed184da6` | 2 485 560 |
| record tree | `/tmp/irk-subject-a26f78c` | `2273057118a20d1d71a711d429f58fa958afd74c8701de5bd9c3dd0987feb26e` | 2 485 576 |
| record tree, rebuilt in the same directory with a fresh nimcache | `/tmp/irk-subject-a26f78c` | `2273057118a20d1d71a711d429f58fa958afd74c8701de5bd9c3dd0987feb26e` | 2 485 576 |

The third build reproduces the second exactly, so the build is deterministic
given a fixed directory and the difference between the first two is the
extraction path, not a source change. A digest therefore binds the build root
as well as the source, and is recorded with both.

Both artefacts are staged, each with a `STAMP` recording the subject, digest,
variant, platform, size, the absence of test seams, the recipe and
`deployed=no` / `deployment_authorised=no`:

| staging path | digest | supersession |
| --- | --- | --- |
| `out/staging/finalization-c1-da0d60a/ironkeeper` | `0e614e46...` | supersedes `finalization-c1-87fefa1` |
| `out/staging/finalization-c1-a26f78c/ironkeeper` | `2273057118a20d1d...` | supersedes `finalization-c1-87fefa1` |

Neither artefact is deployed and neither authorises a physical operation. The
focused diagnostic and aggregate results in 10.3 and 10.2 were taken from the
`da0d60a` tree; the record tree runs the protocol suite identically
(`ok scsi_protocol_witnesses (313 checks)` from `/tmp/irk-subject-a26f78c`).
