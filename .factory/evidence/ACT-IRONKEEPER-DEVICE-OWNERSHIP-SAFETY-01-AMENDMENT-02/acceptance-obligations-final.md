# One explicit status for every mandatory acceptance obligation, at `46483b8`

Subject: `46483b8b19d1b0431df890299c4dc49576a74d72`. Qualified at this subject
by `tools/gate_build_test.sh` (`gate: PASS build-test`, every step individually
`ok`) and by `tools/gate_storage_non_vacuity.sh` run once in an isolated tree
(see `non-vacuity.md`). "MET as source, execution outstanding" means the
production boundary and its witness exist in the tree but the execution that
would qualify them on Linux has not been observed in this session; no CI result
is claimed.

## Section 1 - collection authority

| obligation | status |
| --- | --- |
| collection identifiers retained for correlation and replay diagnostics | MET - `CollectionIdentity` keeps ordinal, process marker, interval, subject, registration |
| an identifier is not proof that the evidence carrying it was collected | MET - `isIssued` requires a **finalised** identity whose digest matches the content; a pending identity binds nothing |
| counterexample: an older report carrying a newly issued identity | MET as witness - `outsideInterval` refuses it (`outside the interval`), and `an older identity stamped onto a newer pass is refused` |
| counterexample: a collected report whose provider results are later replaced | MET as witness - `provider results replaced after the pass finished are refused` (digest mismatch) |
| counterexample: a refreshed report that lost authoritative persistent identity | MET as witness - the acquisition of an inferred identity is refused (`identity`) |
| counterexample: a report collected before exclusive acquisition with a newer identity | MET as witness - `the revalidated ownership evidence was collected before the exclusive acquisition` |
| the production guard owns the initial collection and the revalidation | MET - `collectSubjectOwnership` is the only collector; the guard calls it, never a caller-supplied callback |
| callers cannot supply production collection callbacks or mutable authority-bearing reports | MET - `CollectedOwnership` is a `ref` with **unexported** fields; the public interface returns a published copy |
| synthetic adapters behind explicitly isolated test seams | MET - `when defined(ironkeeperTestSeams)` supplies *observations* only, never a report, verdict or identity |
| private construction/finalisation boundary; finalised evidence not mutable through the public interface | MET - `sealOwnership` is module-private; `tamperCollectedOwnership` exists only under the test seam and its refusal is witnessed |
| identity bound to actual evidence and the actual observation interval | MET - the digest of the content plus the interval are both re-checked at every consumer |
| no cryptographic signing service, token registry or authentication subsystem | MET - one bounded process-local registry, one integrity digest, no key material |

## Section 2 - maintenance authority

| obligation | status |
| --- | --- |
| the counterexample (a window for `8:16` permitting `8:99` to reach acquisition) is reproduced | MET - witnessed and refused: `a window over another device does not authorise this device`, and the guard refuses before acquisition |
| authorisation matches actual subject, persistent identity, registration, operation and policy | MET - each is compared at the authority boundary; each mismatch has its own witness |
| the current time is obtained at the authority boundary, not asserted by the caller | MET - `observeMaintenance` reads `nowUtc()` itself; the witness `the authority boundary reads its own instant` pins it |
| actual timestamp semantics validated | MET - strict RFC 3339 UTC parse, explicit `utc()`, range-checked fields; `a minute of 99 is not an instant`, `an offset timestamp is not the closed UTC form` |
| the complete maintenance document contract validated | MET - strict JSON reader plus schema version `2`; a rejected document is named |
| maintenance authority revalidated before consumer entry | MET - the capability carries the maintenance authority and the boundary re-observes it before entry |
| operator-declared intent distinguished from established exclusion of competing consumers | MET - `MaintenanceIntent` and `ExclusionEvidence` are distinct types; a scope document never yields an exclusion |
| a scope file alone must not establish exclusion | MET as witness - `a scope file alone does not exclude competing consumers` |
| canonical os-release identifiers rather than substring matches of presentation text | MET - `ID`/`ID_LIKE` are read as canonical fields; `PRETTY_NAME` establishes nothing (`presentation text that states no canonical ID establishes no deployment`) |
| if the exclusion mechanism is not implemented, intrusive execution remains unavailable | MET - the exclusion obligation is unresolved and the guard refuses; no code path publishes a capability without it |

