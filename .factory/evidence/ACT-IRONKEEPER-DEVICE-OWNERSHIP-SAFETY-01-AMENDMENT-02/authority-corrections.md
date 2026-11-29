# Authority corrections - collection, maintenance, provider

Implementation subject: `05ca4f32d9ae09871f19765f0b71fb4ed0b470e7`
(parent HEAD `20191c9a82e7467c9481f894b92c89d55eb51ac7`). Every witness name
cited below was read out of the test sources of that commit; no run is
described that did not happen.

## 1. Collection authority

Retained: the collection identifier (`ordinal`, `marker`, window, subject,
registration) is still issued by `storage/ownership/collection.nim` and is
still used for evidence correlation and replay diagnostics
(`the collection pass is issued by this process`,
`the report carries the marker of the issuing process`). Issuance alone is
not treated as proof that the evidence carrying it was collected.

The production boundary:

* `beginCollection` mints the identity and reads the start instant from the
  clock of the process; a pass with no subject is refused.
* `collectSubjectOwnership(CollectionRequest)` is the only collector: it owns
  the interval, the observation, the reconciliation and the finalisation
  (`the guard ran the collection it owns`, `the boundary ran its own
  collections`).
* `sealOwnership` is **private to `collect.nim`**. It computes
  `evidenceDigest` over the authority-bearing content of the report - a
  length-prefixed, order-independent canonical rendering that excludes the
  identity envelope, because a digest cannot contain itself - closes the
  identity with `finalizeCollection`, which binds that digest, and rejects a
  pass whose observations lie outside its own interval through
  `outsideInterval`.
* The sealed result is `CollectedOwnership`, a `ref` to an object whose
  fields are **not exported**. `reportOf` hands out a copy for publication;
  mutating that copy changes nothing. No public path constructs or mutates an
  authority-bearing report.
* `verifyCollected` re-checks at consumption time that the identity was
  finalised by this process, that the content still digests to the digest the
  identity binds, that every observation lies inside the interval, and that
  the evidence names the selected device and registration (`a finalised pass
  verifies against its own identity`).
* `CollectionRequest` carries no provider outcome, no evidence record and no
  collection identity, so a caller cannot hand the collector a conclusion.
* Synthetic adapters live only behind `when defined(ironkeeperTestSeams)`:
  `installSeamObservations` / `clearSeamObservations` supply **observations
  only** - a synthetic graph, mount records, namespace coverage, a swap
  inventory - never a report, an identity or a verdict;
  `tamperCollectedOwnership` and `rebindCollectedIdentity` exist only to show
  that the sealed boundary is not vacuous.

The four required counterexamples and their witnesses (unit suite
`storage-ownership`, 261 checks):

| Counterexample | Witness |
| --- | --- |
| an older ownership report carrying a newly issued collection identity | `an observation outside the interval of the pass that claims it is refused`, `an identity of another pass stamped onto this evidence is refused` |
| a previously collected report whose provider results are subsequently replaced | `provider results replaced after the pass finished are refused` |
| a refreshed report that has lost authoritative persistent identity | `the guard refuses a collection that lost its authoritative persistent identity`, `the refusal names the lost persistent identity`, `an identity minted outside the collection boundary seals no evidence` |
| a report collected before exclusive acquisition that nevertheless has a newer collection identity | `a pass that ran before the exclusive acquisition revalidates nothing` - the acquisition point is the issue instant of the pass (`issuedCount()` taken when the claim is made), never an ordinal read afterwards; `a pass older than the pass the guard acted on revalidates nothing` |

Positive and adjacent witnesses on the same boundary: `a newer finalised
collection revalidates the evidence`, `a refresh for another registration is
refused`, `the guard refuses when the subject cannot be acquired`.

No signing service, token registry or authentication subsystem was added. The

## 2. Maintenance authority

Reproduced counterexample: a maintenance window for device `8:16` previously
permitted the guard for `8:99` to reach device acquisition. It is now refused
at the authority boundary and the refusal names the device the window covers;
the witnesses are `the guard refuses a subject the maintenance window does not
name` and `a refused maintenance authority caused no collection` - the second
counts the collections the guard performed and shows that a refused authority
produced none, so no acquisition was reached. The scope document in that
witness is otherwise complete and unexpired; only the subject differs.

Corrections, each with the witness that pins it:

* Authority binds the actual selected subject, its registration, the
  operation and the policy version:
  `the declaration covers the subject, registration, operation and policy it
  names`, `a window issued for another registration does not survive the
  device being replaced`, `the refusal names the registration identity`,
  `a window issued under another policy version does not authorise`,
  `the refusal names the policy version`,
  `the guard refuses a policy version it does not enforce`,
  `the refusal names the policy version the guard enforces`,
  `a registration mismatch is refused`, `the refusal names the registration`.
