# ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01 — the SAS unit serial discovery

This ACT corrects one defect of the passive discovery: the **unit serial
number** of a SCSI or SAS logical unit was taken from a generic udev
identifier, which on a SAS disk carries the **world-wide name** of the
unit. The SMART response of the same unit reports the real unit serial,
so the two observations contradicted each other, the attribution was
refused, and the capacity command was suppressed.

The evidence of this directory is:

| Document | Content |
|---|---|
| `entry-identity.md` | the entry head of the ACT and the qualified predecessor |
| `red-reproductions.md` | the reproduction of the defect against the predecessor behaviour, at the level of the compiled CLI |
| `green-witnesses.md` | the witnesses of the corrected behaviour |
| `non-vacuity.md` | the reversals that show the witnesses are not vacuous |
| `repairs.md` | the changes of the subject |
| `native-ci.md` | the native CI qualification of the subject |
| `live-requalification.md` | the operator procedure for the live acceptance |
| `follow-up-non-medium.md` | the recorded non-medium error counter follow-up |
| `patch-hygiene.md` | the patch hygiene of the correction and the intentional padding of the fixtures |
| `exit-receipt.yaml` | the exit receipt of the ACT |

The synthetic evidence of this ACT carries **no** identifier of the
operator's host: the unit, its world-wide name, its unit serial and its
cached page 0x80 are synthetic.
