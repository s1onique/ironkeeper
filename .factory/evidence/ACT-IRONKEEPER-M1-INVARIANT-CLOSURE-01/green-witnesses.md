# Green witnesses

Every witness below exercises the **production** path. The unit witnesses
live in `tests/unit/storage_invariant_tests.nim`, the compiled-CLI
witnesses live in `tests/integration/storage_cli_tests.nim`.

## W1 - the evidence export authority

| witness | where | what it pins down |
|---|---|---|
| a permission problem is reported | unit | a `mkdir` failure for a non-collision reason **terminates promptly** and names the error; the export does not retry it |
| an endless name collision is reported | unit | the collision retry stops at the configured bound (`MaxDirectoryCollisions`) instead of spinning forever |
| the manifest is published | unit | a successful export publishes `manifest.json` and renames the partial name away |
| the partial manifest is renamed away | unit | the published name never refers to a partially written manifest |
| the caller-owned file is preserved | unit | an existing file of the parent directory is never overwritten |
| an invalid manifest is not published | unit | a manifest that does not satisfy the evidence contract is refused, and **no** `manifest.json` is published |
| the artefact landed in the owned directory | unit | the write is bound to the directory **handle**, not to a pathname |
| the attacker directory received nothing | unit | a replacement of the parent pathname cannot redirect the write |

The parent-replacement witness uses a temporary, unprivileged fixture
only: two sibling directories under a temporary root, one of which is
the export parent and one of which is the "attacker" directory.

## W2 - the process execution deadline authority

| witness | where | what it pins down |
|---|---|---|
| a launch handshake that does not complete is a timeout | unit | the handshake participates in the deadline; the result is `eoTimedOut` and returns within a bound |
| the handshake returns within a bound | unit | the handshake does not block |
| an unresolved child is reported | unit | the unresolved process state is reported explicitly (`unreaped`) |
| an unresolved child is not a clean completion | unit | the outcome is not `eoSucceeded` |
| the unresolved reaping returns within a bound | unit | the reaping path is bounded |
| a failed capture is reported | unit | the capture failure is visible in the result |
| the failed capture is explained | unit | the result names the capture failure |
| a failed capture is not a complete acquisition | unit | the acquisition that carries the failed capture is incomplete |
| a genuine exit 127 is not a launch failure | unit | a program that ran and exited with 127 is distinguished from a failed `execve` |

The unit witnesses that need an uncooperative child use the controlled
syscall seams of `procexec.nim`; no real storage and no uninterruptible
I/O were induced.

## W3 - the single continuation authority

| witness | where | what it pins down |
|---|---|---|
| a contradictory persistent identifier is not a CLI success | compiled CLI | the CLI exit status is 3 |
| a contradictory persistent identifier refuses the attribution | compiled CLI | the attribution of the observation document is `refused` |
| a contradictory persistent identifier makes the collection incomplete | compiled CLI | the completeness of the observation document is `partial` |
| the capacity command never executed | compiled CLI | the capacity marker was never written: the capacity command did not run |
| the observations are retained as unbound evidence | compiled CLI | the telemetry is preserved, not discarded |
| the raw SMART output is retained | compiled CLI | the evidence bundle preserves `smartctl.stdout` |
| the retained raw output carries the contradiction | compiled CLI | the preserved bytes are the raw tool output |
| the manifest refuses the attribution | compiled CLI | the evidence manifest agrees with the document |
| the manifest reports the incomplete collection | compiled CLI | the evidence manifest agrees with the document |
| a contradicting serial refuses the attribution | compiled CLI | the **serial** contradiction has the same continuation effect |
| a contradicting serial makes the collection incomplete | compiled CLI | the collection is incomplete after a serial contradiction |
| the capacity command never executed after a serial contradiction | compiled CLI | the capacity marker was never written |

The fixture device `sdi` reports the **expected serial number** and a
**contradictory persistent identifier** (`0x5000c500ffffffff` against the
`naa.5000c500a1b2c3d9` of the device). The serial agreement therefore
does not rescue the contradiction.

## W4 - the acquisition completeness authority

| witness | where | what it pins down |
|---|---|---|
| an unfulfilled mandatory observation is not complete | unit | the reproduction of the ACT: `require` alone makes the acquisition incomplete |
| the incomplete acquisition is named | unit | the completeness is `partial` |
| a fulfilled mandatory observation is complete | unit | the completeness is recomputed from the coverage |
| an explicit failure is sticky | unit | a later `obtained` does not restore the completeness |
| the sticky reason is reported | unit | the reason names the failure |

The compiled-CLI witnesses of W4 are the exit status, the observation
document and the evidence manifest of the W3 witnesses: they all carry
the incomplete collection.

## W5 - the normalisation consumers and the identifier namespaces

| witness | where | what it pins down |
|---|---|---|
| a SCSI world-wide name satisfies its representation | unit | 16 hexadecimal digits |
| a short hexadecimal string is not a world-wide name | unit | the generic eight-digit rule is gone |
| an ATA world-wide name satisfies its representation | unit | the `0x` prefix is accepted |
| an EUI-64 is sixteen hexadecimal digits | unit | the representation of the EUI-64 |
| a thirty-two digit string is not an EUI-64 | unit | the EUI-64 is not confused with the NGUID |
| an NGUID is thirty-two hexadecimal digits | unit | the representation of the NGUID |
| a UUID satisfies the canonical form | unit | the representation of the UUID |
| a UUID without the dashes is not a UUID | unit | one spelling of an identifier only |
| an EUI-64 observation is classified | unit | the namespace observation is recognised |
| an EUI-64 observation is not an NGUID | unit | the namespaces are not collapsed |
| an NGUID observation is classified | unit | the namespace observation is recognised |
| an NGUID observation is not an EUI-64 | unit | the namespaces are not collapsed |
| a UUID observation is classified | unit | the namespace observation is recognised |
| a UUID observation is not an NGUID | unit | the namespaces are not collapsed |
| an observation that violates its representation is refused | unit | an unusable identifier names nothing |
| a SCSI world-wide name is classified as a SCSI WWN | unit | the protocol decides the kind |
| an ATA world-wide name is classified as an ATA WWN | unit | the protocol decides the kind |
| an NVMe namespace identifier is not a world-wide name | unit | no world-wide name is claimed for a namespace |
| an invalid numeric string is not observed telemetry | unit | a counter whose value is `"twelve"` is reported as invalid |
| a decimal literal is recognised | unit | the representation of a decimal number |
| a decimal fraction is recognised | unit | the representation of a decimal number |
| a non-numeric string is not a decimal | unit | a string is not a number |
| an empty string is not a decimal | unit | a string is not a number |

## The suite result

```
$ XDG_CACHE_HOME=/tmp/irkcache IRK_DEPS_PATH=<deps> bash tools/gate_build_test.sh
gate: PASS build-test
```

with

```
ok   storage-invariant (56 checks, 6476 ms)
ok   storage-witness  (82 checks, 3388 ms)
ok   storage-integration (89 checks, 1682 ms)
```

The predecessor's witnesses were reused; they were not rewritten.
