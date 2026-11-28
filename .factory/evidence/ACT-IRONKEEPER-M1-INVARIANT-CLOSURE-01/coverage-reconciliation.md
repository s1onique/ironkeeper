# Coverage reconciliation

The acceptance gates of this ACT, the state of each of them, and the
evidence that establishes it.

| gate | condition | state | evidence |
|---|---|---|---|
| C01 | entry authority established | MET | `entry-identity.md`: the entry head `d7461238234e3e4e31afbf38c610e3e3153f2e20` was read from the repository before any change, and it is the head of the predecessor branch |
| C02 | evidence creation retries bounded | MET | `repairs.md` W1; `green-witnesses.md`: the retry happens only on `EEXIST` and stops at `MaxDirectoryCollisions`; the permission-denied witness terminates promptly |
| C03 | evidence writes bound to verified directory handles | MET | `repairs.md` W1: `fsauth.nim` provides `mkdirat`, `openat` and `renameat`; the artefacts are written relative to the bundle handle, and the pathname is never used to open a file |
| C04 | manifest validated and atomically published | MET | `green-witnesses.md`: the invalid manifest is not published, the manifest is published, and the partial name is renamed away |
| C05 | launch and process reaping bounded | MET | `green-witnesses.md`: the launch handshake that does not complete is a timeout, the unresolved child is reported, and both return within a bound; the blocking `waitpid` is gone |
| C06 | capture failures propagate to acquisition | MET | `green-witnesses.md`: the failed capture is reported and explained, and the acquisition that carries it is incomplete |
| C07 | refused attribution prevents subsequent commands | MET | `green-witnesses.md`: the capacity marker was never written after a contradictory persistent identifier **and** after a contradicting serial |
| C08 | persistent-identifier contradictions detected | MET | `green-witnesses.md`: the fixture `sdi` reports the expected serial and a contradictory world-wide name, and the attribution is refused |
| C09 | mandatory observation coverage enforced | MET | `green-witnesses.md`: an unfulfilled mandatory observation is not complete, and a fulfilled one is |
| C10 | failed and contradictory acquisitions cannot claim complete | MET | `repairs.md` W4; `green-witnesses.md`: an explicit failure is sticky, and the compiled-CLI witnesses carry the incomplete collection in the document and in the manifest |
| C11 | numeric companion authority conserved through normalisation | MET | `repairs.md` W5; `green-witnesses.md`: `addNumber` reads through the companion-aware reader, and an invalid numeric string is not observed telemetry |
| C12 | protocol-specific identifier namespaces preserved | MET | `green-witnesses.md`: the EUI-64, the NGUID and the UUID are distinguished, and the SCSI and the ATA world-wide names are distinguished |
| C13 | exact qualification subject and final head reconciled | MET | `entry-identity.md`: the qualification subject and the executable source identity are separated and are named explicitly |
| C14 | native amd64 and arm64 verification successful | **NOT RUN** | the branch could not be pushed: the SSH key is not readable by the sandbox and the `gh` token is invalid. This is an environment failure; the requirement was not weakened. See `native-ci.md` |
| C15 | authoritative validator and secret scan successful | **MET locally** | `tools/qualify_validator.sh` passed with `qualification_authoritative=true` and the pinned validator commit; `tools/gate_secret_scan.sh` passed with gitleaks 8.30.1 and no findings. The CI jobs of a native run were **not** run, for the same reason as C14 |
| C16 | no hardware operations or unauthorized modifications | MET | no device was opened, no storage host was touched, no credential was accessed, and no history was rewritten |
| C17 | privacy status accurately retained | MET | `privacy-history.md`: the status is `UNRESOLVED` and remains an operator decision |
| C18 | operator live requalification accurately retained | PENDING | `live-requalification.md`: the procedure is written for the final subject; no live execution was authorised for this ACT |

## The relationship to the predecessor's gates

The predecessor's gates A11 and A12 were **not fully established** by the
predecessor. This ACT does not claim them either: the qualification
subject of the predecessor was `11824b7`, the range `0f88bae..11824b7`
changed the workflow, the tests and the gate scripts as well as the
documentation, and the two facts were recorded in one field of the
predecessor receipt. The two identities are separated in this ACT's
receipt, and the range is described as what it is.

The predecessor's live acceptance and the public-history remediation
remain open, and this ACT does not close them.
