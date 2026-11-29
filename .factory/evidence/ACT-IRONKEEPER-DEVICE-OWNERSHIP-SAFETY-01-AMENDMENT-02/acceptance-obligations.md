# Status of every mandatory acceptance obligation

One explicit status per obligation of
ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02. Subject
`05eb13665a49d08b70aa71cae584e345aa973aac`. "MET" means implemented **and**
witnessed on this host; "MET as source" means the witness exists but can
only execute on a Linux runner, and its native execution is recorded
separately in `kernel-qualification.md`.

## Section 1 - collection authority

| obligation | status |
| --- | --- |
| collection identifiers retained for correlation and replay diagnostics | **MET** |
| issuance of an identifier is not proof that the evidence carrying it was collected | **MET** - `CollectionIdentity` carries a window and a content digest; `isIssued` refuses an identity whose digest is absent or whose digest does not match the content in front of it |
| counterexample: older report carrying a newly issued identity | **MET** - refused by `outsideInterval` (the observations lie outside the claimed window) |
| counterexample: previously collected report whose provider results are replaced afterwards | **MET** - refused by the digest re-check in `verifyCollected` |
| counterexample: refreshed report that lost authoritative persistent identity | **MET** - refused: `identityConfidence` is published inside the evidence and is checked there |
| counterexample: report collected before exclusive acquisition but with a newer identity | **MET** - refused: the acquisition records an issue point, and a pass started before it revalidates nothing |
| the guard owns the initial collection and the revalidation | **MET** - `collectSubjectOwnership` + `revalidationReason` are the only paths |
| callers cannot supply production collection callbacks or mutable authority-bearing reports | **MET** - `CollectionRequest` carries no outcome, no evidence and no identity; `CollectedOwnership` fields are private |
| private construction/finalisation boundary; finalised evidence immutable through the public interface | **MET** - `sealOwnership` is module-private; `reportOf` returns a copy |
| collection identity bound to actual evidence and the actual observation interval | **MET** - digest + window |
| no signing service, token registry or authentication subsystem | **MET** - the digest is an in-process integrity check, documented as such |

## Section 2 - maintenance authority

| obligation | status |
| --- | --- |
| the 8:16 window no longer permits 8:99 to reach acquisition | **MET** - witness `the guard refuses a subject the maintenance window does not name`, refusal names the device |
| authority matches subject, persistent identity, registration, operation, policy | **MET** - `isCoordinated` |
| the current time obtained at the authority boundary, not asserted by the caller | **MET** - `observeMaintenance` reads the clock; witness `the authority boundary reads its own instant` |
| timestamp semantics and the whole document contract validated | **MET** - strict RFC 3339 UTC, range-checked (`a minute of 99 is not an instant`), strict-JSON document contract |
| maintenance authority revalidated before consumer entry | **MET** - `runGuarded` re-observes deployment, maintenance and ownership and revokes instead of entering |
| intent distinguished from established exclusion; a scope file alone does not establish exclusion | **MET** as a refusal - only the kernel's exclusive claim is established by this build |
| the exclusion mechanism, if absent, leaves intrusive execution unavailable | **MET** - the document must name the mechanism this build establishes; anything else fails closed |
| canonical os-release identifiers rather than substring matches of presentation text | **MET** - `ID`/`ID_LIKE`; `PRETTY_NAME` establishes nothing |
