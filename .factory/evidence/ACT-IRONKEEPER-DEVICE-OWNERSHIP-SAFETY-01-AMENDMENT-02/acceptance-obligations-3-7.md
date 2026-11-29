# Status of the remaining mandatory obligations

Same subject as `acceptance-obligations.md`: `05eb13665a49d08b70aa71cae584e345aa973aac`.

## Section 3 - provider authority

| obligation | status |
| --- | --- |
| corrected `not_reported` default and closed provider vocabulary preserved | MET |
| `extraProviders` cannot replace an established core-provider observation | MET - witnessed by `storage-provider-merge` (17 checks) |
| a contradiction remains a contradiction | MET - the merge keeps both entries and `evaluateCompleteness` records the provider as contradictory and unresolved |
| provider results bound to subject, registration and the collection that produced them | MET - evidence records carry subject and registration; the collection identity binds the digest of the whole report |
| requested-observation, ownership-assessment and operation-prerequisite completeness separated | MET - `complete`, `assessmentComplete`, `prerequisitesComplete`, each derived |
| an absent active ZFS provider must not permit a globally complete assessment | MET - witness `a passive inventory whose active ZFS membership is unobserved is indeterminate` |

## Section 4 - native kernel qualification

| obligation | status |
| --- | --- |
| `devapi.nim` and corrected native ioctl types retained | MET |
| actual permissions established for the native witness | MET as source; native execution outstanding |
| actual permission refusal required in the permission witness | MET as source (`observes an actual refusal`, `is a real permission denial`, and an explicit honesty witness when the runner is unprivileged-capable); native execution outstanding |
| descriptor inheritance across exec witnessed | MET as source (`the descriptor of the device was closed across the exec`); native execution outstanding |
| actual C memory boundary qualified | MET as source (guard bytes around each ioctl slot, `a failed query writes no bytes into the slot`, `leaves the guards untouched`); native execution outstanding |
| loop allocation identity verified before use | MET as workflow step `Verify the allocation identity` |
| cleanup qualification fails on unresolved ownership | MET as workflow (`cleanup qualification failed: ... its ownership is unresolved and detaching it is refused`) |
| an actual successful guarded no-op consumer | NOT MET - needs a granted capability, which the closed world cannot produce until the active ZFS/LVM/MD/multipath providers and a real exclusion mechanism exist |
| revocation of an acquired capability | NOT MET as a witness - `revoke` is production behaviour inside `runGuarded` (single use, descriptor change, authority change), but no test observes it |
| refusal when ownership or maintenance authority changes before consumer entry | NOT MET as a witness - the boundary re-observation exists in `runGuarded`; the native witness is not written |
| missing-device refusal is not a substitute for lifecycle qualification | recorded explicitly: the fixture-absent control in CI is a negative control only |
| only invocation-owned synthetic block devices authorised | MET - `losetup --find --show` of an image created by the job, identity verified before use and before detach |