* The current instant is obtained at the authority boundary, never asserted
  by the caller: the observation takes no instant argument and
  `observeMaintenance` reads the clock itself. Witnesses:
  `the maintenance declaration is read at the authority boundary`,
  `the authority boundary reads its own instant`,
  `the boundary instant is read from the clock of this process`.
* Timestamp semantics are validated: strict RFC 3339 UTC shape, an explicit
  `utc()` zone and range checks on month, day, hour, minute and second before
  the calendar is consulted. A minute of 99 is a refusal, not a defect - this
  was a live defect found while correcting the witness
  (`value out of range: 99 notin 0 .. 59` escaped from `std/times`), pinned by
  `a minute of 99 is not an instant`,
  `the refusal of a non-instant carries a reason`,
  `the refusal names the field that is not an instant`.
  Expiry is evaluated at the boundary instant:
  `an expired window does not authorise the subject`,
  `the refusal names the expiry`.
* The complete document contract is validated through the strict reader:
  `a scope document that is not strict JSON is malformed`,
  `a scope document of another schema version is not read`,
  `the document carries the policy version`,
  `a declaration that names no exclusion mechanism yields nothing`,
  `the refusal names the missing exclusion mechanism`.
* Maintenance authority is revalidated before consumer entry:
  `acquireDeviceHandle` re-observes the authority for every acquisition and
  refuses on any change, and `runGuarded` re-validates the sealed evidence,
  the authority and the capability; a capability offered to another operation,
  another subject, or a descriptor whose registration changed is revoked
* Operator-declared intent is distinguished from established exclusion. The
  document declares the exclusion mechanism it relies on
  (`exclusionMechanism`; `ironkeeper-admission-lock` is the mechanism this
  build names), and a scope file alone never establishes exclusion:
  `a scope file alone does not establish exclusion`,
  `the refusal says a scope file alone excludes nobody`,
  `the refusal says a scope file alone does not exclude competing consumers`.
* Canonical os-release identifiers replace substring matching of
  presentation text: `markerValue` accepts only a line that starts with the
  key followed by `=`, so `ID_LIKE` cannot answer for `ID`, and `PRETTY_NAME`
  is never read as an identifier. Witnesses:
  `the deployment is observed from the canonical identifier`,
  `presentation text that states no canonical ID establishes no deployment`,
  `the refusal says the marker states no canonical identifier`,
  `a host with no release marker has no established deployment`,
  `the refusal of an unobserved deployment carries a reason`,
  `an unqualified family is not a supported deployment`,
  `a qualified family is a supported deployment`,
  `the marker the identifier came from is recorded`.
* Because the admission-lock exclusion mechanism is **not implemented**,
  intrusive execution remains unavailable: with deployment, evidence and
  declared intent otherwise correct,
  `a scope file that relies on an exclusion this build does not establish
  leaves intrusive execution unavailable` refuses the intrusive operation.
  The kernel's exclusive claim and the admission lock remain prerequisites.

## 3. Provider authority

* The corrected `not_reported` default and the closed provider vocabulary are
  preserved: an unknown provider is refused, and
  `a missing required provider is indeterminate`,
  `an unsupported required provider is indeterminate` and
  `an unavailable provider is unresolved and not missing` still hold.
* The `extraProviders` merge path no longer lets an additional result replace
  an established core-provider observation: `the additional result did not
  displace the established one`, `the manifest names which outcome the
  collection observed`; a contradiction stays a contradiction -
  `a provider that reported contradictory outcomes is a contradiction`,
  `a provider that reported twice still leaves the obligation open`,
  `the contradiction leaves the collection incomplete` (suite
  `storage-provider-merge`, 17 checks).
* The three completenesses are separate derived facts, none supplied by a
  caller: `a pass that covered what it undertook is complete` (requested
  observation), `the ownership assessment of that pass is complete`
  (ownership assessment) and `the prerequisites of an intrusive operation are
  covered` (operation prerequisites). The closed sets are
  `activeProviders()`, `prerequisiteProviders()` and `passiveUndertaking()`;
  `reportUndertaking` can only narrow an undertaking, never make an
  obligation disappear from the assessment or the prerequisite completeness a
  consumer computes (`the manifest declares every required provider of an
  intrusive operation`, `an obligation this collection did not undertake is
  not reported`).
* An absent active ZFS provider does not permit a globally complete ownership
  assessment: `a passive inventory whose active ZFS membership is unobserved
  is indeterminate`, `the passive refusal names the unobserved active ZFS
  provider`, and only `a passive inventory on a complete ownership assessment
  is eligible` is eligible.
* Provider results are bound to the subject, registration and collection that
  produced them: the subject and registration are inside the digest, and
  `verifyCollected` refuses evidence whose subject or registration differs
  from the selected one (`a refresh for another registration is refused`).

  (`revoke`, `revoked`, `isAuthorized` in `guard.nim`), and
  `no capability was ever published` pins that an ungranted guard publishes
  nothing.

digest is an integrity check computed inside the collection boundary; it
authenticates nothing about the origin of the data.