## Section 3 - provider authority

| obligation | status |
| --- | --- |
| corrected `not_reported` default and closed provider vocabulary preserved | MET |
| `extraProviders` cannot replace an established core-provider observation | MET - witnessed by `storage-provider-merge` (17 checks) |
| a contradiction remains a contradiction | MET - both entries survive; `evaluateCompleteness` records the provider contradictory and unresolved |
| provider results bound to subject, registration and the collection that produced them | MET - records carry subject and registration; the identity binds the digest of the report |
| requested-observation, assessment and prerequisite completeness separated | MET - `complete`, `assessmentComplete`, `prerequisitesComplete`, each derived from its own obligation set |
| an absent active ZFS provider must not permit a globally complete assessment | MET - `assessmentComplete` is false and the finding names the unobserved active ZFS membership |

## Section 4 - native kernel qualification

| obligation | status |
| --- | --- |
| `devapi.nim` and the corrected native ioctl types retained | MET |
| actual permissions established for the native witness | MET as source; native execution outstanding |
| actual permission refusal required in the permission witness | MET as source; native execution outstanding |
| descriptor inheritance across exec witnessed | MET as source; native execution outstanding |
| actual C memory boundary qualified | MET as source (guard bytes around each ioctl slot); native execution outstanding |
| loop allocation identity verified before use and before cleanup | MET as workflow (`Allocate the invocation-owned block device`, `Verify the allocation identity`, qualified cleanup) |
| cleanup qualification fails on unresolved ownership | MET as workflow (`if: always()` cleanup step fails the job when the backing file cannot be resolved to this invocation's allocation) |
| an actual successful guarded no-op consumer | **NOT MET** - no witness anywhere establishes a granted capability. A grant requires an observation seam that can present an unowned subject whose intrusive prerequisites are all complete **and** a real block node for the exclusive claim; the unit world has no block node and the Linux job has no such seam yet. This is not closed by the missing-device refusal |
| revocation of an acquired capability | **NOT MET** as a witness - `closeCapability`, single-use entry, descriptor change and authority change exist in `runGuarded`; nothing observes them, because nothing reaches a grant |
| refusal when ownership or maintenance authority changes before consumer entry | **NOT MET** as a witness - the re-observation exists at the boundary; the positive-then-revoke witness that would prove it bites is the same missing witness |
| missing-device refusal is not a substitute for lifecycle qualification | recorded explicitly - the CI step `Prove that the mandatory qualification refuses an absent fixture` is a negative control only |
| only invocation-owned synthetic block devices authorised | MET - `losetup --find --show` of an image this job created, identity verified before use and before detach |

The sequence that would close the three NOT MET rows: a second witness binary
in the Linux kernel-qualification job that installs the observation seam (a
clean graph, the residual obligations completed by in-pass providers),
presents a maintenance document naming `kernel-exclusive-claim`, and then
asserts that the guard grants, that the consumer runs exactly once, that
revocation follows the entry, and that a changed ownership or maintenance
authority before entry refuses. It must run on the runner against the
invocation-owned loop device, and its log must be kept.



## Section 5 - bounded verification cost

| obligation | status |
| --- | --- |
| the previous non-vacuity run is not treated as PASS | MET - superseded by the run at this subject |
| per-case logs preserved | MET - the 38 case logs of the run at this subject are under `nonvacuity-final2-logs/`, with the transcript `nonvacuity-final2-gate.log` |
| inventory of mandatory cases with exact anchors, checked before the run | MET - `recovery/mutation-inventory.md`: 38 `CASE:` entries, each naming the target file, the anchor line the mutation rewrites, the witness it must flip, the build step and the verification command. Every anchor was then counted in the committed file it targets, read from git at this subject: `anchor checks: 38 not-exactly-once: 0` |
| each mutation actually changes its named witness | MET for the run at this subject - every per-case log was read back and its failure lines compared with the witness that case declares: `checked: 38 mismatch: 0`, including the two the amendment singled out (`unissued-identity`, `mandatory-geometry`) and the corrected `missing-provider` |
| stale anchors and ineffective mutations corrected | MET - `05eb136`, `90a0cbf`, `8127014`, `46483b8`. The last is the swap-absence case: its named witness passed under the mutation because that report is incomplete for other reasons too, so the finding the reconciliation itself records is now witnessed (`the unresolved swap source is reported as a finding`) and the case names it. Verified in both directions in an isolated tree: mutated suite fails 2 of 270 checks including that witness; the restored subject is green at 270 checks |
| every mutation restored and restoration verified | MET - per-case `restore`, the `restored-binaries` and `restored-implementation` cases, and the run clone reporting no modified source after the run (`git status --porcelain` printed nothing; `git diff --stat` empty) |
| no repeated full-application rebuilds for a single discriminator | MET - a single-case harness built only the affected suite in an isolated tree |
| no concurrent mutation gates against one working tree | MET - one mutation gate at a time, each in its own `git clone` tree; the build/test gate ran in a separate clone of the same subject |
| the full mandatory qualification run once against the final subject | MET at `46483b8b19d1b0431df890299c4dc49576a74d72` - 40 `gate: ok` lines (38 mandatory cases + `restored-binaries` + `restored-implementation`), zero `gate: FAIL`, `gate: PASS storage-non-vacuity`; see `non-vacuity.md` |
| no wrapper exit status, partial count, empty log or authored workflow accepted as a gate | MET - the gate prints one `gate:` line per case; the conclusion is the conjunction of those lines |

## Section 6 - outstanding parent workstreams

| workstream | status |
| --- | --- |
| residual graph, mount and swap corrections | MET |
| ownership and preflight evidence bundles | MET at this subject - 24 new integration checks; witness non-vacuity demonstrated in an isolated tree |
| qualified descriptor-bound libblkid provider | **NOT MET** - no libblkid provider exists, so residual metadata stays `not_observed` and the intrusive prerequisites can never close |
| active ZFS membership | **MET** as an observation at this subject - `storage/ownership/zfs.nim` reads the kstat tree the ZFS module publishes and binds each published vdev through the sysfs inventory mapping; 28 witnessed checks in `storage-zfs-membership`, registered in `all_unit_tests` (`zfs-membership.md`) |
| residual ZFS label ownership | **NOT MET** - the obligation is in the closed vocabulary, named as `not_reported` in the intrusive manifest and witnessed as never claimed as covered, but no qualified metadata provider reads a residual label |
| LVM and MD ownership | PARTIAL - the passive sysfs graph sees dm/md relationships; the active LVM/MD and residual obligations have no qualified provider |
| multipath and raw-consumer coverage | PARTIAL - vocabulary, blocker logic and the sysfs multipath view exist; the raw-consumer obligation has no qualified provider |
| native amd64 qualification | NOT EXECUTED here - the workflow exists; no CI run was observed in this session |
| native arm64 qualification | NOT EXECUTED here - as above |

## Section 7 - handoff

| obligation | status |
| --- | --- |
| corrected source committed with exact implementation identity | MET - `46483b8b19d1b0431df890299c4dc49576a74d72` |
| evidence reconciled to that identity | MET - this file, `status.md`, `non-vacuity.md`, `authority-corrections.md`, `counterexamples.md` |
| one explicit status per mandatory acceptance obligation | MET - this file |
| native CI and kernel qualification recorded separately | MET - `kernel-qualification.md` keeps them apart from the workstation gates |
| no repeated credential reconnaissance | MET - one authenticated-push probe, recorded once |
| authenticated push unavailable | recorded - `git push` fails with `Load key "...id_ed25519": Operation not permitted`; the operator push handoff is requested in `handoff.md` |
| disposition | **PARTIAL_OWNERSHIP_SAFETY** - the Section 4 capability-lifecycle obligations and the Section 6 provider obligations remain open, so no GO is issued and IRK-06 is not started |
