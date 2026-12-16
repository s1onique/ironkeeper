# Epic board

This board is the authoritative record of project work. It tracks what is
planned and what has been done; it is **not** a record of the state of any
storage device.

## Conventions

* **Status** is one of `planned`, `in progress`, `done`, `deferred`.
* **Evidence** links to the artefact that proves the status. A status of
  `done` without evidence is not `done`.
* **Next step** is the single most useful thing to do next. A board whose
  next steps are vague is a board nobody acts on.
* Completed ACTs and superseded decisions are **archived**, not deleted.
  History is evidence. See [Archive](#archive).

## Milestones

| Milestone | Scope | Status |
|---|---|---|
| M0 — Foundations | Architecture, contracts, CLI, tests, CI | **accepted** — the qualified commit `b85fa0bb9b7f50e3ce170cf6ab9ae776207a4336` passed all four CI jobs (runs `45935432045` and `45935427044`); the tree is identical to the current `main` (`c2c34e34721fced22080a3b6ead6d7c3c77041bd`), so M0 is accepted on the basis of the qualified identical tree. The later main-run failure (`45935586165`) was an external environment failure: the amd64 dependency installation step received HTTP 403 from `packages.microsoft.com`. The other three jobs succeeded. |
| M1 — Read-only inventory and SMART observations | Discovery, identity, SMART acquisition | **implementation repaired twice, live acceptance pending** — the amendment ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01 repaired the safety, attribution and observation-correctness defects of the implementation: the test seams are compile-time properties, the exit status uses the upstream bit definitions and the real numeric companions, the capacity arithmetic conserves every digit, the collection completeness follows the requested observation coverage, and the attribution is refused when the device disappears, is replaced, cannot be rediscovered or contradicts the tool. The live acceptance is executed by the operator against the qualified production artefact; the procedure is in `.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01/live-requalification.md`. The public-history privacy status is **unresolved** and needs an operator-authorised remediation. The follow-up ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01 closed the remaining concrete invariants of the same milestone: the evidence export is bound to verified directory handles with a bounded collision retry, a validated and atomically published manifest, a bounded launch handshake and reaping with an explicit unresolved state, a single continuation condition that prevents every subsequent active command after a refused attribution, the detection of a contradictory persistent identifier even when the serial number agrees, an acquisition completeness that follows the mandatory observation coverage with sticky failures, and protocol-specific identifier namespaces. The live acceptance is still executed by the operator; the procedure is in `.factory/evidence/ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01/live-requalification.md`. The follow-up ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01 corrected the unit-serial discovery that the operator found during the live acceptance: the serial number of a device is now taken from the observation that its **protocol** defines, the generic udev identifier of a SCSI unit is never taken as its manufacturer serial, a unit without a genuine unit serial reports the serial as unavailable, and two genuine sources of the unit serial that disagree are an explicit identity contradiction. The same ACT corrects the **wire format** of the cached vital product data page 0x80: the page carries a four byte header, the invented three byte header is refused, and the cached page is read independently of the udev record with a bounded read (ADR-0013). The native CI qualification of that subject is the run `46182873515` of the implementation head `e972c3a`, and the live acceptance is open; the procedure is in `.factory/evidence/ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01/live-requalification.md`. The follow-up ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01 separated the acquisition of a SAS device into protocol-specific profiles: the core SMART acquisition, the individually bounded extended observations and the SCSI capacity acquisition. Each scope owns its observations, its evidence and its completeness, a failing extended scope never removes the core observations, and the non-medium error count is recovered from the preserved original textual output (ADR-0014). The live acceptance of that subject is open; the procedure is in `.factory/evidence/ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01/operator-handoff.md`. The **coverage correction** of the same ACT corrected the requested observation coverage of the extended scopes, which no longer depends on the length of the normalised observation sequence; the wire format of the SCSI pending defect log, which is now a distinct exact nonnegative observation; the authority of an unsupported capability, which never overwrites a recorded failure and needs an exact recognized line of the original textual output; the provenance of the observations, which now carries the scope that produced them; the refusal of `--smart-extended` on a device that is neither a SAS nor a SCSI device; and the extraction of the non-medium error count, which no longer lets a structured count hide a malformed or a contradictory textual count. The record is in `.factory/evidence/ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01/coverage-correction.md`. The native CI run of that subject is `46202385534`. |
| M2 — Operational qualification daemon | Qualification profiles, assessment engine, job engine | **implementation partly delivered** — the SAS diagnostic protocol boundary is corrected and natively qualified at `16a2ab4` (ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01): the ten-byte LOG SENSE form, the closed command authority at the SG_IO execution boundary, fixed-format and descriptor-format sense decoding, the background-scan, enumeration, temperature, counter, self-test and completeness decoders, and serialisable command evidence. The service integration is landed and finalised at `83ef048`+W4: `service/executor.nim` owns a closed executor table that the worker consults before opening anything, `sas_diagnostics` selects the diagnostic executor and can never reach the surface reader, the terminal receipt is built by `service/diagnostic_receipt.nim`, and the report is reachable through `attestation.report` and the read-only receipt endpoint. The operation is unadvertised rather than partially exposed, no physical diagnostic command has been issued, and the physical operation still waits on an explicit operator decision. |
| M3 — Autonomous housekeeping and observability | Scheduling, metrics, production workloads | planned |
| M4 — Advanced lifecycle management | Admission, retirement, multi-host aggregation | planned |

## Epics

### IRK-01 — Architecture, invariants and ADRs

* **Status:** done
* **Priority:** P0
* **Dependencies:** none
* **Owning ACT:** ACT-IRONKEEPER-FOUNDATION-01;
  ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02 (CI gate authority)
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01/`,
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02/`
* **Acceptance criteria:** The nine subsystem boundaries are documented;
  ADRs 0001–0008 are accepted; the invariants and the threat model exist;
  proposed decisions are recorded separately from accepted ones.
* **Evidence:**
  [docs/architecture/overview.md](docs/architecture/overview.md),
  [docs/architecture/invariants.md](docs/architecture/invariants.md),
  [docs/architecture/threat-model.md](docs/architecture/threat-model.md),
  [docs/architecture/lifecycle.md](docs/architecture/lifecycle.md),
  [docs/adr/](docs/adr/),
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01/`
* **Next step:** Extend the ADR set when IRK-03 introduces the identity
  persistence format.

### IRK-02 — Strict configuration and report schemas

* **Status:** done (foundation and the current storage scope)
* **Priority:** P0
* **Dependencies:** IRK-01
* **Owning ACT:** ACT-IRONKEEPER-FOUNDATION-01 (foundation);
  ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02 (numeric contract, supported
  schema policy, report semantics, output contracts); future ACTs
  (storage contracts)
* **Note:** The status covers the configuration, report, error and version
  contracts and their runtime enforcement, **and** the storage contracts
  of the current M1 scope: `inventory.schema.json`,
  `device.schema.json`, `observation.schema.json` and
  `evidence.schema.json`. A future storage contract (for example a
  qualification-profile document) remains a separate deliverable and is
  **not** covered by it.
* **Acceptance criteria:** Configuration, report, error and version
  schemas exist at version 1, are Draft 2020-12, reject unknown
  properties, and are embedded byte-for-byte. Runtime validation is
  performed by the shipped binary. The mandatory safety values cannot be
  configured away. The storage contracts of the current M1 scope exist
  under the same rules and are validated independently in CI.
* **Evidence:**
  [schemas/v1/](schemas/v1),
  `src/ironkeeper/contracts/`,
  `src/ironkeeper/storage/documents.nim`,
  `src/ironkeeper/json/exactnumber.nim`,
  `tests/contract/schema_contract_tests.nim`,
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01/`,
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02/`
* **Next step:** Define the qualification-profile contract when IRK-08
  has a concrete profile to model. The numeric convention for byte
  counters beyond 2^53 is already decided and recorded in the
  architecture overview, and the storage contracts now follow it.

### IRK-03 — Linux discovery and persistent device identity

* **Status:** in progress (the current discovery scope is implemented)
* **Priority:** P0
* **Dependencies:** IRK-02
* **Acceptance criteria:** Devices are enumerated through sysfs and udev;
  each device gets a persistent identity record built from separate
  observations (WWN, serial, model, transport, topology); aliases are
  recorded; multipath aliases are reconciled; ambiguous identity prevents
  intrusive operations; identity verification binds to the opened handle.
* **Note:** The discovery, the identity reconciliation, the alias handling
  and the ambiguity refusal are implemented and tested. The serial number
  of a device is discovered from the observation that its **protocol**
  defines, and the generic udev identifier of a SCSI unit is never taken
  as its manufacturer serial (ADR-0012). The **handle-bound**
  identity verification is **not**: the tools are executed by pathname, so
  the pre/post identity checks do not eliminate every time-of-check /
  time-of-use race. The handle-bound authority remains a mandatory
  future gate (IRK-05/IRK-07). M1 introduces no durable identity
  registry and no persistent enrollment state.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01/`
* **Next step:** Specify the identity record schema and its persistence
  format, and the handle-bound identity authority. ADR-0003 fixes the
  rules; the format is still open.

### IRK-04 — SMART backend and protocol normalization

* **Status:** in progress (the read-only scope is implemented)
* **Priority:** P0
* **Dependencies:** IRK-03
* **Acceptance criteria:** `smartctl -x -j` output is captured and
  normalised; the `smartctl` exit-status bitmask is preserved as part of
  the observation, not collapsed to a boolean; SCSI protection and
  capacity discovery are available; observations distinguish observed,
  derived and unavailable values.
* **Note:** The read-only scope is implemented: the `smartctl` adapter,
  the exit-status bitmask, the SCSI capacity and protection decoder and
  the SAS, SATA and NVMe normalisation. The **self-test** operations are
  deliberately **not** implemented in M1: they are intrusive and belong
  to a later milestone with an ownership model. The amendment
  ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01 corrected the
  exit-status semantics to the upstream definitions, replaced the
  invented numeric companions with the real `KEY_s` and `KEY_le` ones,
  made the capacity arithmetic exact and made the missing protection
  evidence distinguishable from an observed disabled protection. The
  follow-up ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01 separated the
  acquisition of a SAS device into protocol-specific **profiles**: the
  core SMART acquisition (`smartctl -a --json=ov`), the individually
  bounded extended observations (`-l background`, `-l sasphy`,
  `-l defects`) and the SCSI capacity acquisition. Every scope owns its
  observations, its evidence and its completeness, and the scope records
  are published in the `acquisition_groups` member of the observation
  contract (ADR-0014). The non-medium error count, which the supported
  upstream versions print but do not publish in the structured part of
  their document, is recovered from the preserved original textual
  output.
* **Next step:** Implement the self-test operations in the milestone that
  owns the device-ownership model (IRK-05/IRK-06), with the fail-closed
  admission rules.

### ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01 — the SAS acquisition profiles

* **Status:** execution-complete with the **coverage correction**;
  verdict `IMPLEMENTATION_READY_OPERATOR_ACCEPTANCE_PENDING`. The native
  CI run `46202385534` of the implementation head `50643cc` succeeded on
  both architectures, with a successful validator qualification and a
  successful secret scan.
* **Owning ACT:** ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01
* **Scope:** Separate the core SAS/SCSI SMART acquisition from the
  capability-dependent extended observations. The core profile is
  `smartctl -a --json=ov`; the extended observations are separately
  bounded commands. Every scope owns its observations, its evidence and
  its completeness, and the scope records are published in the optional
  `acquisition_groups` member of the observation contract (ADR-0014).
  The non-medium error count is recovered from the preserved original
  textual output of the tool.
  The **coverage correction** of the same ACT replaced the
  sequence-length coverage by scope-specific coverage predicates, added
  the distinct pending defect observation, made the unsupported
  capability subordinate to every recorded failure, gave every
  observation the scope that produced it, refused `--smart-extended` on
  a non-SAS/SCSI device and corrected the two counterexamples of the
  non-medium error extraction.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01/`
* **Open:** the live acceptance is executed by the operator; the
  procedure is in
  `.factory/evidence/ACT-IRONKEEPER-M1-SAS-ACQUISITION-PROFILES-01/operator-handoff.md`.
* **Next step:** ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01, once the
  operator has accepted the qualified artefact.

### ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01 — the M1 repair

* **Status:** done (the implementation and the contracts); the live
  acceptance and the public-history remediation are open
* **Owning ACT:** ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01
* **Predecessor:** ACT-IRONKEEPER-READONLY-INVENTORY-01, independent
  review disposition `PARTIAL_INVENTORY`
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01/`
* **Acceptance criteria:** the production binary cannot activate the test
  seams; the backend execution preserves the stream identity and the
  deadline; the device disappearance and the device replacement refuse
  the attribution; a failed acquisition cannot claim complete evidence;
  the SMART exit bits and the numeric companions follow the upstream
  definitions; the capacity arithmetic conserves every digit; a missing
  protection field never becomes Type 0; the identity confidence and the
  namespace semantics are corrected; the evidence directory is owned
  atomically; the runtime output and the manifest are validated against
  the contracts before they are published.
* **Next step:** the operator requalification on the storage host
  (procedure in the evidence directory), and the operator decision on the
  public-history remediation. The successor ACT is
  ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01.

### ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01 — the M1 invariant closure

* **Status:** done (the implementation and the witnesses); the live
  acceptance and the public-history remediation are open
* **Owning ACT:** ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01
* **Predecessor:** ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01,
  independent review disposition `PARTIAL_INVENTORY`
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01/`
* **Acceptance criteria:** the evidence export retries the directory
  creation only on a name collision and only within a bound, and it
  propagates every other filesystem error; the artefacts are written
  relative to a verified directory handle, so that neither the parent
  nor the invocation directory can redirect them; the manifest is
  validated against its contract and published atomically; the launch
  handshake and the reaping of the child are bounded, and an unresolved
  child is reported as unresolved; a capture failure reaches the
  acquisition; a single continuation condition prevents every subsequent
  active command after a refused attribution, and a contradictory
  persistent identifier is detected even when the serial number agrees;
  an unfulfilled mandatory observation cannot yield a complete
  acquisition, and an explicit failure is sticky; the numeric
  normalisation conserves the companion consistency, and the identifier
  namespaces follow the protocol-specific representation of each
  identifier.
* **Next step:** the operator requalification on the storage host
  (procedure in the evidence directory), and the operator decision on the
  public-history remediation. The successor ACT is
  ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01, which inherits the
  corrected production authority boundaries and not merely a green CI
  badge.

### ACT-IRONKEEPER-M1-NATIVE-ABI-CORRECTION-01 — the M1 native ABI correction

* **Status:** done (the implementation, the witnesses and the native
  qualification); the live acceptance and the public-history remediation
  are open
* **Owning ACT:** ACT-IRONKEEPER-M1-NATIVE-ABI-CORRECTION-01
* **Predecessor:** ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01, independent
  review disposition `PARTIAL_INVENTORY`
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M1-NATIVE-ABI-CORRECTION-01/`
* **Acceptance criteria:** the filesystem flags come from the headers of
  the target platform and not from a table of numbers, so they are
  correct on every architecture by construction; the opened directory is
  verified through its descriptor; the evidence parent is trusted only
  when it is owned by the effective user and is not writable by the group
  or the other users; the artefacts are written relative to a verified
  handle and the manifest is published without overwriting an existing
  destination; the persistent identifier is reconciled in the namespace
  and the wire format of its own protocol - the SCSI logical unit
  identifier and the structured ATA world-wide name - and a contradiction
  refuses the attribution and stops every later command; the health of
  the device is separated from the completeness of the acquisition; the
  Linux NVMe identifier ABI is honoured and the composite fallback of the
  kernel is given no authority; the reaping of a child is bounded by a
  monotonic deadline, and the three distinct outcomes are witnessed
  separately; and two runs of a suite never share a temporary tree.
* **Next step:** the operator requalification of the corrected, natively
  qualified production artefact against the physical device, and the
  operator decision on the public-history remediation. The successor ACT
  is ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01.

### ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01 — the SAS unit serial correction

* **Status:** done (the implementation, the witnesses and the native CI
  qualification of the corrected subject, run `46182873515`); the live
  acceptance is open
* **Owning ACT:** ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01
* **Predecessor:** the entry head `7d29948` of the branch
  `act/ironkeeper-m1-invariant-closure-01`, independent review
  disposition `PARTIAL_INVENTORY`
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01/`
* **Acceptance criteria:** the serial number of a device is discovered
  from the observation that its **protocol** defines; the generic udev
  identifier of a SCSI unit, which is the world-wide name of the unit,
  is never taken as its manufacturer serial; a unit without a genuine
  unit serial reports the serial as unavailable and preserves its
  world-wide name; two genuine sources of the unit serial that disagree
  are an explicit identity contradiction; the cached page 0x80 is
  validated and never repaired; the ATA and the NVMe semantics are
  unchanged; and the continuation authority is unchanged. The cached
  page carries the **four byte header** of a vital product data page —
  the peripheral qualifier and device type, the page code, the two byte
  payload length and the payload — and the invented three byte header is
  refused rather than accepted as a compatibility format. The cached
  page is a kernel observation and is read independently of the udev
  record, with a bounded read.
* **Next step:** the operator requalification on the storage host
  (procedure in the evidence directory). The correction is recorded in
  [ADR-0013](../docs/adr/0013-four-byte-header-of-the-cached-vpd-page.md).

### IRK-05 — Safety and device ownership detection

* **Status:** implementation partial; native qualification green; operator acceptance pending
* **Priority:** P0
* **Dependencies:** IRK-03
* **Acceptance criteria:** Mounted filesystems, partitions, swap, device
  mapper, LVM, MD RAID, ZFS membership, multipath and open handles are
  all accounted for; unavailable or incomplete ownership evidence is
  treated as "not proven unused"; intrusive operations require proof.
* **Delivered by ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01:** the
  ownership-evidence model with its scoped statuses, the canonical
  block-device dependency graph, the mount namespace and swap providers,
  the operation-specific policy, the advisory preflight and the
  invocation-scoped guard. The passive ownership and preflight commands
  are public. The decision and the separation of ownership, eligibility
  and execution authority are recorded in
  [ADR-0015](../docs/adr/0015-ownership-evidence-and-operation-eligibility.md).
* **Delivered by ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-01:**
  the explicit closed provider manifest with the **derived** completeness
  of a collection, the native device-handle ABI (typed output pointers,
  full-width disk sequence, the errno of the failure boundary and the
  geometry), the guard that binds the intent to the selected subject,
  registration and policy version and publishes an opaque capability only
  after its own post-acquisition revalidation, the descriptor-verified
  metadata probe, and the preservation of the unreadable, missing and
  malformed provider states. The residual-signature recogniser no longer
  carries the authority of an absence: a completed probe leaves the
  obligation **unsupported**.
* **Delivered by ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02:**
  the guard no longer accepts authority that a caller asserts beside the
  evidence. The identity confidence and the residual-metadata obligation are
  read out of the collection; the closed provider manifest declares every
  intrusive obligation and gives an obligation nobody answered its own
  state (`not_reported`), so a contradictory double report resolves nothing;
  every collection pass carries an **issued collection identity**, and the
  post-acquisition revalidation refuses a pass that this process did not
  issue, that names another subject or registration, or that is **not newer**
  than the pass the guard started from — a replay of an earlier collection
  cannot satisfy the revalidation requirement; the deployment of the host
  and the maintenance window of the subject are **observed** (release
  markers, and a strict-JSON scope document that names canonical device
  numbers) and both fail closed; the capacity and both sector sizes of the
  subject are **mandatory** and are verified against the descriptor with
  the widths the kernel answered with; and the capability is bound to the
  granted operation, subject, geometry and collection, is single use, and
  is revoked deterministically when the invocation terminates. The native
  device-handle witnesses are split into a platform-independent half that
  pins the width contract and the mandatoriness of the geometry on every
  platform, and a Linux half that compares the observations with the
  kernel's own statements of them (the sysfs `dev` attribute, `uevent`
  `DISKSEQ`, the queue block-size attributes) recorded by CI independently
  of Ironkeeper; the mandatory mode of that witness fails when the fixture
  of the invocation is absent, and CI proves that refusal. The decision is
  recorded in
  [ADR-0016](../docs/adr/0016-collection-identity-and-observed-scope-authority.md).
* **Delivered by the AMENDMENT-02 continuation:** the collection authority
  is now owned by the production guard rather than asserted beside it. A
  collection pass is **begun and finalised inside a private boundary**: the
  pass mints its identity from the clock of the collecting process, digests
  the content it produced, and refuses any report whose content no longer
  matches the digest its own identity binds or whose observations fall
  outside the interval of the pass that claims them. Finalised evidence is
  handed to consumers only as a **sealed** reference: the public execution
  interface cannot mutate it, and the four counterexamples the amendment
  names — an older report carrying a newly issued identity, a collected
  report whose provider results are replaced afterwards, a refreshed report
  that has lost authoritative persistent identity, and a report collected
  before the exclusive acquisition that nevertheless carries a newer identity
  — are each reproduced and refused. Maintenance authority is now matched to
  the **actual** selected subject, registration, operation and policy
  version, its timestamps are parsed as instants and range-checked rather
  than compared as text, and its current time is read at the authority
  boundary instead of supplied by a caller; an operator-declared window is
  recorded as an **intent**, and a scope file alone never establishes the
  exclusion of competing consumers. The additional-provider merge path can
  no longer overwrite an established core-provider observation, and
  requested-observation, ownership-assessment and operation-prerequisite
  completeness are three distinct derived values, so an unobserved ZFS
  membership never yields a globally complete assessment. The cleanup step of
  the kernel qualification **fails** on unresolved loop ownership. Ownership
  and preflight invocations now publish an **evidence bundle**
  (`--evidence-dir`) through the same production bundle boundary the
  acquisition command uses: the published document, the evidence records as
  the collection pass finalised them, and the identity of that pass including
  the digest of the content it binds. Publishing that identity is not
  authority - the preserved preflight still reads `denied` with
  `execution_authority: not_granted`.
* **Open:** the amendment's mandatory multipath and raw-consumer exclusion model
  is **absent**, and the provider that answers the residual LVM, MD and ZFS-label
  obligations - a narrow libblkid low-level probe over the descriptor the guard
  verified, integrated in continuation C - has never executed on a Linux host, so
  none of those obligations has a native outcome to read. An
  absent or unexecuted required provider is an incomplete obligation, so the intrusive
  eligibility is **indeterminate** and not available. The **active** ZFS
  membership is no longer absent: `storage/ownership/zfsstatus.nim` invokes the
  qualified `zpool status --json` interface (a document whose `output_version`
  names command `zpool status` at version 0.1) once per collection pass,
  `storage/ownership/zfsdocument.nim` decodes that versioned document and
  `storage/ownership/zfsmembership.nim` binds every published member to the
  device its path actually resolves to - block-device node, device number,
  block-graph node, fresh `dev/block/<major>:<minor>` link and persistent
  identity - and never to its basename. It belongs to the passive undertaking,
  so a collection that did not observe it has no complete ownership assessment,
  and a backend that was unreachable, that refused the interface or that
  answered undecodable output leaves the obligation open instead of reporting an
  absent pool. The kernel kstat tree is no longer consulted: a host with
  imported pools can publish no relevant kstat row, so a false complete negative
  was the easiest failure that provider could reach. The residual-signature
  provider is no longer absent in source: continuation C retires the handcrafted
  recogniser and probes through libblkid over the descriptor the guard verified,
  but no Linux build of it has ever executed, so it stands implemented and
  unqualified. The only exclusion this build establishes is the kernel's exclusive
  claim (`kernel-exclusive-claim`) on a descriptor it holds; a scope file alone
  never excludes competing consumers and no broader admission mechanism
  exists, so intrusive execution remains
  unavailable. The native kernel block-device qualification of the
  descriptor path is prepared, **mandatory** with independent kernel
  expectations and a qualifying cleanup
  (`.github/workflows/kernel-qualification.yml` and the
  `storage-devicehandle` witness) but **not executed**: no CI run exists
  for this subject, because the workspace cannot push and no run was
  submitted. The native discriminators that need a Linux runner — actual
  permission refusal, descriptor inheritance across exec, the C memory
  boundary, a successful guarded no-op consumer and revocation of an
  acquired descriptor — remain open and are listed one by one in the
  evidence. The
  operator live acceptance on the storage host
  (`LAB-IRK-OWNERSHIP-SAFETY-01`) has not been executed.
* **Delivered by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 (continuations A–C):**
  the production observation environment is derived from the trusted execution
  context — an incoming document cannot name an observation root, arbitrary root
  substitution lives only behind a compilation boundary the production artifact
  does not honour, and host visibility short of the required roots reports
  incomplete coverage instead of minting authority
  ([ADR-0017](../docs/adr/0017-production-collection-authority-from-own-observations.md),
  amended); selection authority is a constraint the operator states plus a fresh
  observation the collector makes, reconciled **before** any active backend, so a
  major:minor reused by another device is refused with the probe invocation count
  at zero; one eligibility evaluator owns the initial evaluation, the
  post-acquisition revalidation and consumer entry, deriving its decision from the
  sealed collection rather than caller-supplied fields; the observation interval is
  reconciled at its end and an unsuccessful pass leaves no reusable pending
  authority. The ZFS provider now accounts topology by the members it reaches
  rather than by a root count, keeps path association distinct from persistent
  membership (with the `vdev_ashift`-as-persistent-identity counterexample refused
  and the substitution witness refusing to fabricate definitive membership), where the
  `devid` property has now been read on a real imported pool and qualified as a
  transport-dependent udev by-id alias with partition scope — absent on NVMe-leaf vdevs, and
  never the disk's world-wide identifier, which lives only as `0x…` in udev and `naa.…` in
  sysfs — so it is treated as optional alias evidence and definitive persistent membership
  stays unestablished,
  reconciles fresh registration with validated partition ancestry, and no longer
  infers subsystem absence from an incomplete procfs enumeration. Residual
  signatures are now recognised by **libblkid probed over the descriptor the guard
  verified**: the handcrafted recogniser is retired, the absence of the library is
  reported as unavailable rather than as a completed negative, and no interface
  that writes metadata is imported. The loop teardown oracle was corrected from
  "the device node is gone" to "the association this invocation created is gone".
  The three **active-stack** obligations (`lvm_active`, `md_active`, `multipath`) are now
  reported from the enumeration of the subject's consumers with **per-consumer attribution**:
  an MD consumer is attributed by its `md/level` attribute — the `md_array` evidence category
  existed in the vocabulary but was produced by nothing — a device-mapper consumer by its uuid
  family, and every complete row states the observation it rests on. A device-mapper consumer
  outside the attributed families (dm-crypt, dm-verity, a thin or cache target) makes all three
  obligations partial and names the consumer, because while such a relationship exists the
  absence of an LVM, MD or multipath relationship is not established.

* **W1 closed (continuation C, source-and-compilation boundary).** W1A–W1D are
  witnessed at the final tested subject, and the closure rests on **witnesses**, not
  on a claim. W1A: the production `CollectionRequest` carries no observation roots at
  all — the field exists only under `ironkeeperTestSeams` — so the boundary is a
  **type** boundary and `tools/gate_production_authority.sh` refuses the injection at
  **compile time** (`undeclared field: 'roots'`), while its second phase proves the
  test-enabled build still accepts a qualified synthetic environment (the positive
  control that stops the gate from passing on a probe that failed to compile for any
  reason). A production CLI returns the host roots and cannot mint host execution
  authority from a fixture host, and a restricted host view establishes no host-wide
  coverage (`establishesHostCoverage` requires `visibilityScope`). W1B: the request
  carries **constraints** (`expectedRegistration`, `expectedIdentityKind`,
  `expectedIdentityValue`) and never assertions; the authorized selection is
  reconciled against the collector's own fresh observations at **three** points, all
  before any active backend, and the mandatory counterexample — the CLI selects the
  device at 8:16, the operator authorizes its metadata read, the device disappears
  and another inherits its number — is refused with **no collection pass minted, no
  digest, no sealed report and `metadataprobe.probeInvocationCount() == 0`**, with a
  positive control entering the backend exactly once so the zero count is not
  vacuous. W1C: `assessEligibility` is the **single** operation-specific evaluator
  at initial evaluation, post-acquisition revalidation and consumer entry, deriving
  its decision from the fresh sealed collection rather than from stale CLI fields or
  caller-supplied booleans, and all seven mandatory discriminators are live witnesses
  exercised through the real `runGuarded` consumer. W1D: the subject is reconciled at
  the **end** of the observation interval before sealing, an unsuccessful pass leaves
  no reusable pending authority, every opened descriptor has one responsible owner
  with guaranteed cleanup on completion, refusal and exception (a consumer that
  raised left no descriptor behind), and positively established findings survive a
  later acquisition failure.
  This closure is a **source-and-compilation boundary** and claims nothing native.

* **A real defect this continuation found and fixed.** The working tree carried an
  **uncommitted** modification to `storage/safety/maintenance.nim` that replaced the
  maintenance-window subject check `if scope.subjectKey != subject:` with
  `if false:`, disabling the guard's maintenance-authority subject boundary: a window
  issued for one device was carrying the guard to the acquisition of a **different**
  device. Executed evidence before the fix was `FAIL storage-ownership (5 of 396
  checks failed)`, including `a refused maintenance authority caused no collection:
  expected 18 but got 19` and `expected the guard never reached the descriptor for a
  subject the window does not cover`. The check was restored and the file returned
  to its committed state — no safety check was weakened in the published branch and
  the recorded history was never altered — after which the suite passes at `ok
  storage-ownership (396 checks)` and `ok unit-suites`.

* **W2 source-verified; W2 native still open.** The `zfsstatus.nim` /
  `zfsdocument.nim` / `zfsmembership.nim` decomposition is kept. W2A: the
  published-root count is replaced by **descendant-membership accounting**
  (`accountSubtree`), and all six mandatory counterexamples are live witnesses — a
  good populated pool plus a second pool with a childless root, valid branches plus
  an empty structural branch, recognized allocation classes with malformed
  containers, missing mandatory data topology, contradictory leaf and structural
  shapes, and unknown relevant topology alongside valid members — each lowering the
  coverage while conserving the valid positives of unrelated branches and pools.
  W2B: the vdev property interface was investigated against the **real producer**
  (`zfs-2.4.2-pve1`), not assumed; `devid` is qualified as a transport-dependent
  udev by-id alias with partition scope, absent on NVMe-leaf vdevs and never the
  disk's world-wide identifier, so it is optional alias evidence and **definitive
  persistent membership stays unestablished**; the four outcomes (unresolved member,
  current path association, reconciled membership, contradictory association) are a
  typed vocabulary and no build of this project reaches `maReconciled`. The
  mandatory substitution witness moves a published path onto the other disk's
  partition, confirms it lands there, keeps three blockers on the substituted member
  and zero on the unaffected disk, and refuses to fabricate definitive membership.
  W2C: fresh registration is reconciled through the graph's `partition_of` edge with
  validated partition ancestry, and the **captured backend artifact is now
  referenced by its digest** — taken over the stdout exactly as received, not over a
  re-serialisation of the decoded document, and published as an integrity check
  rather than as a proof of provenance. W2D: no unsupported inference of ZFS absence
  from an incomplete procfs enumeration; the six backend states are distinct and
  ranked, and a qualified empty inventory is preferred over an inference.
  **This is a source-level verdict only: no native ZFS qualification is claimed and
  the W2 native tier remains outstanding.**

* **libblkid provider coverage, precisely.** The narrow libblkid adapter is
  integrated through `metadataprobe.nim` over the already opened, verified read-only
  descriptor: `blkid_new_probe()` plus `blkid_probe_set_device(pr, fd, 0, 0)` bind
  the probe to the descriptor the guard verified. `blkid_new_probe_from_filename` and
  `blkid_probe_open_device` are never called, the pathname-based `blkid` CLI is not
  the provider, the device is never reopened through an alias, and
  `blkid_do_wipe`/`blkid_wipe_all` are referenced nowhere. The eight typed outcomes
  map **totally** onto the provider outcome and the coverage status; a negative
  establishes only the absence of recognized signatures **under the qualified
  probing configuration** and never that the medium holds no data, no proprietary
  metadata and no residual ownership outside that detector set; the recognised
  formats are separated into their own categories (partition table, filesystem
  signature, ZFS label, LVM PV, MD member, swap) and residual metadata is not
  evidence that the corresponding subsystem is active. The handcrafted recogniser is
  **retired** with no unqualified fallback. The execution is bounded by an
  invocation-owned worker whose expiry is reported as `bkUnresolved` — never as a
  negative, never as a cancellation — and the descriptor is not closed underneath it.
  A missing or incompatible library is reported as **unavailable**, never as a
  negative signature observation.

* **Native qualification is green (continuation C, superseding the state below).**
  The prepared jobs have run to a **terminal conclusion** on native runners, and
  every job succeeded: `ci` run `47604897972` and `kernel-qualification` run
  `47604898018`, both at subject `ed26173`, both `completed` / `success`. The
  `libblkid provider` jobs `145941177589` (amd64) and `145941177573` (arm64) passed
  every substantive step, including **"Verify the linkage of the produced
  artefact"**, **"Run the native libblkid witnesses"** and **"Release the
  invocation-owned device"**; the `kernel device-handle ABI` jobs `145941177512`
  (amd64) and `145941177691` (arm64) passed including **"Verify the allocation
  identity"**, **"Record the independent expectations of the fixture"** and **"Clean
  up the invocation-owned block device"**. The native device-number ABI is therefore
  qualified against **independent kernel-produced expectations** (sysfs `dev`, the
  `uevent` `DISKSEQ`, the queue block sizes and the sysfs sector count), and the
  mandatory negative control — the same binary with the fixture removed — still
  fails as it must. The `build and test`, `secret scan` and `validator
  qualification` jobs also succeeded on both architectures.
  The two corrections that made this green are recorded in the history below: the
  library-absent type-check needed `-d:ironkeeperTestSeams`, and the native jobs
  needed `libpcre3`, which the witness binary **dlopens** at module init.
  The **`zfs-label` row remains a declared gap** — the authorised runners carry no
  ZFS kernel module — and is reported as `not-executed` with its declaration rather
  than as a passed row.

* **The loop teardown oracle, corrected.** Both oracles — the kernel job's step 11
  and the libblkid job's release step — now judge the **association**, never the
  node: the allocation identity is verified before use *and* again before
  teardown, an unresolved ownership **fails the job** rather than detaching
  somebody else's device, and only the invocation-owned association is detached.
  Successful teardown means the owned backing association disappears within a
  bounded observation interval; a persistent `/dev/loopN` node is **not** a cleanup
  failure, because a detached loop node still answers with an **empty** backing
  file.

* **Verification on the final subject (continuation C).** The **complete** mandatory
  mutation inventory — every mutation in the repository, not a selected phase —
  executed on the final tested production subject and passed: **44 mutations, zero
  failures**, verdict `gate: PASS storage-non-vacuity`, ending in its own restore
  proofs (`the shipped binaries are the restored ones`, `the restored implementation
  is green`). Every repository-owned gate passed on the same subject: build/test,
  test isolation, fault injection (every injected fault detected), schema drift,
  remote schema integrity, the requalification decision, production authority in
  both directions, CI bootstrap, the **secret scan** (257 commits, no findings) and
  the **independent schema validator** — the last two each after an explicit
  fail-closed refusal while the tool was absent. The production artefact contains
  **no authority-injection test seam**: the fixture-scope field, the fixture
  publication entry point, the seam marker and the fixture backend injection are all
  absent from the binary, and the `production-authority` gate refuses the injection
  at compile time.
  A **killed** gate run is not evidence: the first attempt was terminated at 34 of
  44 mutations and left `collect.nim` mutated, which was restored immediately before
  anything else, and the gate was re-run from the beginning.
* **Qualified (continuation C, earlier checkpoint — superseded by the green native
  qualification recorded above):** the repository gates that can reach a verdict on
  this workstation pass on the final subject — build/type-check/unit/contract/
  integration with test isolation, the production-authority gate in both
  directions, schema drift and remote schema integrity, fault injection (21/0), and
  the full mutation inventory at 43 phases, 45 `gate: ok`, zero `gate: FAIL`, ending
  in its restore proofs. The independent schema validator and the pinned secret
  scanner run and pass with the versions CI pins, each after an explicit
  fail-closed refusal while the tool was absent. **At that checkpoint, native CI had
  executed and it was not green**: the branch was published (`10db553`, `6297e7d`, `519cb65`) and read to terminal
  conclusions. Two `libblkid-qualification` failures turned out to be **CI oracle defects** and were
  fixed with measured differentials — `nm -D` names shared-library symbols with their version tag, so
  the anchored symbol pattern matched nothing; and the library-absent type-check omitted
  `-d:ironkeeperTestSeams`, without which the unit suite cannot compile at all (81 `Error:` lines
  without, 0 with). After both corrections the libblkid job passes, on `ubuntu-24.04` **and**
  `ubuntu-24.04-arm`, the header compile, the artefact linkage read-back and the owned loop-device
  allocation — so the dependency contract and the linkage are now observed natively — while
  `Run the native libblkid witnesses` fails on both architectures, its mandatory-mode refusal row is
  skipped, and the `kernel-qualification` device-handle witnesses fail on both architectures at every
  commit including `main` (`46614039997`, `46835339410`, `46836980256`, `46838309901`, `46841873358`,
  `46843896812`, `46845859272`, `46847970951`). Both failures are now **attributed**, not merely
  recorded: the native jobs never installed `libpcre3`, which `docs/architecture/overview.md` already
  documents as a runtime dependency because the pinned schema validator imports `std/re` and Nim's PCRE
  binding **dlopens** `libpcre.so(.3|.1|)` at module init. Ubuntu 24.04 images (amd64 and arm64) carry
  PCRE2 only, so both witness binaries exited during initialisation with `could not load:
  libpcre.so(.3|.1|)` after printing nothing — which `ldd` could never show, since link closure is not
  dynamic-load closure. The step bodies became readable without a credential by emitting the witness
  status and log tail as job **annotations** (`/check-runs/{id}/annotations` answers unauthenticated
  where `/jobs/{id}/logs` answers 403); that change also removed a dead `status=$?` under
  `set -euo pipefail` and a `tee` that masked the witness exit status. The PCRE install plus a
  fail-closed `ldconfig` check is published for both native jobs; no native witness row has passed yet,
  so producer-created LVM/MD/ZFS-label fixture rows remain unpassed and the ZFS label row stays a
  declared gap. No gate was weakened. Board status remains **PARTIAL_OWNERSHIP_SAFETY**.

* **Terminal state of continuation C (this session, subject `5c5ece1`):** the branch was
  published and both native workflows were **read to a terminal conclusion** — `ci` run
  `47554831413` and `kernel-qualification` run `47554831433`, both `completed`, both
  **failure**. Three things moved, and one did not.
  1. **The PCRE startup death is fixed.** The native witnesses no longer die during module
     initialisation: the libblkid witness produced 12 log lines instead of 2, so it starts,
     links `libblkid.so.1` and reaches the fixture work.
  2. **The native device-handle ABI witnesses now pass.** `kernel-qualification` steps 9
     (`Run the native device-handle witnesses`) and 10 (`Prove that the mandatory
     qualification refuses an absent fixture`) **succeed on amd64 and arm64** — the first time
     these witnesses have reached a conclusion at any commit of this branch. They previously
     failed because the witness ran unprivileged against a root-owned `0600` loop node and
     could not open its own fixture. That job now fails only at **step 11, teardown**, whose
     reason is not observable because the step emits no `::error::` of its own.
  3. **`build and test`, `validator qualification` and `secret scan` all pass** on both
     architectures at this subject.
  4. **The libblkid native witnesses still do not pass**: step 13 fails on both architectures
     with `exit=139` — a **SIGSEGV** inside the run, not a missing runtime — and all four
     promised rows are unanswered. The crash is **not attributed**.

  Two production defects in the emitted boundary were corrected and validated locally
  (`blkid_get_library_version()` returns a version code, not a status, so every linked build
  previously reported no version and no negative was bound to its detector set; and the inner
  boundary status was conflated with the library's probing code, so a boundary that failed
  *before* probing read as "the library recognised something"). The first correction made a
  previously **dead** code block live, and that block stores `version[0]` / `date[0]` **before**
  the null guards that immediately follow them — a real ordering defect, recorded as the
  leading hypothesis for the SIGSEGV and **not** as an attributed cause.

  The four obligations `zfs_residual_label`, `lvm_residual`, `md_residual` and
  `raw_consumers` remain **declared in the vocabulary with no construction site**
  (`providers.nim:88-94` holds nothing but their names). No provider's silence is treated as
  another provider's finding, so the passive assessment is not complete merely because the
  residual-signature provider answered. The full mutation inventory has **not** been run
  against this final subject. No gate was weakened, `main` was not advanced, and board status
  remains **PARTIAL_OWNERSHIP_SAFETY**. IRK-06 stays blocked.

* **Qualified:** the mandatory mutation inventory is 38 cases, each with its
  exact source anchor and named witness, written down before any further edit
  (`recovery/mutation-inventory.md`); every anchor was counted in the committed
  file it targets (`38` checks, none matching other than exactly once). The gate
  was then run **once** against `46483b8b19d1b0431df890299c4dc49576a74d72` in a
  clean clone: 40 `gate: ok` lines (38 cases plus `restored-binaries` and
  `restored-implementation`), zero `gate: FAIL`, `gate: PASS
  storage-non-vacuity`, every case failing on the witness it names, and the clone
  reporting no modified source afterwards. The authoritative build, type-check
  and test gate passes at the same subject.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-01/`
  and `.factory/evidence/ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-02/`

* **Delivered by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 (continuation D):** the
  four obligations that had **no construction site** now have one.
  `zfs_residual_label`, `lvm_residual` and `md_residual` are answered from the
  **same** descriptor-bound libblkid acquisition as the generic
  `residual_signature` provider — the medium is scanned **once** and the
  recognised candidates are routed to the obligations they satisfy, so three
  separate scans of the same medium can neither be redundant nor disagree.
  `raw_consumers` is a new provider that enumerates procfs, reads the device
  number of every block-device descriptor from the descriptor's own `fdinfo`,
  binds it to the registration the graph established, and propagates the
  ownership through the **canonical** dependency graph — no parallel device
  dependency graph was introduced. Each of the three residual providers
  distinguishes a positive finding, a qualified negative, an ambivalent or
  conflicting acquisition, an incomplete acquisition, an unavailable library,
  an unsupported or unqualified detector and a probe that was not requested; a
  positive signature stays a blocker even when a later failure withholds the
  answer to another obligation; and no residual provider claims that a
  subsystem is **active** because a signature was found. The **handcrafted
  signature recogniser stays retired** — the only detection path is the one
  libblkid backend.

  A **defect the witnesses found and fixed**: the first implementation derived
  a detector's *qualification* from what the current acquisition had produced.
  A negative acquisition produces no candidate at all, so every detector looked
  unqualified and a negative answer was reported as "this build cannot answer"
  — the exact conflation the ACT forbids. Qualification now comes from the
  library's own published format vocabulary, read back through the boundary
  and verified against the header the boundary is compiled against.

  The **invocation-owned admission reservation** is new: it binds the
  canonical device number, the whole disk and the registration, so a device
  cannot obtain a second reservation merely because its pathname changed or
  because it is reached through its partition; it lives in a trusted
  directory opened with `O_DIRECTORY` and `O_NOFOLLOW` and verified with
  `fstat`, and every operation on it is relative to that handle, so no
  pathname can be substituted between the check and the use; contention is
  **fail-closed**; and the release is deterministic — the holder unlinks its
  own file and no other invocation's reservation is ever removed. The
  unresolved libblkid worker keeps its descriptor and the reservation, is
  never reported as cancelled, is bounded, and is released only once the
  worker is known to be done.

  The mutation runner now mutates **only** inside an invocation-owned
  disposable source tree: the operator's working tree is never mutated by
  qualification, a cancelled run cannot leave a weakened implementation
  behind, a build output from a mutated implementation cannot replace an
  accepted one, and cleanup touches only the invocation's own files. The
  interruption witness places the interruption while a mutation is genuinely
  in flight — a run interrupted *before* the first mutation would leave the
  tree unchanged whichever tree the mutation targeted, and would prove
  nothing.

  The raw ZFS backend artefact is now **retained** in the invocation-owned
  evidence bundle, so the digest the collection published can be checked
  independently: the bundle writes the bytes and computes its own digest over
  them. The expected-digest witness pins the digest to the published SHA-256
  of the empty string, rather than showing only that two inputs produce two
  different digests.

  The **guarded capability lifecycle** is now qualified over a real device
  and not only over synthetic seam observations: the native witness drives the
  real guard boundary over the invocation-owned fixture, with no seam
  observation in it, and the two prerequisites the fixture needed were found
  by reading the production source — an authoritative persistent identity,
  which a loop device does not carry, and the residual-signature backend,
  which the kernel job was not linking.

* **The supported operational threat model, explicitly.** The kernel's
  exclusive claim on the opened descriptor excludes the device's **other
  users**; the admission reservation coordinates **this programme's own
  invocations**. Neither is a universal exclusion: a process that never opens
  the device is not excluded by the claim, a process that never looks at the
  lock file is not excluded by the reservation, and the operator's exclusion of
  other consumers is outside this build entirely. A completed raw-consumer
  observation is a point-in-time view of a moving host and does not establish
  that a device has no consumer. **An operation whose safety depends on
  excluding a consumer this build cannot reach stays unavailable**; the
  operator's declaration of intent through a maintenance scope document is
  not an exclusion, and no report may be read as one.

* **Outstanding obligations (continuation D, as observed).**
  1. The **native** fixture rows of the residual providers — the blank
     fixture, GPT and MBR, a filesystem signature, swap, an LVM physical
     volume, MD metadata, the ZFS residual label, multiple or conflicting
     signatures, a positive finding followed by an incomplete acquisition, a
     missing detector capability, an unavailable backend and an unexpected or
     wrong signature type — belong to the authorised native CI environment.
     The `zfs-label` row **remains a declared gap** and must stay visible as
     a coverage gap; a green job that permits a declared missing witness is
     not proof that the missing witness ran.
  2. The **native ZFS qualification** stays `NATIVE_ZFS_QUALIFICATION_PENDING`:
     it needs a Linux runner with the OpenZFS kernel module loaded, an
     imported pool whose members resolve to real devices, and a `zpool` whose
     `zpool status --json` speaks the qualified interface. No pool may be
     created or modified on the operator's Proxmox host.
  3. The **native guarded capability lifecycle run** over the
     invocation-owned device, with the synthetic persistent identity the
     workflow now publishes, is pending on the authorised Linux runner.
  4. The **full mutation inventory** has to be executed **once** on the final
     implementation subject, in an isolated source tree, and every repository
     gate has to run at that same subject. The predecessor's 44-mutation pass
     was executed at an **earlier** subject and is not a result for this one.
      **Observed at `f6a8464`:** the mandatory repository gates are **green**,
      but the complete mutation inventory reached a terminal verdict of
      `gate: FAIL storage-non-vacuity: failed mandatory step(s):
      acquisition-separation scope-coverage production-seam` — the three
      failing witnesses share one symptom, the disposable source tree did not
      produce the binary, so the **root cause is unproven** and the campaign is
      recorded as **INCOMPLETE**, never as a pass. The 27 witnesses that did
      run each failed for the expected reason, both restoration checks passed,
      and the primary working tree was verified untouched before and after the
      run. **The complete campaign is deferred to native CI**, where the
      disposable tree, the toolchain and the temporary-directory lifetime are
      under the runner's control.
  5. The **operator acceptance** (`LAB-IRK-OWNERSHIP-SAFETY-01`,
     `docs/labs/LAB-IRK-OWNERSHIP-SAFETY-01.md`) is prepared and **not
     executed**. The operator owns the execution on the Proxmox host; this
     continuation does not run it over SSH and it authorises no intrusive
     operation.
  6. The **durable recovery of an unresolved worker across a process restart**
     remains **IRK-06** and is deliberately not started here.

  7. The **secret scanner's provenance** is **unqualified**: gitleaks was
     installed with `GOSUMDB=off`, so the normal Go module checksum
     verification was **not** established. The observed scan result (271
     commits, no leaks found) is preserved; the scanner itself must be
     qualified through a trusted pinned distribution or through CI before the
     scan is treated as authoritative.
  8. Two **separate follow-up findings** are recorded and deliberately not
     remediated inside this ACT: the **mutation campaign's performance**
     (the unit suite costs ~15.7 s per run and the gate has 42 build+suite
     phases, ~1700 s+, beyond a workstation foreground budget) and the
     **excessive background polling** during qualification.

* **Terminal disposition of continuation D: `PARTIAL_OWNERSHIP_SAFETY`.** The
  parent ACT's mandatory production obligations are implemented and their local
  witnesses are green, but the complete mutation inventory has no successful
  terminal verdict, the native qualifications carry no run identifier at
  `f6a8464` (the predecessor's green native run is at `ed26173`), and the
  operator acceptance has never been executed. The disposition is not weakened
  to manufacture closure.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-D/` — the
  authoritative index (`evidence-index.md`) and one file per obligation:
  `w1-mutation-isolation.md`, `w2-residual-providers.md`,
  `w3-raw-consumers.md`, `w4-admission-lock.md`,
  `w5-zfs-artifact-custody.md`, `w6-guard-lifecycle.md`.

* **Corrected by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E (continuation E).**
  Five bounded defects were repaired, each pinned by a witness that runs
  through the production path, and each committed separately from the
  evidence:
  * **W1** (`9fa2a1f`) — the three failing integration mutation phases failed
    because the gate produced the mutated executables under `$WORK` while the
    compiled-CLI suites resolve them from `$SOURCE_TREE/build/`. The
    executable-location contract is now written once, inside the disposable
    copy. All three phases (`acquisition-separation`, `scope-coverage`,
    `production-seam`) now fail for their intended behavioural reason and
    `gate: PASS storage-non-vacuity`; zero logs contain
    `expected the binary under test exists`.
  * **W2** (`a690acd`) — the reservation keeps its lock file instead of
    unlinking it, takes its location from the trusted environment, is
    mandatory for every guarded operation, binds the whole disk derived from
    the observed canonical graph (refusing an unresolved parent
    attribution), verifies the trusted directory's owner and permissions,
    opens the lock file with `O_NOFOLLOW` and verifies the opened object,
    closes every intermediate descriptor, distinguishes contention from
    other locking errors by errno, tolerates a concurrent `mkdirat`, refuses
    an incomplete record, and releases what it acquired on every failure
    path.
  * **W3** (`ab4b6d2`) — `reclaimUnresolvedProbe` no longer treats a job token
    as an observation of completion; a revoked capability keeps the
    descriptor and the reservation while `descriptorInCustody` holds, and the
    capacity bound is answered in one place.
  * **W4** (`c80c548`) — the detector set comes from
    `blkid_superblocks_get_name` and `blkid_known_fstype` rather than a
    hand-written table; availability, effective probing configuration and
    Ironkeeper's own native qualification are separate, and `zfs_member` is
    not qualified by availability alone.
  * **W5** (`c09a634`) — the raw-consumer provider excludes the **exact**
    descriptor this invocation opened (`pid:deviceKey:descriptor`) instead of
    every descriptor of the process that names an owned device; an unrelated
    descriptor in the same process remains a consumer and blocks.
* **Gates at `c09a634` (macOS arm64 only):** build, unit (20 suites),
  contract (8 + 90 + 6 checks) and integration (102 + 179 + 101 checks) all
  exit 0; `gate_production_authority` PASS; `gate_schema_drift` PASS.
  Non-vacuity was demonstrated for W5 by reversing the exclusion in a
  disposable copy, which failed exactly the three W5 witnesses (3 of 460
  checks) while the primary tree stayed unchanged.
* **Terminal disposition of continuation E:
  `IMPLEMENTATION_READY_NATIVE_QUALIFICATION_PENDING`.** Not `GO`: no native
  qualification exists for this continuation, the complete mutation inventory
  has no terminal verdict, no secret scan was executed, no ZFS witness
  exists, and the operator has not run the acceptance. The branch is
  **unpublished** (`Permission denied (publickey)`; the `gh` token is
  invalid), so no CI run and no run identifier exist for any commit here.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E/` —
  `exit-receipt-E.md`, `w8-background-discipline.md`, the W1 RED logs, the
  W2–W5 unit-suite logs, the W6 gate logs, `w6-executable-identity.txt` and
  `w6-nonvacuity-raw-consumer-mutant.log`.

* **Corrected by ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E-C1 (continuation
  E, composition closure).** Four **production composition** gaps that the
  E continuation's witnesses did not cover were closed at `f0f27a4`
  (published at `c908fe6`), each with a production-path witness, a targeted
  non-vacuity reversal, and a discriminator in the canonical mutation
  inventory:
  * **W1** — the production reservation namespace is resolved once per
    invocation and the production entry point takes **no location**; the
    caller-root opener and overload are compiled only under
    `-d:ironkeeperTestSeams`; every owned directory descriptor is released on
    ordinary early returns; the lock record is truncated, written and read back
    under the held lock; persistent lock files are retained.
    `storage-devicehandle` 47 → 78 checks.
  * **W2** — a new custody owner (`safety/custody.nim`) **holds** the
    unresolved worker, descriptor, admission reservation and device identity
    after the revoked capability gives them up; reclamation requires the
    boundary's terminal-completion observation and releases exactly once. The
    replaced `custodyRetained` boolean described custody without holding it and
    leaked both the descriptor and the reservation.
  * **W3** — a new bounded, immutable, evidence-bound qualification record
    (`ownership/qualificationrecord.nim`) binds each qualified detector to the
    library version, date and effective probing configuration; a fresh process
    that loads the record keeps a qualified detector qualified, and inheritance
    across another version or configuration is refused. `zfs_member` stays
    **explicitly** unqualified until producer-created native ZFS evidence
    exists.
  * **W4** — the exact-descriptor exclusion is threaded into the real
    collection and guarded revalidation (`collectSubjectOwnership` /
    `observePass`), supplied by the guard that owns the descriptor; a pass that
    names nothing excludes nothing (fail-closed), and an unrelated descriptor
    for the same device remains a blocker.
  * **W5** — the four discriminators are canonical phases of
    `tools/gate_storage_non_vacuity.sh` (`admission-record-exact`,
    `custody-completion-gate`, `qualification-configuration-binding`,
    `raw-consumer-exact-descriptor`). A **targeted** run of exactly those four
    at `466fb2d` reported `gate: PASS storage-non-vacuity`. That is a targeted
    PASS, **not** a complete-inventory PASS: the rest of the inventory was
    skipped by the selection and its verdict remains deferred to native CI.
* **Terminal disposition of continuation E-C1: `PARTIAL_OWNERSHIP_SAFETY`.**
  Published subject `c908fe6`. The four source obligations are closed and
  pinned, but the native qualification **did not pass**: at `c908fe6`
  `kernel-qualification` run `48723729610` **failed** both arches at "Run the
  native device-handle witnesses", and `ci` run `48723729599` had both
  `libblkid provider` jobs **fail** at "Compile the boundary against the target
  header" with `secret scan` and `validator qualification` green and both
  `build and test` jobs still in progress at hand-off. Those are the same two
  step classes that failed at the entry subject, so this continuation did not
  establish that its repairs let them pass. No native success is claimed, the
  complete mutation inventory has no terminal PASS, the ZFS witness does not
  exist, and the operator acceptance has not been executed.
  `GO_OWNERSHIP_SAFETY` is **not** claimed. `main` was not advanced or pushed.

#### ACT-IRONKEEPER-IRK05-NATIVE-QUALIFICATION-RECOVERY-01 — the native compilation recovery

* **Status:** in progress — `NATIVE_COMPILE_REPAIRED_QUALIFICATION_PENDING`
* **Scope:** the bounded corrective ACT that followed continuation E-C1: repair
  the reproduced native conditional compilation defect, close the CI diagnostic
  visibility gap, and obtain native qualification. No architectural redesign.
* **Entry HEAD:** `4e2214acd`; **implementation subject:** `8582223`;
  **published implementation subject (predecessor):** `c908fe6`.
  **Native-qualified subject: none.**
* **Repaired:** `blkidapi.nim` used two native-only bindings before declaring
  them — `c_known_format` (reported by both kernel jobs as
  `(775, 5) Error: undeclared identifier`), and `jobFinished`, which was exposed
  only after the first repair and would have produced the next red job. Both were
  moved above their first use; no signature, call site, flag or provider contract
  changed.
* **Visibility:** both native compilation steps now report through
  `tools/native_compile_step.sh`, which keeps the compiler's exit status and its
  stdout/stderr, annotates a bounded slice (readable without a credential),
  writes the same slice to the step summary and to `<log>.failure.txt`, and fails
  the step when the log carries `Error:` even if the compiler exited 0. A failed
  compilation can no longer be an unexplained exit code.
* **Evidence:** reproduced RED at the entry tree, GREEN at the correction, and
  the ordinary-library-absent fail-closed behaviour preserved
  (`.factory/evidence/ACT-IRONKEEPER-IRK05-NATIVE-QUALIFICATION-RECOVERY-01/`).
* **Not established:** the corrected subject could not be published (the push is
  refused: `Permission denied (publickey)`; the API token is invalid), so **no
  native run exists at `8582223`**. Every mandatory native row — compilation
  against the real header, linkage verification, kernel witnesses, native
  libblkid witnesses, both mandatory refusals, ordinary build and test, secret
  scan, validator — is recorded **UNAVAILABLE**, never PASS. The complete storage
  non-vacuity inventory has **no** PASS: the local attempts stop before the first
  phase (environment refusal), so the targeted run of E-C1 remains a targeted
  run.
* **Still owed:** publish `8582223` and observe `ci` + `kernel-qualification` to
  terminal conclusions on amd64 and arm64; then the complete inventory; then the
  native ZFS qualification; then `LAB-IRK-OWNERSHIP-SAFETY-01`. IRK-06 remains
  blocked. `GO_OWNERSHIP_SAFETY` is **not** claimed.

#### ACT-IRONKEEPER-IRK05-MUTATION-ISOLATION-CLOSURE-01 — the mutation-isolation closure

* **Status:** terminal — `MUTATION_ISOLATION_REPAIRED_NATIVE_QUALIFICATION_PENDING`.
  This ACT is **closed**. IRK-05 itself remains **open**: its native
  qualification, the complete-inventory PASS and the operator acceptance are
  still owed, and IRK-06 is still blocked.
* **Scope:** verification infrastructure and evidence integrity only — restore
  the mutation runner's publication-order invariant and repair the stale
  mutation-isolation discriminator. No storage-safety redesign, no policy change.
* **Entry HEAD:** `ba7765b80aebdf49890d3c2cca822df514967572`. **Preserved
  predecessor implementation subject:** `8582223`. **Remote branch HEAD observed
  at entry:** `4e2214acd`. All predecessor commits are preserved; no reset,
  rebase, stash or history rewrite was performed.
* **Reproduced RED.** Two defects, both established by execution rather than by
  reading:
  * The discriminator's obsolete textual assertion
    (`grep 'cp "$WORK/ironkeeper"'`) finds nothing in the corrected runner, and
    under `errexit` that failed command substitution ended the whole witness:
    the suite printed `ok mutation-write` and then exited 1 with no diagnostic
    and no summary. That is exactly the CI observation at `4e2214acd`.
  * The runner published the two accepted executables **before** the four E-C1
    mutation phases ran. An instrumented campaign recorded the publication at
    events 645–646 and the last restoration at event 778 — 132 restorations
    after the publication.
* **Repaired.**
  * `tools/gate_storage_non_vacuity.sh` publishes **once**, in a terminal stage:
    register and validate the phase inventory → run every selected phase →
    `restore` → verify no mutation is pending and discharge the obligation →
    verify the restored implementation green → build both variants from the
    restored disposable tree → verify identity, executability and mutual
    distinctness → publish by rename → verify primary-tree conservation → emit
    the verdict. Publication is **withheld** when the campaign failed, so a
    failed or interrupted campaign cannot replace the incumbent executables and
    cannot leave a PASS behind it. A targeted selection now says so in its own
    verdict line instead of being indistinguishable from complete qualification.
  * `tools/mutation_publication_probe.sh` observes the boundary by executing a
    whole campaign of the real runner with an instrumented `cp`/`mv` and a
    stand-in compiler that bakes the digest of the sources it compiled into each
    binary. It reports the publication/restoration ordering, the destinations,
    the derivation of each variant and the campaign verdict.
  * `tools/gate_mutation_isolation.sh` uses that probe for the invariant and for
    three negative controls (no publication step, publication before the last
    restoration, publication after a failed mutation witness), adds an
    executable refusal witness for an unknown phase selection, and replaces the
    obsolete search with a structural assertion whose missing result is an
    explicit failing diagnostic. The predecessor's interruption witnesses are
    preserved unchanged.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-IRK05-MUTATION-ISOLATION-CLOSURE-01/`
  — the RED/GREEN pair for each defect, the isolation-suite verdict
  (`passed: 12 failed: 0`, exit 0), the full-phase-inventory conservation
  account, and the exact local refusals.
* **Not established:** no native qualification exists at this subject. The last
  independent full-inventory PASS belongs to `4e2214acd` (workflow `48724478375`)
  and is **not** evidence for the corrected subject. The local workstation
  (Nim 2.2.4, macOS arm64, `jschema` absent) cannot run the inventory, so the
  corrected subject has **no** `gate: PASS storage-non-vacuity` of its own.
* **Still owed:** publish this branch, observe `ci` + `kernel-qualification` to a
  terminal conclusion on amd64 and arm64, then the complete inventory at the
  published subject, then the native ZFS qualification, then
  `LAB-IRK-OWNERSHIP-SAFETY-01`. `GO_OWNERSHIP_SAFETY` is **not** claimed.


### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01 — the SAS diagnostic protocol boundary

* **Status:** finalised, with the sense-key-specific field pointer correction
  (FINALIZATION-C1) applied. Verdict
  `SAS_DIAGNOSTIC_READY_FOR_PHYSICAL_COMMISSIONING` at `da0d60a`; the protocol
  defects F01–F14 remain corrected and natively qualified, the field pointer is
  decoded from both sense layouts as their specifications define them, the
  production composition performs the operation, and the worker dispatches
  `sas_diagnostics` through its own executor. Operator authorisation for the
  physical operation is still pending and is not implied by this verdict.
* **Owning ACT:** ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01
  (CONTINUATION-02; the protocol layer was CONTINUATION-01)
* **Predecessor:** the original ACT of the same identifier, whose entry HEAD
  was `aab1507` with seven untracked native diagnostic modules and two
  evidence documents. Production remains at `8a20f589`, and the completed
  physical campaign with its INCOMPLETE media verdict is preserved
  unchanged.
* **Scope:** A read-only SAS diagnostic capability over SG_IO. F01 corrects
  LOG SENSE to the ten-byte form (PC 1, subpage in byte 3, parameter pointer
  zero, reserved byte 6 zero, allocation length in bytes 7–8, control zero,
  SP clear). F02 closes the command vocabulary at the execution boundary:
  `BuiltCommand` has no public mutable CDB and `validateCdb` is the single
  authority, called before any buffer allocation or ioctl. F03 corrects
  fixed-format and descriptor-format sense decoding (descriptor ASC/ASCQ at
  bytes 2/3), separates invalid command, invalid field, sequence error,
  invalid message, transient state and transport failure, and refuses to
  fabricate a response when the ioctl fails. F04–F07 correct the
  background-scan event layout, the enumeration grammar, the temperature
  layout with its unavailable sentinel, and the length-aware unsigned
  counters. F08–F11 separate the observation states, bind every observation
  to serialisable command evidence, and correct the self-test history. F12
  reuses the incumbent counter comparison; F14 conserves the existing PHY
  and health collection.
* **Dispatch invariant:** `service/executor.nim` owns a closed executor
  table (`surface_read`, `media_qualification`, `sas_diagnostics`) that the
  worker consults **before** it opens anything. An unknown name still selects
  no executor; `sas_diagnostics` selects the diagnostic executor, and the
  worker dispatches it **before** any surface option is built, so the
  operation can never reach `attestmod.cmdAttestRun` or any surface reader.
  The witness for that is an actual worker dispatch of a durable diagnostic
  job, not an inspection of the table.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01/`
  (`02-protocol-oracle.md` for the independently sourced layouts and their
  revisions, `03-w0-reproduction.md` for the entry-tree reproduction,
  `05-capability-aware-profile-proposal.md` for the proposed and inactive
  `sas-used-v2`, `06-closure.md` for the protocol-layer closure account,
  `07-w3-qualification.md` for the continuation's witnesses, native results
  and reversal matrix, `08-superseding-closure.md` for the closure account of
  the integrated subject, `09-finalization-closure.md` for the finalisation
  account and its exact artefact, and `10-finalization-c1-pointer-correction.md`
  for the FINALIZATION-C1 correction: the independent layout references, the
  correction matrix, the fifteen golden witnesses, the non-vacuity reversal and
  the native results).
* **Qualified subject:** `da0d60a` (FINALIZATION-C1 inline fix-forward). The
  sense-key-specific field pointer was read as the single byte at offset 16 in
  fixed format and from the information descriptor at descriptor-relative byte
  6, so a parameter-data pointer of 512 became "CDB byte 2"; both layouts are
  now decoded as their specifications define them, only a current ILLEGAL
  REQUEST `24/00` is eligible, and a byte-2 pointer is page-code evidence only
  when a valid bit pointer resolves into bits 0–5. The bit pointer itself is
  numbered **directly** (`result.bitPointer`, not `7 - bitPointer`, as Linux
  `scsi_debug.c` encodes it: the START field, mask `0x01`, is bit pointer 0 and
  the power condition field, mask `0xf0`, is bit pointer 7), all eight byte-2
  pointers are witnessed in both sense formats, and every descriptor's extent
  is validated before the descriptor cursor advances, so a malformed trailing
  descriptor refuses the chain. Sixteen golden witnesses pass (the protocol
  suite reports 313 checks), a reversal to the reversed numbering and the
  type-`0x02`-only extent check failed 32 of them and was restored, the focused
  diagnostic suites are green, and the aggregate unit suite reports 40 suites
  `ok` with `service-durability` failing six checks that fail identically at
  ENTRY_HEAD `35c6c8f` - an environment failure on `darwin` (no systemd unit
  observation), not a product failure. The predecessor subject `87fefa1` is
  **superseded** and retained as evidence only. The previously qualified
  composition subject `69e7aed` remains the qualification of R01–R08
  (AC01–AC18, six reversals, 208 protocol checks).
* **Open:** exactly one decision remains, and it is the operator's: whether
  the single bounded read-only diagnostic operation on
  `naa.5000c50059ad07db` (10 minutes, explicit wake decision) may be
  requested. Nothing of the executor, the receipt or the report exposure
  remains to be landed - all three are qualified and staged. At that closure
  the replacement executable was not yet deployed; it is deployed at
  `da0d60a` by the physical-commissioning run recorded immediately below.


### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01-PHYSICAL — physical commissioning attempt (REFUSED)

* **Status:** closed negative at the physical boundary. The corrected production
  executable is **deployed and natively qualified**; the single authorised
  diagnostic operation was **refused by the deployed service** before a job,
  a descriptor or a device command existed. No diagnostic evidence was
  produced, and none is reported as observed, zero or unsupported.
* **Native Linux qualification (obtained by this run itself):** built from the
  exact committed subject `da0d60a` as `git archive` (archive sha256
  `5b6ab540…4e3f`) on `root@192.168.50.201` (Debian 13 trixie, Linux
  7.0.2-6-pve, x86_64, Nim 2.2.4) with the established recipe — `--mm:orc`,
  `-d:release --opt:speed`, `-d:ironkeeperBlkid`, `-D_GNU_SOURCE`,
  `-pthread`, `-lblkid`, and `-d:ironkeeperSourceCommit=da0d60a…` — at
  compiler exit 0. Read back from the artefact, not from the flags: ELF
  64-bit LSB pie x86-64, BuildID `7872aea6…`, sha256
  `107a3dadb740850ce7a169769c5a192e5ce4978ecf33e0a8cdecd8e23d332303`,
  3 682 856 bytes, resolving `/lib/x86_64-linux-gnu/libblkid.so.1`
  (library 2.41.5), zero libblkid metadata-writing interfaces, zero
  test-seam identifiers, `build_variant production`, and the commit stamp
  `@da0d60ae…` embedded in the image. The **protocol suite reports exactly
  313 checks PASS** (`ok scsi_protocol_witnesses (313 checks, 5 ms)`), and
  the **native aggregate unit suite reports 41 suites `ok`, 0 failures**,
  exit 0 — including `storage-blkid-native` (35 checks, backend linked) and
  `service-durability` (193 checks), which fails only on darwin for want of
  systemd unit observation. Exactly one Linux production executable was
  staged; the two Darwin artefacts remain non-candidates.
* **Deployment:** preflight found no active physical operation
  (`active_job_count 0`; three terminal jobs), no running worker unit, the
  historic registry, staging and pinned-executable trees conserved, the
  incumbent maintenance authority set and the residual-detector
  qualification record (`06f55ea2…`) conserved, and the incumbent preserved
  at `/usr/local/lib/ironkeeper/custody/ironkeeper-aca024b4`
  (`aca024b4…`). The qualified artefact was installed by atomic rename after
  its digest was asserted equal to the qualified one, and only
  `ironkeeper.service` was restarted. Live identity: `commit da0d60ae…`,
  digest `107a3dad…`, inventory complete with 15 devices, socket
  `srw-------` root:root, HTTP `200` on `/`, `/index.html`,
  `/api/v1/status`, `/api/v1/jobs` and `/api/v1/jobs/<id>`.
* **Authorisation and authority:** the operator authorised exactly one bounded
  read-only `sas_diagnostics` on `naa.5000c50059ad07db` /
  `6XS362L10000B2399EB6` / `IBM-ESXS ST9900805SS`, 10 minutes,
  `ALLOW_WAKE: true`. Identity was reconciled immediately before the
  authority was materialised: `8:144`, WWN `naa.5000c50059ad07db`, SCSI
  serial `6XS362L10000B2399EB6`, vendor and model as authorised,
  1 758 174 768 sectors = 900 185 481 216 bytes, diskseq `18`, and no
  holder, mount, swap, device-mapper, ZFS or PVE membership and no `blkid`
  signature. The authority document (schema 2,
  `operations ["sas_diagnostics"]`, `policy_version irk-ownership-policy-1`,
  `kernel-exclusive-claim`, a 10-minute window, digest `836885a4…`) was
  materialised with the incumbent preserved, and was then **settled** by
  restoring the incumbent byte-for-byte (`868c96cb…`, mode 0600).
* **The refusal (the actual result):** exactly **one** `attestation.start` was
  submitted through `/run/ironkeeper/control.sock` at
  `2026-12-14T01:06:38Z` for `sas_diagnostics` and was answered
  `code 1002`, `"the submission was refused"`,
  `"the operation sas_diagnostics is not implemented by this service; the
  surface read and the media qualification are the operations it
  supervises"`. The cause is a **concrete blocking defect of the deployed
  subject**: `service/operations.nim:resolveOperation` has no branch for
  `opSasDiagnostics` and refuses it before any authority is read, so the
  `opSasDiagnostics` entry in `service/executor.nim`'s
  `executableOperations` is unreachable; the RPC vocabulary carries no
  diagnostic method and the CLI carries no diagnostic command. The advisory
  CLI `device preflight` cannot express the operation either:
  `schemas/v1/preflight.schema.json` does not enumerate `sas_diagnostics`, so
  it answers `value not found in enum` about its own document. No blind
  resubmission was made, no external diagnostic CLI substitute was used, and
  no surface read, self-test, background-scan activation, counter reset,
  parameter save, firmware operation or storage admission was issued.
* **Evidence completeness:** there is no job id, no worker identity and no
  receipt for the diagnostic, so there are no issued, answered, refused or
  unattempted command counts, no supported log pages or subpages, no
  pending-defect capability or count, no background-scan status or events,
  no power-on hours, no lifetime start/stop or load/unload counts, no
  self-test history, no read/write/verify error counters, no grown defects,
  no non-medium errors, no temperature, no SAS transport observation, no raw
  response bytes and no sense evidence. No rejected command exists, so there
  is no raw sense response to retain. Each of these is reported as
  **absent**, never as zero.
* **Conserved:** the original surface-read campaign
  `job-20261213T153619Z-0001` and its verdict are untouched — the socket
  receipt (`attestation.report`, 166 336 bytes,
  sha256 `3197421651ab…`) still reads `verdict INCOMPLETE`,
  `stage TERMINAL`, `service_disposition completed`,
  `policy_version irk-media-qualification-policy-1`, coverage `10000` basis
  points of 900 185 481 216 bytes with 858 484 direct-I/O transfers, and its
  reason is `mandatory_observation_missing`:
  `scsi.pending_defect_count was not observed at both points of the scan` —
  precisely the observation this diagnostic was meant to supply. Custody is
  settled (three terminal jobs, no active job, no worker unit, no new job
  directory) and the provider table
  (`/var/lib/ironkeeper/qualification/residual-detectors.record`,
  `06f55ea2…`) is unchanged.
* **Next step:** admit `sas_diagnostics` in the service submission path
  (`resolveOperation`, and the preflight document enum) in a new
  implementation ACT with its own witnesses, so that the already-qualified
  executor, receipt and report exposure become reachable; then repeat this
  commissioning under a fresh operator decision. The physical operation was
  **not** performed and must never be described as performed.
* **Evidence:** the exported bundle under
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01/` —
  `submission-request.json`, `submission-response.json`,
  `maintenance-scope.sasdiag.json`, `maintenance-scope.incumbent.json`,
  `residual-detectors.record.observed`,
  `receipt-job-20261213T153619Z-0001.json`, `receipt-summary.json`,
  `job-list.json`, `system-status.json`, `http_api_v1_*.json`,
  `protocol.log`, `aggregate.log`, `STAMP`, `MANIFEST.sha256`.
### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01 — submission integration (QUALIFIED — see FINALIZATION-C1 below)

* **Status:** the submission omission is **corrected and qualified**; the complete
  submission-to-receipt path is **not** qualified. Disposition:
  `SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_INCOMPLETE`. The superseded assertion
  above — that only an operator authorization remained — is wrong and is
  replaced by what was measured here.
* **The entry failure (reproduced):** a new witness reads the captured
  `submission-request.json` of the refused commissioning and submits its exact
  bytes through `handleRequest`, the function the control socket calls. On the
  incumbent resolver it answered `code 1002` with the same sentence the deployed
  service answered, and the witness failed 2 of 6 checks; the omission was
  `service/operations.nim:resolveOperation` having no `opSasDiagnostics` branch
  while `service/executor.nim` already listed it as executable.
* **The correction:** `resolveOperation` now binds `sas_diagnostics` to
  `policyVersionOf(opSasDiagnostics)` = `irk-ownership-policy-1`, carries **no**
  media qualification (so the operation cannot inherit a surface-scan plan from
  the supplied profile), and leaves the wake decision to the frozen
  `allow_wake`. No admission, ownership or durable-submission rule was
  bypassed and no other operation's branch changed. `schemas/v1/preflight.schema.json`
  now enumerates `sas_diagnostics` (embedded module regenerated), so
  `device preflight --operation sas_diagnostics` produces a schema-valid
  advisory document that still grants nothing. A test-seam-only line in the
  diagnostic dispatch names the invocation-owned fixture authority exactly as
  the surface path does; a production build compiles it out.
* **Witnesses:** `tests/unit/service_diagnostic_submission_tests.nim` passes 27
  checks (captured request reaches admission, preflight document validates,
  resolver/executor/record/manifest identity conserved). Restoring the
  incumbent omission makes it fail again with the deployed refusal; restoring
  the correction makes it pass — the correction is a witness, not an assertion.
* **Native aggregate:** at the corrected subject `79562ff` on
  `root@192.168.50.201`, 42 suites `ok`, 0 failures, `AGG_EXIT=0`, including the
  new suite (27 checks) and `scsi_protocol_witnesses` (313 checks).
* **Operational witness over the real socket (what was actually observed):** an
  isolated service instance with its own state root, socket and HTTP port
  accepted one `sas_diagnostics` submission for the inventory-published fixture
  `7:4`: the durable job record, the frozen manifest, the durable submission
  (state `submitted`), the systemd unit `ironkeeper-job-20261214T011848Z-0001.service`
  with its invocation identity, and the pinned executable all carried the
  diagnostic operation and policy version — 11 checks PASS. No surface-reader
  entry occurred.
* **The blocking defect (the actual result):** the worker then died with
  `SIGSEGV` in `service/diagnostic_receipt.nim:129` (`diagnosticReceipt` →
  `identityOf`, nil dereference) while composing the terminal receipt, so **no
  receipt was published** and the reconciler classified the job `abandoned`.
  AC08 (receipt through RPC), AC09 (report through HTTP) and AC10 (restart
  conservation) are therefore **unmet**, and AC06 is only partially met: the
  worker entered the diagnostic executor and exhausted its path up to receipt
  composition. The negative-authority table was executed but its refusals were
  answered by the device-not-in-inventory and active-operation rules rather
  than by the intended authority rules, so AC11 is **not established** and must
  be re-run against a valid subject once the receipt defect is fixed. The
  inventory was **not** widened to admit fixture loops: restricting it to real
  physical devices is a safety property of the accepted implementation.
* **Environment finding (not a product defect):** a worker unit runs with
  `ProtectHome=yes`, so an isolated instance whose state root lives under
  `/root` makes `systemd-run` fail and the submission outcome unresolved. The
  witness instance was moved outside `/root`.
* **Staged artefact:** one Linux amd64 production executable from `79562ff`
  with the established native libblkid recipe and commit stamp — ELF 64-bit LSB
  pie x86-64, BuildID `189d62e0…`, sha256
  `f93564dbe1b7216ee10ecdaca3f0d061fd0e8cbd06a7b6c1d8a6425537757e78`,
  3 682 856 bytes, libblkid linked with no metadata-writing interface, zero
  test-seam identifiers, `build_variant production`. Staged at
  `/root/irk-staging/79562ffc613369905d4d861c785bcf0e53b49f95/ironkeeper`; the
  deployed incumbent (`da0d60a`, sha256 `107a3dad…`) was **not** replaced and no
  physical submission was made.
* **Conserved:** the incumbent maintenance authority was restored byte for byte
  (`868c96cb…`), the historical surface-read receipt
  `job-20261213T153619Z-0001` is untouched, and no diagnostic command reached a
  physical device.
* **Next step:** fix the receipt-composition nil dereference with its own
  regression witness, re-run the negative table against a valid subject, and
  only then request the operator authorization for deployment and one physical
  diagnostic. The physical operation was **not** performed and must never be
  described as performed.
* **Finalization (this ACT, `…#FINALIZATION`):** the residual gaps were closed
  and the ACT re-closed with **one** named boundary. The stale `daemon`
  integration expectation was corrected against the supported
  `serve --config <path>` contract while all five refusal assertions were kept
  (reversal: exactly 3 checks fail when the obsolete message returns). Synthetic
  fixture mode was proved to have no path to native SG_IO on nine negatives and
  two reversals, each asserting `nativeTransportEntriesObserved() == 0`
  (reversal to fallback: 36/38 fail). Detector promotion now requires a producer
  witness — the earliest responsible boundary is record admission, which fails
  closed (reversal: exactly 2 of 530 checks fail). A refusal publishes a truthful
  receipt with no `gsAuthorised` masquerading as a guard decision, and the
  reversal of zero-value report serialisation fails 2 lifecycle checks. The
  fixture lifecycle registers its loop once, installs its trap before the first
  mutation and settles on the exception path; the campaign is **77 checks, 0
  failed** with `invocation_attachments_remaining=0`, and the five request-claim
  crash cases are pinned (reversal of `claimIsOrphaned`: exactly 3 durability
  checks fail). The whole finalization ran on the repository's actual pin, Nim
  **2.4.2** (reconciled from `ci.yml`/`install_nim_toolchain.sh`, installed
  side-by-side in an invocation-owned path), and the authoritative
  `tools/gate_build_test.sh` returned **PASS, `GATE_EXIT=0`, including
  integration and isolation** (4 concurrent unit runs, 2 concurrent integration
  runs). Exactly one production executable is staged with the reconciled detector
  record: commit `6c707c1`, sha256
  `a11c3a50d984d98f5b0cefd1aea378a219f8df77d0007e44b2f9d853d48a5070`,
  3 697 168 bytes, `build_variant production`, libblkid linked with **no**
  metadata-writing interface, fixture authority absent (with the test build as
  the detecting control), at `/root/irk-stage/final-6c707c1/` beside
  `residual-detectors.record` (`9ca2dbe6…`, 919 bytes). The artifact's
  provenance is proved by tree identity, not assertion: 596/596 files of the
  committed tree verify byte-for-byte against the gate's build tree. The
  superseded `ae495a2` artifact is marked `SUPERSEDED.md`, not deleted.
  Invocation-owned resources are settled: loops 5/6/7 detached one at a time
  behind a backing-file guard, five roots and five invocation directories removed
  by explicit name, with loops 0–4, the predecessor fixture service and all 47
  transient job units preserved. Production was re-observed unchanged —
  `107a3dad…`, MainPID 369830, authority digests `868c96cb…`/`57c3e6fe…`, and the
  installed 539-byte 4-row record **not** replaced — and nothing was deployed.
  **The boundary that remains:** six incumbent CI gates (`gate_mutation_isolation`,
  `gate_requalification_decision`, `gate_fault_injection`, `gate_independent_check`,
  `gate_secret_scan`, `gate_storage_non_vacuity`) could not reach a verdict on the
  lab host, which has no `git`, `gitleaks` or `check-jsonschema`; they are
  recorded as environment failures, never as passes, and no gate was weakened.
  Terminal disposition stays `SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_INCOMPLETE`
  with that single boundary named; the next operator action is mechanical — run
  those gates on a native CI runner against `6c707c1` — and the staged candidate
  must not be commissioned before they are green.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01/`
  — `w1-entry-refusal.log`, `w1-repair-witness.log`,
  `w2-reversal-omission-restored.log`, `w2-reversal-correction-restored.log`,
  `w2-socket-witness.log`, `w2-socket-witness-accepted.log`,
  `w2-socket-witness-trace.log`, `w2-worker-journal-segv.log`,
  `w2-inventory-observation.txt`, `w3-native-aggregate.log`,
  `w3-artifact-verification.log`, `w3-staged-artifact.md`.

#### FINALIZATION-C1 — residual corrections and mandatory qualification (2026-12-14)

* **Status:** `SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_QUALIFIED`. The residual
  review findings F01–F04 are corrected at one committed subject and all seven
  named mandatory gates pass there; one qualified Linux amd64 production
  executable is delivered with the conserved seven-entry detector record. The
  delivery is a **candidate awaiting operator commissioning**: no deployment, no
  physical submission, no browser acceptance.
* **Subject:** `act/ironkeeper-device-ownership-safety-01`, HEAD
  `3a17e47cdb4b5b7234196946ea3ffdeb4e2c10d3`, tree
  `c78337ba18f968193e8a353601eff627798f16c8`; clean before and after the sweep.
* **F01 — native qualification evidence authority.** `observeMedium(detector,
  medium, expected, established: MediumObservation)` is the only production
  constructor of qualification evidence: the caller names the subject and the
  expected format, and the established observation (produced by the libblkid
  probe over an opened descriptor) supplies the recognised formats and the
  effective library configuration. An empty regular file plus invented formats
  cannot qualify a detector; an unrelated filesystem cannot establish another
  detector's qualification; a caller-supplied configuration cannot masquerade as
  an observed one; producer-created ZFS, LVM and MD media still qualify through
  the real acquisition path; the established seven-entry record stays readable
  and conserved. The test-only seam is compiled out of the production build.
* **F02 — fixture containment.** The supplied backing identity is reconciled with
  the selected fixture, its registration and the kernel's
  `/sys/block/<name>/loop/backing_file`: a different regular file inside the
  invocation root is refused with "is not the backing file of the selected
  fixture <name>" and zero native transport entries are observed. The
  invocation-root ownership guarantee is documented and witnessed.
* **F03 — fail-closed claim recovery.** `FileObservationKind = fokAbsent |
  fokPresent | fokUnobservable` replaces `fileExists()`: absence is taken only
  from `ENOENT`, and permission-denied, malformed, unexpected-object and
  unobservable cases preserve the claim. An acknowledged worker identity, a
  pending submission or surviving custody evidence takes precedence over a
  missing successor document. The deliberate consequence is recorded: a refused
  claim is reclaimable only with a manager-side statement that the unit does not
  exist.
* **F04 — qualified executable identity.** The full 40-hex commit is embedded and
  read back through `version --json` (`source_commit`, `source_qualified`), the
  schema declares both fields, an explicit override must agree with the
  checkout, an archive build binds its identity to verified provenance, and a
  dirty or mutation build is usable but never qualified.
* **W5 — mandatory qualification.** One isolated sweep at the subject with the
  pinned Nim 2.4.2: `tools/build.sh` exit 0 and `gate_build_test`,
  `gate_independent_check`, `gate_mutation_isolation`,
  `gate_requalification_decision`, `gate_fault_injection`, `gate_secret_scan`,
  `gate_storage_non_vacuity` all exit 0 and pass, `tree-dirty=0`. The
  reproducible `nimcache` cleanup failure was root-caused to a compile of the
  disposable tree without its own C include root, and the gate now compiles that
  tree the way `tools/build.sh` compiles the primary one; no sleep, ignored exit
  code or reduced selection was used. An earlier sweep at the same subject is
  discarded as contaminated by a gate process left running from the previous
  turn, not reported as a product result.
* **W6 — delivery.** `/root/irk-stage/c1-3a17e47/` holds exactly one executable
  (sha256 `5262563366894c5b3947c6db0fe05e3bdff818b650e2b014d4bf722d585eb8e6`,
  `3729328` bytes, `build_variant=production`, `source_qualified=true`) and the
  conserved seven-entry record (sha256 `9ca2dbe6…`, 919 bytes) whose entries
  state the version and date the linked `libblkid` 2.41.5 reports. No
  metadata-writing interface is referenced (15 read-only `blkid_*` symbols) and
  no fixture or test seam is compiled in. Superseded candidates
  (`/root/irk-stage/final-6c707c1`, `/root/irk-stage/ae495a2`) are marked not
  authorised for deployment and their evidence is preserved. The deployed
  incumbent `107a3dad…` is untouched.
* **Not claimed:** the production artefact was **not** observed running a worker
  or producing a receipt — a production build compiles the fixture path out, so
  that observation would need a physical submission, which this ACT does not
  authorise. The receipt and custody path at this subject is established by the
  mandatory gate phases and by the W3/W4 campaign evidence for the seam build.
* **Evidence:** `w5-mandatory-qualification.md`, `w6-delivery-closure.md`,
  `w6/` (`w6-artifact-identity.txt`, `w6-staged-MANIFEST.txt`,
  `w6-staged-record-and-sums.txt`, `w6-isolated-service.log`), with the F01–F04
  accounts in `f01-acquisition-authority.md`, `f02-fixture-backing-identity.md`,
  `f03-claim-recovery-authority.md`, `f04-qualified-executable-identity.md`.



#### FINALIZATION-C1R — claim-recovery inference corrected, commissioning handoff (2026-12-14)

* **Status:** `SAS_DIAGNOSTIC_READY_FOR_PHYSICAL_COMMISSIONING`. The remaining
  claim-recovery inference is corrected at one committed subject that passes the
  incumbent mandatory gates, and one qualified Linux amd64 production executable
  is staged with the conserved detector record. This is a **candidate awaiting
  operator commissioning**: no deployment, no physical command, no profile
  activation and no storage admission was performed.
* **Subject:** HEAD `146f3498ca062f79c390e47d7fee819ea19a92cc`
  (`fix(service): preserve a claim whose submission history is ambiguous`),
  parent `030d4344374e380cf1868de8feb202d9928a944d`, five files changed with
  explicit pathspecs, worktree clean before and after. F01, F02, F04 and the
  predecessor's native qualification evidence are accepted unchanged.
* **The corrected inference.** A completed `systemd-run` client run with a
  non-zero status followed by a unit that does not exist **now** was treated as
  proof that the unit was never created, and the request claim was reclaimed.
  A completed transient unit is garbage-collected and the client's error code is
  not the manager's refusal, so `ssRejected` without an acknowledged worker now
  preserves the claim and requires explicit operator reconciliation;
  `rcsRefused` is removed from `RequestClaimState` and from
  `ReclaimableClaimStates`, which is now `{rcsUnpublished, rcsUnsubmitted}`.
  A missing record or submission intent is conclusive only while nothing that
  outranks it survives: `survivingSuccessorEvidence` makes a surviving
  submission intent, worker identity, custody identity or terminal receipt
  outrank it, counting an unobservable successor as surviving (fail closed). No
  supervision or authorization architecture was added.
* **Witnesses (native Linux, at the subject).** `service-durability` is 300
  checks including the rejected-and-absent-unit preserve witness, the missing
  record with surviving submission intent, the missing intent with surviving
  custody and worker identity, and the completed worker with a surviving
  terminal receipt; `service-diagnostic-submission` 27, `service-units` 56,
  `unit-suites` ok. The genuine pre-submission interruption witnesses still
  reclaim, and the pending, unresolved and acknowledged submission witnesses
  remain green. `tests/operational/w1_receipt_crash.sh` exits 0
  (`worker_rc=3`, `PASS: the production receipt constructor published a truthful
  receipt`).
* **Non-vacuity.** Reversing only the reclamation decision in the clone at the
  subject (`ssRejected` reclaimable, surviving-evidence precedence disabled)
  fails exactly the ten new witness checks and leaves the recovery witnesses
  green; the decision was restored and the tree re-verified clean.
* **Mandatory gates at the subject** (one run, from a clone whose HEAD is that
  commit, `tree_clean: yes`): `gate_build_test`, `gate_schema_drift`,
  `gate_mutation_isolation`, `gate_storage_non_vacuity`, `gate_fault_injection`
  all ok with `ALL_GATES_DONE`; `gate_requalification_decision` passes (21
  passed, 0 failed). Two earlier failures were **transfer artefacts of a
  hand-made export** — the tracked `examples/` directory was absent, so
  `config validate` produced an error report and the integration witness raised
  `KeyError: report_type`, and the export had no git repository for the mutation
  gate's `git archive` — and both disappeared with an exact clone; no gate was
  weakened and no product byte changed for them.
* **Delivered artefact:** `/root/irk-stage/c1-146f349/` holds exactly one
  executable, `ironkeeper`, sha256
  `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1`,
  `3729192` bytes, `build_variant=production`,
  `source_commit=146f3498ca062f79c390e47d7fee819ea19a92cc`,
  `source_qualified=true`, alongside the conserved seven-entry record
  `residual-detectors.record` (sha256 `9ca2dbe6…`, 919 bytes), `MANIFEST.txt`
  and `sha256sums.txt`. `libblkid.so.1` is linked and only the 15 read-only
  probe symbols are undefined; no metadata-writing interface is referenced; and
  no fixture or test seam is compiled in (`IRONKEEPER_FIXTURE_AUTHORITY`,
  `IRONKEEPER_TEST_TOOL_DIR`, `ironkeeperTestSeams`, `fixtureTransport`,
  `IRONKEEPER_FIXTURE` are all 0, with the testing build reporting 4 as the
  detecting control). The predecessor stage `/root/irk-stage/c1-3a17e47` is
  preserved in place and marked `SUPERSEDED-BY-c1-146f349.md`.
* **Not claimed:** the production artefact was **not** observed running a
  worker; a production build compiles the fixture path out, so that observation
  needs a physical submission, which this instruction does not authorise.
* **Evidence:** `c1r-claim-recovery.md`, `c1r-native-durability.txt`,
  `c1r-nonvacuity.log`, `c1r-gates-status.txt`, `c1r-successor-identity.txt`.

#### Continuation-01 — receipt correction and the operational boundary (2026-12-14)

* **Entry:** `319f69d`; the superseded staged subject remains `79562ff`,
  marked `operational_qualification=failed` and `deployment_authorised=no`.
  The deployed incumbent `da0d60a` (sha256 `107a3dad…`) was not replaced.
* **W1 — receipt crash corrected:** the `SIGSEGV` was reproduced on native
  Linux through the real `runWorker → runDiagnosticDispatch →
  diagnosticReceipt → identityOf` chain. The invalid operand was the
  `operation` field of the closure-hoisted `DiagnosticReceiptIdentity`. A
  nested `proc refuse` captured `identity`; later creation of the `cancelled`
  and `clock` closures moved and zeroed that environment before the receipt
  constructor read it. The correction replaces the nested closure with the
  top-level `refuseDiagnostic(stateDirectory, jobId, identity, reason)` and
  passes the identity explicitly at every refusal site. `classifyReceipt`
  remains the only classifier; no nil suppression or empty success report was
  added. `tests/unit/service_diagnostic_tests.nim` now covers missing observed
  identity and missing report; the focused regression is
  `tests/operational/w1_receipt_crash.sh`. The corrected clean test-seam build
  published a durable refusal (`worker_rc=3`); the reverted predecessor build
  (`32c13145…`) died at `identityOf` with `worker_rc=139` and no receipt —
  non-vacuity is observed. Evidence: `w1-correction.md`,
  `w1-receipt-crash-reproduction.log`.
* **W2 — operational fixture witness:** the predecessor logic is under
  repository custody at `tests/operational/w2_witness.py`. It owns an explicit
  loop fixture, isolated `/var/lib` state root and Unix socket, bounded
  execution, real systemd supervision, structured assertions, evidence capture
  and cleanup. A test-build-only diagnostic transport in
  `src/ironkeeper/service/diagnostic_executor.nim` is gated by
  `-d:ironkeeperTestSeams`, checks the exact fixture subject and registration,
  fails closed on mismatch or missing response, records the issued roster,
  never calls SG_IO, and is compiled out of production. The control plane
  forwards its environment only in a test build. The accepted resolver
  correction `1c2271f` is retained. The guard's exact operation identity was
  corrected to admit `opSasDiagnostics`; it does not bypass identity,
  ownership, authority, submission or publication.
* **What the actual socket witness established:** submission was accepted over
  the real Unix socket (`job-20261214T015243Z-0001`); the durable job, frozen
  manifest and submission carried the diagnostic operation and policy
  `irk-ownership-policy-1`; a real systemd unit
  `ironkeeper-job-20261214T015243Z-0001.service` ran the pinned executable
  (`0a2e9c85…`) with an invocation identity; worker custody was established;
  and a durable terminal receipt was published. The receipt is a **refusal**,
  not the positive path: `questions_asked=0`, `command_evidence=[]`, and no
  fixture journal was created. No surface-reader entry and no physical
  command occurred.
* **Exact first unestablished boundary (C07):** after admission, the
  post-acquisition ownership revalidation refused because the residual
  obligations were unresolved: `zfs_residual_label`, `lvm_residual` and
  `md_residual` are `unsupported` by the qualified libblkid 2.41.5 detector
  set. The provider rows, the two admission reasons, and the empty command
  evidence are preserved in the terminal receipt. The fixture identity
  authority establishes identity only; it cannot establish residual metadata
  absence. The guard correctly refuses to treat an unqualified library as
  evidence of absence. No test-build residual-ownership seam exists, and
  waiving the obligation for read-only diagnostics is a safety decision that
  was not taken unilaterally.
* **W3 — operational qualification established (2026-12-14):** the positive
  witness ran end to end over the real path — Unix socket submission →
  resolver → maintenance-authority admission → durable submission → systemd
  worker unit → worker re-admission → diagnostic executor → fixture
  transport → durable receipt → RPC → HTTP. The receipt carried 13 command
  evidence rows for 13 planned questions, `completeness=complete`, the fixture
  journal matched the roster 13 issued / 13 intended, the terminal state
  classified `completed`, no surface-reader artefact reached the job, and RPC
  and HTTP carry the same evidence. The guard consumed **real qualified
  residual detectors**: the invocation-owned state root was seeded by the
  incumbent native qualification over the producer-created media, qualifying
  `zfs_member`, `LVM2_member` and `linux_raid_member` for the exact linked
  library configuration. No synthetic residual-absence provider was used.
  Evidence: `w3-operational-qualification.md`, `w3-campaign13.log`
  (66 checks, 0 failed).
* **Defects found and corrected:** (1) `operations.authorityPath` resolved a
  document name under production `AuthorityRoot` while the maintenance
  boundary observes `authorityDirectory()`, so under the isolated seam the two
  could never name the same document and no submission was admissible; it now
  resolves through `authorityDirectory()`, which *is* `AuthorityRoot` in a
  production build. (2) The worker unit never received
  `IRONKEEPER_TEST_AUTHORITY_ROOT`, so the control plane judged the
  invocation's document while the worker observed the production one and
  refused for a scope mismatch; the test-seam-only forwarding block now
  forwards it. (3) `prepareSubmission` wrote the job artefacts **before**
  consulting the request identity, so a refused duplicate left an empty job
  directory; the identity decision and the exclusive claim now precede every
  durable artefact and a failed publication releases the claim. The replay
  witness caught this (`w3-campaign10.log`, 50 checks, 1 failed, `2 -> 3`) and
  is green after the fix (`w3-campaign13.log`, `2 -> 2`).
* **Negative matrix and resolver non-vacuity:** each of the eight causal
  negatives now runs against the matched passing baseline, mutates one
  prerequisite, and asserts the exact rejecting authority, no durable job and
  **zero** transport commands (`26 -> 26`). Resolver non-vacuity was
  demonstrated by experiment: with a temporarily restored resolver omission the
  witness fails on the closed-vocabulary negative
  (`w3-campaign12-omitted.log`); the omission was removed and the witness
  re-ran green.
* **W4 — committed, built and staged (not deployed):** commit
  `ae495a245030d2691e2253d2711332b1ed7bbe19` carries the implementation, tests,
  harness and evidence. Exactly one Linux amd64 production executable was
  built from that commit via `git archive` and verified: sha256
  `a491e1c6…`, ELF x86-64, **zero** test-seam markers, links
  `libblkid.so.1`, and the gate's read-back reports no libblkid writing
  interface. It is staged at `/root/irk-stage/ae495a2/` with a manifest and
  **not deployed**: the incumbent `/usr/local/bin/ironkeeper` is still
  `107a3dad…` and no unit was installed. No physical device was opened and the
  production maintenance authority `868c96cb…` was unchanged throughout.
* **Open boundary — the aggregate gate is red for an unrelated, pre-existing
  reason:** `tools/gate_build_test.sh` passes type-check (all four), build,
  unit and contract, and fails `test-integration` on **one check of 102**:
  `tests/integration/cli_tests.nim` expects the removed `daemon` command to say
  "not implemented", while the CLI says "there is no `daemon` command; the
  persistent service is `ironkeeper serve --config <path>`" (exit 8,
  `unsupported_operation`). Attribution: the message came from `7eef549`, the
  expectation last changed in `669028b`, and `ae495a2` touches neither. It was
  therefore already red at entry HEAD. It was **not** adjusted to obtain a
  green verdict; the gate is reported as unmet.
* **Consequences:** every amendment condition except the aggregate-and-artefact
  pair is established by execution. `SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_` is
  withheld pending an operator decision on the stale integration expectation
  (refresh it to the current explicit refusal, or waive that check), after
  which the aggregate can be re-run and the artefact staged as qualified.
  Physical commissioning is not requested.
* **Conserved:** the predecessor attempts and the predecessor-owned `/dev/loop4`
  / `/var/lib/ironkeeper-fixture/campaign.img` were not modified; the superseded
  `79562ff` staging record was not edited and remains unauthorized.
* **Evidence:** `w3-operational-qualification.md`, `w3-campaign{,10,11,12-omitted,13}.log`,
  `w4-qualification.md`, `w4-gate.log`, `w4-gate-integration.log`,
  `w4-artifact.txt`, `w4-staging.txt`.

### ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01 — persistent service and visual attestation

* **Status:** in progress
* **Priority:** P0
* **Scope:** Bring forward the minimum useful slices of IRK-06 (persistent
  job lifecycle), IRK-09 (Unix socket control plane), IRK-10 (systemd
  deployment) and IRK-14 (operational visualisation), reusing the
  incumbent IRK-03/IRK-04 inventory and telemetry, the IRK-05 guard, the
  M2-Lite native scanner, the media policy and the evidence
  implementation. The general architecture of those predecessors is **not**
  reopened and the complete mutation campaign is **not** repeated.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01/`
* **W0 subject:** the ACT entered at `eefac35e`; the branch head at entry is
  `5196ab42e5ff547bb266cdd13743bab7cfa4ac14`, which **contains** the stated
  entry commit. The five predecessor commits between them are retained
  unaltered and the working tree was clean on entry
  (`w0-reconciliation.md` in the evidence bundle).
* **Open qualification defect (preserved):** the native libblkid
  `SIGSEGV` (exit 139) in `storage-blkid-native` remains **open** and is
  **not** attributed. The aggregate native unit suite is therefore a
  known-incomplete gate and is *not* reported as passing by this ACT;
  see `open-defect-libblkid-sigsegv.md`. The crash is not repaired here
  because it does not block service execution and does not compromise
  custody, refusal handling or evidence integrity.
* **Next step:** deliver the persistent service, its Unix socket control
  plane and its read-only dashboard, deploy it under systemd on the
  laboratory host, and submit the first authorised physical operation
  through the socket.

### ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01 — durable worker supervision and terminal disposition (C2)

* **Status:** deployed to the laboratory production service; one live witness
  obligation open
* **Priority:** P0
* **Scope:** Correct the terminal execution classification and close the
  residual durability gaps of the supervised worker. Disposition is derived
  from the immutable terminal receipt and its admission decision, never from
  the exit code or a `stateReason` substring. A recovered checkpoint is
  synchronised, file and directory, before its coverage is adopted, and the
  durability it gains is reported as a reconciliation observation rather than
  as retrospective acknowledgement of the original publication. The checkpoint
  binding demands the attempt, medium, registration, device boot identity,
  capacity, authority digest, manifest path and digest, worker unit, invocation
  and boot, and the pinned executable, and it validates geometry against the
  completeness the checkpoint claims. Worker custody is taken only after that
  binding is validated against the durable submission and the authoritative
  record is re-read at the custody boundary. A pin retry completes the byte
  check, the naming record and the directory synchronisation before the pin is
  acknowledged, and a mismatched pin is never overwritten.
* **Committed identity:** `6e3ddd51d8622ff644df38663f53cde06b4f125f`
* **Deployed identity:** `/usr/local/bin/ironkeeper`, digest
  `a4a1445171bb13b59b61628ef6012172932b8c27273f1b1e4209442a5fcf102a`, built
  from that commit with the native libblkid backend and
  `-d:ironkeeperSourceCommit`; `system.status` reports the commit and the
  embedded digest, the artefact resolves `libblkid.so.1`, and it contains no
  test-seam identifier. The C1 executable is preserved at
  `/usr/local/lib/ironkeeper/custody/ironkeeper-c1-2b867e3c`
  (`2b867e3cc7f7586e9b055e0b0be23d813f3411ac8d0519146458dad1e593ee67`).
* **Accepted capabilities:** a completed scan is reported `completed` whether
  its media verdict is `SURFACE_ATTESTED`, `INCOMPLETE`, `CONDITIONAL` or
  `REJECTED`; an observed reader cancellation is `cancelled` with a `CANCELLED`
  receipt; an admission refusal is `refused`; a cancellation request without an
  observed cancellation is not proof of cancellation; a stale mutable record
  cannot override its receipt, and `completed`, `cancelled` and `refused` are
  all recovered from the published receipt across a restart. Witness A
  (completed, verdict `INCOMPLETE`, terminal checkpoint coverage equal to the
  receipt) and Witness B (`cancelled`, verdict `CANCELLED`, receipt coverage
  226492416 equal to the terminal checkpoint, receipt digest unchanged across a
  control-plane restart, no replay) passed against the corrected subject. The
  `service-durability` suite (193 checks), `service-disposition` (59),
  `service-jobs/custody` (17) and `service-jobs/terminal-publication` (12) pass,
  each with a demonstrated non-vacuity witness; the whole unit suite is 28
  suites green at the committed subject.
* **Open obligation:** Witness C — the interrupted-recovery and
  checkpoint-identity boundary against the live fixture registry — could not be
  admitted. From `2026-12-13T14:41:52Z` the ownership guard refused every
  submission with one unresolved provider, the mount-namespace provider
  reporting a restricted host view, while reading no sector
  (`capacity_bytes 0`). Three remediations (idle worker plane gating, a launch
  session held past the admission boundary, and claim-paced resubmission with a
  fresh authority digest) did not obtain an admitted scan, and the fixture
  control plane was confirmed to share init's mount namespace
  (`mnt:[4026531832]`), so the restriction is the worker's own host enumeration
  racing transient processes rather than an inherited fixture namespace. The
  guard failed closed, as designed; no sector was read and no disposition was
  produced. The same recovery boundary is proven by `service-durability` (six
  checks fail when the recovered file and directory synchronisation is
  disabled) and by the accepted predecessor interrupted-worker recovery
  evidence, so this is a live-registry witnessing obligation and not a known
  product defect.
* **Cleanup:** the invocation-owned fixture control plane is stopped, its
  ephemeral runtime directory removed, the campaign evidence preserved, and the
  original operator maintenance authority restored byte-for-byte
  (`c93abb4ebd36fb86fa626b0b0d042a5daff8ebf10b8ae860ac406f2195e3bb16`).
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2/`

### ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2 — first physical SAS commissioning (operator decision)

* **Status:** first physical read-only commissioning **admitted and running**
  under the operator decision of 2026-12-13; no new ACT was opened and no
  scope was expanded.
* **Operator decision (2026-12-13):**
  1. The F2 **historical-evidence reconciliation qualification is ACCEPTED**
     as the recovery witness for initial read-only physical commissioning.
     The original final-subject live **Witness C remains outstanding** and is
     **not** marked PASS.
  2. **ADR-0018 is APPROVED and active** under its existing device-scoped
     isolation and managed-host trust model; every ownership, reservation,
     identity, maintenance and fail-closed requirement is preserved.
  3. A fresh **eight-hour read-only `media_qualification`** was authorized for
     exactly `naa.5000c50059ad07db` / `6XS362L10000B2399EB6` /
     `IBM-ESXS ST9900805SS` / `900185481216` bytes, key `8:144`, registration
     `18`, profile `sas-used-v1`, policy
     `irk-media-qualification-policy-1`, exclusion
     `kernel-exclusive-claim`, maximum temperature `60 °C`.
  4. Explicit wake authorization **PERMITTED** (`allow_wake=true`).
* **Revalidation before submission (2026-12-13T15:36:19Z):** the WWN alias
  resolves to `/dev/sdj`; `8:144`; diskseq `18`; `1758174768` sectors =
  `900185481216` bytes; serial and model as authorized; no holders, no mount,
  no swap, no device-mapper, no ZFS membership, no PVE reference; deployed
  executable sha256 `d9a5fd83…ee948` from commit
  `d516ba29cc6fb11148dfc99a146363e157277fd1`; socket `srw-------` root:root;
  `active_job_count: 0`. The incumbent authority was an **expired
  `surface_read`** window and was not reused.
* **Maintenance authority materialized** at 2026-12-13T15:36:03Z:
  `/etc/ironkeeper/maintenance-scope.json` sha256 `868c96cb…9781`, window
  `2026-12-13T15:36:03Z..23:36:03Z`; the incumbent document is preserved at
  `maintenance-scope.json.pre-first-physical-2026-12-13T15:36:03Z`.
* **Commissioning result:** exactly **one** `attestation.start` was submitted
  through `/run/ironkeeper/control.sock` and was **admitted** as
  `job-20261213T153619Z-0001`.
  * Worker unit `ironkeeper-job-20261213T153619Z-0001.service` (transient,
    `ironkeeper-jobs.slice`), InvocationID
    `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546`, supervisor systemd;
    pinned executable = running executable digest `d9a5fd83…ee948`.
  * Coverage genuinely non-zero and increasing, sampled `1,048,576` B at
    15:36:29Z → `20,849,885,184` B at 15:38:38Z (2.32 % of capacity),
    `stage SCANNING`, no read errors.
  * Durable checkpoint `sequence 5`, `covered_bytes 20,012,072,960`,
    `coverage_source periodic_progress`, identity-bound to `8:144` /
    registration `18` / invocation `d7e1db4e…15c6`.
  * Measured throughput `157,406,330 B/s` (≈157 MB/s); estimated completion
    `2026-12-13T17:11:48Z`.
  * Temperature is **not published during the run**
    (`temperature_status: observed_periodically_in_receipt`); the worker
    observes it on the incumbent schedule and publishes it in the terminal
    receipt. No value is invented.
  * Dashboard `http://127.0.0.1:9187/` (loopback; `200`) reports the job
    through `/api/v1/jobs` with live progress; reachable with
    `ssh -L 9187:127.0.0.1:9187 root@192.168.50.201`.
  * Cancellation is `job.cancel` (`{"job_id": "job-20261213T153619Z-0001"}`)
    over the control socket; the worker stops at its next transfer boundary
    and the receipt keeps the coverage it achieved.
* **Not claimed:** no terminal verdict, no full-completion result and no live
  Witness C PASS. The persistent worker owns the operation.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01-C2/f5-first-physical-commissioning.md`
* **Next step:** read the terminal receipt when the worker finishes
  (`attestation.report`, and the checkpoint's publication acknowledgement),
  then record the measured temperature and the media verdict; the live
  Witness C remains open in the parallel product-qualification workstream.

### ACT-IRONKEEPER-M2-TRANSPORT-BADGE-STYLING-01 — transport badge styling

* **Status:** done
* **Priority:** P2
* **Dependencies:** ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
  (the embedded dashboard)
* **Scope:** Colour the device transport badge of the embedded dashboard
  by transport only: NVMe violet, SATA sky blue, SAS teal, and a neutral
  grey for an unknown or unavailable transport. The badge class is
  derived from the normalized `protocol` value the service already
  publishes; the classes and the design tokens live in the document, and
  no inline style is introduced. The badge geometry, typography,
  placement, lowercase label and card layout are unchanged, and the
  transport colours carry no health, ownership, eligibility or
  operational meaning.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-TRANSPORT-BADGE-STYLING-01/`
* **Witnesses:** the bounded suite `dashboard-transport-badge` (44
  checks) pins the four mappings, the neutral fallback, the badge table
  the served document carries, the untouched `.pill` geometry, one
  single-purpose declaration set per class, and 4.5:1 contrast of every
  transport colour against `--panel` and `--bg`, and executes the
  document's own `transportBadge` in a JavaScript host on `nvme`, `sata`,
  `sas`, the empty string, `scsi`, `constructor` and `__proto__`; the last
  two must not resolve through `Object.prototype`. Reversing the NVMe
  mapping fails 3 checks, dimming the violet token fails the contrast
  checks at 3.75:1, and replacing the own-key lookup with a plain table
  read fails the two inherited-property execution checks
  (`reversal-mapping.log`, `reversal-colour.log`,
  `reversal-own-property.log`).
* **Not changed:** inventory collection, device classification,
  ownership, attestation, worker supervision and the backend contracts.
  The change is independent of the in-flight durability and
  ownership-safety work.
* **Open (environment):** the aggregate unit suite does not compile at
  the predecessor HEAD: `service_durability_tests` imports
  `syncFailureInjected`, which `service/atomic.nim` declares only under
  `when defined(ironkeeperTestSeams)`. That defect belongs to the
  in-flight durability work and is recorded here, neither repaired nor
  hidden by this ACT.
* **Next step:** the operator reads the badge against the deployed
  dashboard; no further work is required for this ACT.

### ACT-IRONKEEPER-M2-DASHBOARD-OPERATION-UX-01 — operation presentation and device association

* **Status:** done (qualification on this workstation; deployment deferred)
* **Priority:** P1
* **Dependencies:** ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01,
  ACT-IRONKEEPER-M2-TRANSPORT-BADGE-STYLING-01
* **Scope:** Make an active operation legible and bind it to the disk it
  actually touches. The primary operation heading is the device's kernel
  name, vendor and model; serial, WWN, capacity and protocol are shown, and
  the kernel major/minor and registration are retained as secondary
  diagnostic information. An operation is attributed to a device card only
  by a validated **stable identity** (WWN first, unit serial second), never
  by the kernel device number: a replacement that took the number is
  reported as a conflict and the historical operation is not moved to it.
  Disks with an active operation are highlighted and carry the operation's
  embedded progress bar, throughput, coverage, percentage, execution state
  and human-readable elapsed/ETA; device cards and operation cards link to
  each other. Active operations are above the inventory and history is
  collapsed. The percentage is exact basis points of the byte counts of one
  published observation, and the worker publishes exact basis points rather
  than a whole percent. Worker admission (from the terminal receipt),
  thermal and read-error observations are shown only when they exist; a
  missing observation stays unavailable and is never zero. The visual
  style, the embedded frontend, the CSP and the read-only HTTP interface are
  unchanged.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-OPERATION-UX-01/`
* **Witnesses:** the bounded suite `dashboard-operation-presentation` (90
  checks) pins the basis-point conversion against exact division, the
  human duration table, the association table (renamed disk, serial-only
  disk, re-registration, replacement at the same number, incomparable
  identity, absent disk), and the production `jobView`/`devicesDocument`
  path over a seeded registry: the derived 2499 basis points rather than the
  worker's published 3300, the one progress object on both surfaces, the
  observed admission decision and thermal observations, the absent live
  temperature and read-error count, the replacement conflict and the
  unattributed position, plus the document's order, collapsed history,
  identity heading, embedded card progress, bidirectional links and
  unchanged CSP with no write request. Reversing the association to the
  kernel position, reverting to the whole percent and raw seconds, and
  rendering the history expanded each fail the suite
  (`reversal-association.log`, `reversal-progress.log`,
  `reversal-history.log`); `dashboard-transport-badge` (44 checks) still
  passes.
* **Not changed:** inventory discovery, device classification, ownership,
  attestation, the guard, the worker unit, the admission reservation, the
  checkpoint and the evidence of the running campaign. No physical
  operation was started, stopped or restarted; the running SAS scan keeps
  its own pinned worker.
* **Open (environment):** the aggregate unit suite reports
  `service-durability` failing 6 of 177 checks because the systemd unit
  state cannot be observed on this macOS workstation. It is an environment
  failure of that predecessor workstream, recorded here and neither
  repaired nor hidden.
* **Next step:** when the physical scan finishes, or the operator
  authorises a control-plane-only upgrade, deploy the service binary and
  read the page against the live campaign.

### ACT-IRONKEEPER-M2-DASHBOARD-OPERATION-UX-01 — FINALIZATION

* **Status:** **source-qualified** (focused regression on this
  workstation); **not deployed**
* **Scope:** Close six bounded presentation defects of the operation and
  disk surfaces. (1) The disk card and the operation card render **one**
  fetched job observation: the service publishes the identity of a
  progress observation and the page indexes one observation per job from
  the same tick's two fetches. (2) The operation card states the world-wide
  name, the serial, the protocol, the capacity, the kernel major/minor and
  the registration, under the unchanged kernel-name/vendor/model heading.
  (3) An operation is attributed only to a device the whole observed
  inventory singles out: a duplicated world-wide name, a duplicated serial
  or any other ambiguity attributes nothing to any card, and a matching
  world-wide name beside two differing serials is a conflict. (4) A
  finished operation is presented from its validated terminal receipt
  coverage and terminal execution state; stale periodic progress is never
  substituted, and the execution disposition stays separate from the media
  verdict. (5) An unavailable observation shows the reason the service
  published for it, and a measured zero stays a value. (6) A readable
  checkpoint exposes its sequence, its coverage and its observation instant
  separately from reader progress, and acknowledged durability is claimed
  only when the terminal receipt names exactly that coverage.
* **Source qualification:** `dashboard-operation-presentation` runs **167**
  checks — the original 90 preserved (one of them retargeted from the
  production literal that *was* the defect) plus 77 new witnesses — and
  `dashboard-transport-badge` still runs its **44**; both pass through a
  focused runner built with the flags `tools/build.sh` uses. Reversing four
  of the corrections fails the suite: withheld snapshot identity (4
  checks), first-match attribution (8 checks), acknowledged durability
  inferred from a file's existence (1 check) and a trusted
  self-contradicting receipt (2 checks). The aggregate suite and the
  mutation campaign were not re-run.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-OPERATION-UX-01/`
  (`focused-pass.log`, `reversal-finalization-snapshot.log`,
  `reversal-finalization-association.log`,
  `reversal-finalization-durability.log`,
  `reversal-finalization-terminal.log`, `README.md`).
* **Scope boundary:** no new architecture, dependency or frontend
  framework; no device was opened; no physical operation was started.
* **Not changed:** the running worker, the pinned executable, the
  checkpoint, the maintenance authority, the admission reservation and the
  campaign evidence.
* **Deployed:** **no.** The production control plane was not deployed or
  restarted, because the current physical campaign is still running.
  Deployment remains pending until the campaign finishes or the operator
  explicitly authorises a control-plane-only upgrade.
* **Next step:** after the campaign finishes or the operator authorises a
  control-plane-only upgrade, deploy the service binary and read the page
  against the live campaign.



* **Status:** planned
* **Priority:** P0
* **Dependencies:** IRK-02, IRK-05
* **Acceptance criteria:** The job lifecycle in
  [lifecycle.md](docs/architecture/lifecycle.md) is durable across process
  restarts; restart reconciliation resolves every persisted job into a
  definite state; an interrupted intrusive operation is not resumed
  blindly; scheduled and on-demand execution share one engine.
* **Next step:** Choose the persistence technology. The candidates and
  the open questions are in
  [overview.md](docs/architecture/overview.md#proposed-future-decisions).

### IRK-07 — Native full-surface read scanner

* **Status:** planned
* **Priority:** P0
* **Dependencies:** IRK-03, IRK-05
* **Acceptance criteria:** A native read-only scanner performs aligned,
  bounded, concurrent reads and accounts for per-region errors; it opens
  devices `O_RDONLY` only; it never writes, flushes or modifies a
  partition table.
* **Next step:** Define the read-error accounting format, so that a scan
  result is an observation rather than a boolean.

### IRK-08 — Qualification profiles and assessment engine

* **Status:** planned
* **Priority:** P0
* **Dependencies:** IRK-04, IRK-06, IRK-07
* **Acceptance criteria:** Assessment is a pure function of preserved
  evidence and a policy revision; a missing mandatory observation yields
  `INCONCLUSIVE`, never `PASS`; verdicts are reproducible from the
  evidence; the policy revision is recorded with the verdict.
* **Next step:** Define the first qualification profile as data, not as
  code.

### IRK-09 — Unix socket API and CLI

* **Status:** planned
* **Priority:** P0
* **Dependencies:** IRK-06
* **Acceptance criteria:** An `AF_UNIX`/`SOCK_STREAM` control socket
  carries JSON-RPC 2.0 over newline-delimited framing; requests and
  responses are bounded; `SO_PEERCRED` identifies the peer; filesystem
  permissions are the authorisation boundary; systemd socket activation
  with `Accept=no` is used.
* **Next step:** Not started. The foundation CLI is **not** the control
  socket; IRK-09 remains open.
* **Note:** The foundation CLI in M0 does not satisfy this epic.

### IRK-10 — Systemd integration and Debian packaging

* **Status:** planned
* **Priority:** P0
* **Dependencies:** IRK-06, IRK-09
* **Acceptance criteria:** A systemd unit and socket unit are packaged; a
  Debian package installs the binary, the configuration and the schema
  documentation; the service starts unprivileged where possible and
  escalates only where it must.
* **PCRE1 runtime portability (P1, recorded by
  ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01):** the binary loads PCRE1
  dynamically, and a host without the library cannot run the binary at
  all. The packaging must therefore either link the runtime statically or
  declare the library as a hard dependency of the package. This is
  **mandatory before the production daemon is deployed**; it is not
  resolved by the M1 invariant closure.
* **Next step:** Decide the privilege model of the running service, and
  decide the PCRE1 runtime portability of the packaged artefact.

### IRK-11 — Persistent scheduler

* **Status:** planned
* **Priority:** P1
* **Dependencies:** IRK-06
* **Acceptance criteria:** Scheduled runs produce ordinary jobs through
  the ordinary engine; the schedule is durable; a missed schedule is
  reconciled on restart rather than silently skipped.
* **Next step:** None until the job engine exists.

### IRK-12 — SAS topology and PHY diagnostics

* **Status:** in progress (partial)
* **Priority:** P1
* **Dependencies:** IRK-04
* **Acceptance criteria:** Expander and PHY state are observable as
  topology evidence; link errors are recorded as observations with their
  provenance.
* **Note:** The per-PHY observations are implemented: the negotiated link
  rate, the invalid DWORD count, the running disparity errors, the loss
  of DWORD synchronisation, the PHY reset problems, the SAS addresses and
  the attached PHY identifier are recorded per port and per PHY, and the
  counters are never reset or aggregated. The **expander graph** and the
  diagnosis of a shared transport bottleneck are **not** implemented.
* **Next step:** The expander topology model, in a milestone that has the
  device-ownership model.

### IRK-13 — Production workload-aware maintenance

* **Status:** planned
* **Priority:** P1
* **Dependencies:** IRK-08, IRK-11
* **Acceptance criteria:** Maintenance windows respect observed workload;
  an operation that would interfere with production use is deferred
  rather than forced.
* **Next step:** None until qualification and scheduling exist.

### IRK-14 — Prometheus/VictoriaMetrics integration

* **Status:** planned
* **Priority:** P1
* **Dependencies:** IRK-08
* **Acceptance criteria:** Metrics are exported in a form VictoriaMetrics
  can scrape; the metric names carry the device identity and the policy
  revision; no metric implies a verdict that the evidence does not
  support.
* **Next step:** None until verdicts exist.

### IRK-15 — Real hardware qualification lab

* **Status:** in progress (partial)
* **Priority:** P0
* **Dependencies:** IRK-04, IRK-07, IRK-08
* **Acceptance criteria:** The lab hardware exercises the full pipeline
  against real devices; the results are reproducible; the synthetic
  fixtures used in CI are validated against the real behaviour.
* **Note:** The live SAS inventory lab (LAB-IRK-SAS-INVENTORY-01) is
  defined and its runbook is published. The lab exercises the **inventory**
  only; it is **not** the full qualification, which also needs the
  surface-read scanner (IRK-07) and the assessment engine (IRK-08).
* **Next step:** Execute LAB-IRK-SAS-INVENTORY-01 against the qualified
  executable, and define the expected results for the deliberately
  degraded scenarios.

### IRK-16 — Destructive operations and authorization

* **Status:** planned
* **Priority:** P2
* **Dependencies:** IRK-05, IRK-08, IRK-09
* **Acceptance criteria:** Destructive operations require explicit
  authorisation, proven device ownership and handle-bound identity
  verification; the safety policy that forbids them in M0 is relaxed
  only through an explicit, audited change.
* **Next step:** None. This is deliberately last.

### IRK-17 — Multi-host fleet aggregation

* **Status:** planned
* **Priority:** P2
* **Dependencies:** IRK-09, IRK-10
* **Acceptance criteria:** Reports from several hosts can be aggregated
  without weakening per-host evidence; host identity is part of the
  evidence provenance.
* **Next step:** None.

### IRK-18 — Historical health and predictive analysis

* **Status:** planned
* **Priority:** P2
* **Dependencies:** IRK-08, IRK-14
* **Acceptance criteria:** Historical evidence supports trend and
  prediction analysis; a prediction is distinguishable from an
  observation and from a verdict.
* **Next step:** None.

## Execution environment

The foundation milestone established the Linux-native execution path.
See `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01/linux-native.md`.

| Environment | Role | Status |
|---|---|---|
| GitHub Actions `ubuntu-24.04` | native Linux amd64, authoritative | in use |
| GitHub Actions `ubuntu-24.04-arm` | native Linux arm64 | in use |
| macOS workstation | editing, portable build and tests, static analysis | in use |

A local Linux guest under QEMU was attempted and abandoned as an
unjustified diversion once native runners were identified. It is
recorded as `SUPERSEDED_EXECUTION_ENVIRONMENT`, not as an
implementation failure. No product code depends on it.

**One orphaned QEMU process from that attempt remains** and could not be
signalled from the sandbox: `kill -TERM` and `kill -KILL` are both
denied for it. It is idle at 0.0% CPU and the guest image it depends on
no longer exists, so it cannot perform any further work and cannot
interfere with the build, the tests or the CI runs. The exact blocker
and the operator action are recorded in
`.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01/linux-native.md`. It is
an **environment-cleanup item**, not a product defect.

## First real-world use case

### LAB-IRK-SAS-ADMISSION-01

Automate qualification of a five-drive enterprise SAS RAIDZ2 candidate
fleet behind a multi-expander SAS topology.

This scenario is **registered**, not executed. No part of it has been
performed.

The eventual workflow:

1. Discover devices.
2. Establish physical identity.
3. Check capacity and sector/protection format.
4. Capture baseline SMART and transport evidence.
5. Execute bounded concurrent full-surface reads.
6. Compare health and transport counters.
7. Execute and reconcile extended self-tests.
8. Generate independently reproducible qualification verdicts.
9. Preserve evidence and device admission state.

**Depends on:** IRK-03, IRK-04, IRK-05, IRK-06, IRK-07, IRK-08, IRK-15.
**Owning ACT:** not yet assigned.

## Archive

Completed ACTs and superseded decisions are archived, not deleted. The
archive convention is:

* An ACT's evidence bundle stays at
  `.factory/evidence/<ACT-ID>/` permanently.
* When an ACT is superseded, its board entry moves to
  `.factory/archive/ACT-<ID>.md` with a line stating what replaced it
  and why.
* A superseded ADR is marked `Superseded by ADR-NNNN` at the top of the
  file and keeps its original text. It is never rewritten.
* History is not removed to reduce the size of the active board.

### ACT-IRONKEEPER-READONLY-INVENTORY-01

* **Status:** execution-complete, verdict `INVENTORY_READY_LIVE_ACCEPTANCE_PENDING`
* **Scope:** Implement the first operational storage observation
  capabilities: the Linux discovery, the identity reconciliation, the
  bounded read-only interrogation, the lossless external JSON ingestion,
  the strict storage contracts, the CLI surface and the evidence bundle.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01/`
* **Subject:** see the exit receipt in the evidence directory.
* **Open:** the live SAS acceptance (LAB-IRK-SAS-INVENTORY-01) is
  executed by the operator against the qualified executable. The
  implementation, the contracts, the native Linux CI and the independent
  document validation are established.
* **Next:** the operator action is recorded in the exit receipt; after the
  live acceptance, ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01.

### ACT-IRONKEEPER-M0-CLOSURE-01

* **Status:** execution-complete, verdict `PARTIAL_FOUNDATION`
* **Scope:** Close M0. Correct the narrow acceptance defects that
  independent review identified — the CI toolchain bootstrap, the
  fail-closed requalification decision, the qualification accounting, the
  qualification input identity and the output truncation bounds — and
  qualify the actual subject.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M0-CLOSURE-01/`
* **Subject:** `2c8ef1e2c3108ce4f26821398256d449795b6056`
  (the executable subject; the closure documents are a later commit and
  carry their own identity).
* **Open:** the subject has no native CI run, because the sandbox cannot
  push to the remote. The operator action is
  `git push origin act/ironkeeper-foundation-01-amendment-03`.
* **Next:** ACT-IRONKEEPER-READONLY-INVENTORY-01, once the native run of
  the subject has reached a terminal conclusion with all four jobs
  successful.
* **Follow-ups (nonblocking):**
  * Inject an *actual* failing `git diff` into the selective
    requalification decision. The decision is fail-closed today, but the
    failing-diff path is currently exercised through a broken repository
    rather than through a diff that fails on its own.
  * Make the UTF-8 handling of arbitrary object keys collision-safe
    before any external telemetry ingestion. The repair of invalid bytes
    is explicit today; two distinct keys that repair to the same text
    are not yet distinguished.
  * Qualify less often. The qualification is unconditional today. The
    selective decision may only be given authority again after M1.

### ACT-IRONKEEPER-M0-CI-HANDOFF-01

* **Status:** execution-complete, verdict `PARTIAL_FOUNDATION`
* **Scope:** Correct the CI toolchain verification. `GITHUB_PATH` is a
  per-step environment-command file, so the installation directory
  cannot be reconstructed from it; the verifier now derives the
  deterministic installation path. Establish the production-path
  regression witness and prove it non-vacuous.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M0-CI-HANDOFF-01/`
* **Subject:** `3ad85446cd9561e9d9c5e16deb817aabb855dd6d`
  (the executable subject; the closure documents are a later commit and
  carry their own identity)
* **Remote evidence:** runs 45934380741 and 45934374904 executed the
  entry commit and failed at the step "Verify the pinned toolchain" in
  the amd64, arm64 and validator-qualification jobs; the secret scan
  succeeded. Run 45934831421 executed the corrected verifier: the
  production toolchain verification, the secret scan and the
  authoritative native validator qualification all passed, and only the
  regression fixture failed - which this ACT corrects.
* **Open:** the subject has no CI run; one authenticated push preflight
  was denied. The operator action is
  `git push origin act/ironkeeper-foundation-01-amendment-03`.
* **Next:** ACT-IRONKEEPER-READONLY-INVENTORY-01, once the native run of
  the subject has reached a terminal conclusion with all four jobs
  successful.

### ACT-IRONKEEPER-M0-CLOSURE-01-AMENDMENT-01

* **Status:** execution-complete, verdict `PARTIAL_FOUNDATION`
* **Scope:** Correct the three remaining closure defects: the CI
  toolchain bootstrap seam, the caller-controlled qualification
  authority and the report semantic rule for a truncated findings
  collection. Publish the observed optional-corpus results.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M0-CLOSURE-01-AMENDMENT-01/`
* **Subject:** `f1b9ca0f4f690b9ad053d928aafba82d6ab1c5c3`
* **Open:** the subject has no native CI run. One bounded authentication
  preflight was performed and denied; the operator action is
  `git push origin act/ironkeeper-foundation-01-amendment-03`.
* **Next:** ACT-IRONKEEPER-READONLY-INVENTORY-01, once the native run of
  the subject has reached a terminal conclusion with all four jobs
  successful.

### ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-03

* **Status:** execution-complete, qualification-partial
* **Note:** the predecessor could not authenticate to GitHub from its
  sandbox, so it could not observe a CI run. That observation is
  **historical**: subsequent remote CI runs `45926174624` and
  `45926147466` executed the same commit `c3c4b588` and reached terminal
  conclusions, with the native amd64 and arm64 build-and-test jobs and
  the secret-scan gate successful. The predecessor's own receipts are
  retained unchanged; the remote runs are recorded by the closure ACT.
* **Scope:** Restore the remaining acceptance authority and close M0:
  the validator conformance oracle, the secret-scan report authority,
  the public output contracts, the bounded ingestion, the supported
  reference policy and the qualification workspace ownership.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-03/`
* **Supersedes:** the conformance counts of
  ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02. Its harness loaded the
  expected verdict and never compared it with the observed one, so its
  counts measured activity rather than conformance. The historical
  observation is retained; it is not evidence of conformance.
* **Next:** ACT-IRONKEEPER-M0-CLOSURE-01 (mandatory gates), and then
  ACT-IRONKEEPER-READONLY-INVENTORY-01.

### ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02

* **Status:** done
* **Scope:** Restore the acceptance authority that independent review
  found defective: the mandatory CI gate authority, the secret-scan gate
  authority, the strict numeric contract, the supported schema policy,
  the report semantics, the public output contracts, the bounded
  ingestion and the reproducible validator qualification.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-FOUNDATION-01-AMENDMENT-02/`
* **Replaces:** ACT-IRONKEEPER-FOUNDATION-01, whose `GO_FOUNDATION`
  verdict was withheld by review with the disposition
  `PARTIAL_FOUNDATION`. The predecessor's evidence bundle is **not**
  erased; its contradictions are corrected in place and marked.
### ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01

* **Status:** execution-complete; physical acceptance **assessed** and
  production deployment **performed and verified**
* **Disposition:**
  `FIRST_PHYSICAL_SAS_TERMINAL_RESULT_ASSESSED_AND_DASHBOARD_DEPLOYED`
* **Priority:** P0
* **Scope:** Collect and assess the first physical SAS surface
  qualification result, qualify the accepted dashboard implementation on
  the native Linux laboratory host, deploy it when the physical operation
  allows, and prepare the remaining SAS fleet for subsequent concurrent
  qualification.
* **Entry subject:** branch `act/ironkeeper-device-ownership-safety-01` at
  `8a20f589a258a9e95d7dd3081190291d8f318def` (clean tree), which contains
  the accepted dashboard implementation (`05bac035`, `805e8fca`,
  `8a20f589`). The deployed implementation at entry was
  `d516ba29cc6fb11148dfc99a146363e157277fd1`, executable
  `d9a5fd83cd23c7e7e099f4481849b2728d4a511e0f88c061d9e3e373974ee948`.
* **W0 — physical commissioning observation (not completion):** the
  campaign `job-20261213T153619Z-0001` was found **alive and
  progressing** through the whole work item. Worker unit
  `ironkeeper-job-20261213T153619Z-0001.service`, InvocationID
  `d7e1db4e91b0458498a12d1a3b0615c6`, MainPID `64546`; pinned executable
  equal to the running executable digest `d9a5fd83…ee948`; medium
  `naa.5000c50059ad07db` / `6XS362L10000B2399EB6` / IBM-ESXS ST9900805SS /
  `900185481216` bytes at key `8:144` registration `18`. Coverage rose
  `478860541952` B (`16:31:05Z`) → `505376931840` B (`16:34:30Z`) at
  `145039539` B/s, `stage SCANNING`, checkpoint sequence `109`, no read
  errors published, no live temperature published (contract: it is
  published in the terminal receipt). Maintenance authority digest
  `868c96cb00e45f5858ff6c7d7b439123b7fedafb6413a54aec45d212e2209781`,
  window `2026-12-13T15:36:03Z..23:36:03Z` — **unchanged**.
  `attestation.report` refused with error `1002`: the job has published no
  terminal receipt.
* **W1 — first physical evidence assessment: EXECUTED.** The worker
  terminated at `2026-12-13T17:36:32Z` (unit `inactive`/`dead`,
  `MainPID=0`, `ps -p 64546` empty) and published `terminal.json`
  (`171595` bytes, sha256
  `09a383002d8bbe065682d30dc50ea845093190fc45382a251d780d643255f36a`),
  claimed once through `terminal.json.claim`.
  `attestation.report` now returns the same document instead of error
  `1002`. **Execution disposition `completed`; `sas-used-v1` media verdict
  `INCOMPLETE` (preserved, not repaired).** Coverage: `900185481216` bytes
  read of `900185481216` requested and of capacity, `complete true`,
  `10000` basis points, `858484` transfers, `direct_io true`. Duration
  `7198956` ms (`7198.956` s, `1 h 59 m 58.96 s`), `scan_duration_ms`
  equal, mean `125043892` B/s computed from bytes and duration. Read
  errors: **none observed** — `scsi.read_uncorrected` `0→0`,
  `scsi.verify_uncorrected` `0→0`, `grown_defect_count` `2→2`,
  `non_medium_errors` `55887→55887` (pre-existing, no growth), health
  `pass→pass`, eight SAS phy counters `0→0` on two ports; no failed
  offsets, coverage contiguous from `0`. The durable checkpoint's
  `read_errors` is empty — **unavailable, not zero**. Comparisons: `15`
  total, `7` mandatory, `14` `unchanged`, exactly one `unknown`
  (`scsi.pending_defect_count` unavailable at both points), which is the
  receipt's **only** reason code (`mandatory_observation_missing`).
  Thermal: `122/122` observations `observed`, minimum `29 °C`, maximum
  `31 °C`, approved limit `60 °C`, all `within_limit`. Terminal
  checkpoint: sequence `240`, `stage terminal`, `coverage_source
  terminal_outcome`, `covered_bytes = next_offset = 900185481216`,
  `complete true`, observed `2026-12-13T17:36:31Z`, publication
  `acknowledged true`; `publication_digest` is **historically absent**
  (this worker predates it) and was not manufactured — so the deployed
  dashboard conservatively reports checkpoint durability `unverified`.
  Custody and reservation settled: worker process gone, job `completed`,
  `active_job_count 0`. Independent assessment: the full surface read
  produced no media error, so `INCOMPLETE` reflects an **unavailable
  device capability**, not a media deficiency and not an observation
  failure; `PASS` would overstate the evidence and `FAIL` would invent a
  defect. The complete receipt and the `attestation.report` response are
  exported under `receipts/` in the evidence bundle.
* **W2 — native dashboard qualification: PASSED** on the laboratory host
  (Nim 2.2.4, Linux amd64) at the exact subject, built with the incumbent
  production recipe (`-d:release --opt:speed`, `IRK_BLKID=1`, embedded
  `-d:ironkeeperSourceCommit`). Artefact
  `aca024b4f96b8b63d5f91d5943028fb45f7ce6dd3f959f0b2f92a298d969c0b8`,
  `production` variant, resolves `libblkid.so.1`, references no libblkid
  metadata-writing interface, carries no test seam. Aggregate unit suite:
  **30 suites, 0 failing**; `dashboard-operation-presentation`
  **194 checks**, `dashboard-transport-badge` **36 checks** (the 8 checks
  that execute the served `transportBadge()` in a JavaScript host are
  declared inconclusive — no `node`/`osascript` on this host),
  `service-durability` **193 checks**, i.e. the six Darwin
  service-durability failures are **not reproduced** on Linux and are
  reconciled as macOS environment failures. The accepted artefact was
  served on a **copied** state root (historical jobs only, own socket, own
  port) and its HTML/API verified: identity headings, `identity_confirmed`
  association on the stable WWN, active operations above the inventory,
  collapsed history, explicit missing-telemetry reasons, checkpoint
  durability `unavailable` rather than acknowledged, `abandoned` rather
  than `completed` for a job without a receipt. Browser acceptance remains
  operator-owned.
* **W3 — production deployment: PERFORMED AND VERIFIED.** Both unmet
  preconditions became satisfied when the worker terminated and published
  its receipt, so the recorded procedure in `04-deployment.md` was
  executed in order at `2026-12-13T17:39:58Z–17:40:20Z`. The staged
  artefact's identity was re-verified immediately before installation
  (digest `aca024b4…0b8`, embedded source `8a20f589…`, `d516ba2…` absent,
  `libblkid.so.1` resolved), the incumbent was preserved with
  `cp --preserve` to `/usr/local/lib/ironkeeper/custody/ironkeeper-d516ba2`
  (digest `d9a5fd83…ee948`), the new binary was installed atomically via
  `.ironkeeper.new` + `mv`, and **only** `ironkeeper.service` was
  restarted. Live verification: unit `active`/`running`, `MainPID 133248`,
  InvocationID `5460c6b01cea4309a31a46664491703f`; `system.status` reports
  commit `8a20f589…`, `production`, executable digest `aca024b4…0b8`,
  `executable.failure` empty; dashboard `GET /` returns HTTP `200`
  (`28631` bytes) and `/api/v1/status|devices|jobs|jobs/<id>` all `200`;
  control socket answers; inventory `15` devices; `job_count 3`,
  `active_job_count 0`, so **no job was created or replayed**. The
  campaign is presented with `identity_confirmed` association on
  `naa.5000c50059ad07db`, execution state `completed` **separately** from
  media verdict `INCOMPLETE` and its single reason, terminal coverage
  `900185481216` of `900185481216` (`10000` bp), thermal `29–31 °C`
  against `60 °C`, and checkpoint durability conservatively `unverified`
  because this worker's receipt states no `publication_digest`. The
  receipt (sha256 `09a38300…`), checkpoint (sha256 `8cc1cbd8…`),
  maintenance authority (`868c96cb…`), detector record (`06f55ea2…`,
  4 records) and service configuration are unchanged. No rollback was
  required. Noted honestly: `/usr/local/bin/ironkeeper.prev-d516ba2` is
  **not** a copy of the incumbent (it hashes to `a4a14451…`), so the
  custody copy and the content-addressed pinned executable are the
  authoritative rollback sources. Operator URL unchanged:
  `http://127.0.0.1:9187/` (`ssh -L 9187:127.0.0.1:9187
  root@192.168.50.201`).
* **W4 — remaining SAS fleet:** eight SAS devices reconciled by stable
  identity (`sdf` `naa.5000cca0570377c4`, `sdg` `naa.5000cca07f2dcfc4`,
  `sdh` `naa.5000cca05701ce24`, `sdi` `naa.5000cca01646f504`, `sdj`
  `naa.5000c50059ad07db`, `sdk` `naa.500003950812c18c`, `sdl`
  `naa.50000395081175d8`, `sdm` `naa.5000cca07f2e3d24`), all
  `900185481216` bytes. The remaining seven candidates are named and
  **not authorised**. Firmware revisions are available only for `sdj`
  (`B55E`) and `sdg` (`K2HB`) from the 2026-11-27 observations; the
  inventory publishes no firmware field, so the other six stay
  unavailable rather than guessed. The smallest concurrency increment is
  named, not implemented: a **per-device authority set**
  (`maintenance.d/<key>-<registration>.json`) plus a `max_workers` bound
  defaulting to `1`.
* **Not claimed:** no media qualification — the verdict is `INCOMPLETE` and
  `storage_admission`/`pool_approval` are `not_granted`, so the medium is
  **not** returned to service. No browser acceptance: the deployed
  dashboard serves HTTP `200` and its API documents are verified, but no
  operator has confirmed the rendered page, and the **8 JavaScript-host
  `transportBadge()` checks remain inconclusive** because no JavaScript
  host exists on the qualification machine. No live Witness C. No
  evaluator correction was made. The product is **not** qualified as a
  whole.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-FIRST-SAS-ACCEPTANCE-AND-DASHBOARD-DEPLOYMENT-01/`
  (including `receipts/` — the complete original terminal receipt and the
  `attestation.report` response, byte-identical to the host)
* **Next step:** record operator browser acceptance against the deployed
  service, and decide as a **separate** backlog item whether
  `scsi.pending_defect_count` availability and the missing
  `publication_digest` in this worker generation warrant an
  evaluator/worker correction. The seven unauthorised SAS candidates stay
  unauthorised until an authority document names each of them.

#### PHYSICAL-COMMISSIONING-01 — first native SAS diagnostic receipt (2026-12-14)

* **Status:** `FIRST_PHYSICAL_SAS_DIAGNOSTIC_COMPLETED_WITH_PARTIAL_EVIDENCE`.
  The FINALIZATION-C1R successor `146f349…` is deployed, the first native
  `sas_diagnostics` operation against the surface-qualified candidate ran to a
  durable terminal receipt, and the receipt answers the open
  `scsi.pending_defect_count` question. No architectural change was made.
* **Deployed identity:** subject `146f3498ca062f79c390e47d7fee819ea19a92cc`,
  installed at `/usr/local/bin/ironkeeper`, sha256
  `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1`,
  `build_variant=production`, `source_qualified=true`, built by the host's
  native `Nim 2.2.4 [Linux: amd64]`. Installed atomically (write-then-rename)
  with the conserved seven-entry detector record
  `9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c`; the
  incumbent `da0d60a` / `107a3dad…` executable and its four-entry record are
  preserved under `/root/irk-stage/rollback-pre-c1-146f349-20261214T122600Z/`.
  Only `ironkeeper.service` was restarted; live inventory complete over 15
  devices; all historical receipts conserved byte-for-byte; no operation was
  replayed.
* **Qualification:** the two gates the C1R record lacked were executed at the
  subject in the incumbent checkout (`tree_before 0`, `tree_after 0`):
  `gate_independent_check` PASS (independent `check-jsonschema` 0.31.2 decided
  every verdict) and `gate_secret_scan` PASS (gitleaks 8.30.1, 343 commits, no
  findings). All seven mandatory gates now hold at one subject.
* **Job and receipt:** job `job-20261214T122710Z-0001`, submitted once over
  `/run/ironkeeper/control.sock` under operator authorisation for exactly one
  operation (WWN `naa.5000c50059ad07db`, serial `6XS362L10000B2399EB6`,
  IBM-ESXS `ST9900805SS`, firmware `B55E`, `900185481216` bytes, ten-minute
  window, `allow_wake=true`), against maintenance authority
  `748c437f519cb9212736f8b7fd4020c4372a8a091867d3855217df609cc52f5a` naming
  only `sas_diagnostics`. Terminal receipt
  `/var/lib/ironkeeper/jobs/job-20261214T122710Z-0001/terminal.json`, 65065
  bytes, sha256
  `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f`,
  `service_disposition=completed`, `evidence_complete=true`,
  `evidence_bytes=1956`, `media_verdict=null`. Worker unit
  `ironkeeper-job-20261214T122710Z-0001.service`, invocation
  `a675e208290748f69c48a37ceacdac7c`, `Result=success`, `ExecMainStatus=0`;
  pinned and running digest both `750e2255…`; all device locks free and both
  request claims settled by their terminal receipts.
* **What the receipt establishes:** thirteen `LOG SENSE` commands planned and
  issued, ten answered (`0x00/0x00`, `0x02`, `0x03`, `0x05`, `0x06`, `0x0D`,
  `0x10`, `0x15/0x00`, `0x18`, `0x2F`), three refused by the device with
  `0x05/0x24/0x00` (`0x00/0xFF`, `0x0E/0x00`, `0x15/0x01`), no failed transfer
  and no unattempted command. Ownership admission was complete on every
  provider row with `libblkid 2.41.5`, the version the installed record names.
* **The answer to the open question:** `scsi.pending_defect_count` was
  unavailable because the device **rejects** the subpage that carries it,
  `LOG SENSE 0x15/0x01`, with ILLEGAL REQUEST / INVALID FIELD IN CDB
  (`0x05/0x24/0x00`) naming CDB byte 3, the subpage code. It is an unsupported
  diagnostic subpage observed as a field-level command rejection — not a
  transport failure, not a decoder defect, not a malformed response, not a
  supported-but-unavailable observation, and not an observed count. The
  observation is carried as `unavailable` with a reason, never as `0`. The
  previous campaign's `INCOMPLETE` media verdict was therefore the truthful
  outcome, and it is **unchanged**: `sas-used-v2` was not activated and no media
  or surface claim is made.
* **Partial evidence, stated plainly:** the diagnostic completeness is
  `partial`, not complete. `0x15/0x00` is supported but its parameter list runs
  past the end of the 1024-byte response (`parameter 0x002A`), so
  `background_scan` is `malformed`, `events_complete=false` and
  `background_scan` is the single `missing_measurements` entry; the `0x0E/0x00`
  rejection leaves the start/stop, load/unload and specified cycle counters
  `unavailable`; and the SAS transport page `0x2F/0x00` is preserved as
  undecoded parameter bytes by stated limitation. Telemetry actually observed:
  background scan `waiting_bms_interval_timer`, 34690 accumulated power-on
  hours, 1594 scans performed, 41 decoded events all
  `recovered_via_rewrite_in_place`; zero uncorrected error totals in all three
  directions (read corrected 1950544535 over 1433037704762096 bytes, verify
  corrected 796988762 over 305229452611080 bytes, write 0 over
  85837179589912 bytes); 29 celsius; 20 self-test entries all completed with
  code 0; 55887 non-medium errors.
* **Settlement:** the operator's prior maintenance authority was restored
  byte-for-byte (`868c96cb…`) and remains **expired**, so no window was
  reactivated. No worker, no held device lock and no unresolved reservation
  remains; `active_job_count=0`.
* **Not claimed:** no media verdict, no surface coverage, no pending-defect
  count, no complete background-scan history, no SAS transport health, and no
  re-adjudication of the historical `INCOMPLETE`. No speculative hardening and
  no further physical submission was performed.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-PHYSICAL-COMMISSIONING-01/`
  (`w0-reconciliation.md`, `w1-deployment.md`, `w2-w3-execution.md`,
  `w4-assessment.md`, `w5-settlement.txt`, `commissioning-summary.txt`, and
  `receipt/` holding the complete original terminal receipt plus the RPC and
  HTTP retrievals and the job, submission, manifest, authority, worker and
  custody documents).

### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01 — corrected acquisition, decoding and evidence semantics (2026-12-14)

The first physical diagnostic receipt (`job-20261214T122710Z-0001`, receipt
SHA-256 `61cbc4a2…`) contained enough evidence to reproduce four defects
without touching a disk. This ACT corrected them and re-read the captured
bytes offline.

* **F01 — allocation truncation read as malformation (RED → GREEN).** The
  captured `0x15/0x00` response begins `95 00 c0 10`: it declares 49,168
  payload bytes (49,172 complete) while Ironkeeper had asked for 1,024. The
  parser now distinguishes an allocation-limited response (`truncated=true`,
  `incompleteParameters=1`, `malformed=false`) from a complete response whose
  parameter run does not add up (`malformed=true`).
* **Length-aware acquisition (GREEN).** One bounded expansion per logical
  question. The follow-up allocation is read from the validated header — 49,172
  bytes for this page, never a constant — and is refused when it is
  unrepresentable in the 16-bit field, above the 65,536-byte page ceiling or
  above the remaining evidence budget. The expansion is built by the closed
  builder and sent through the guarded transport, so identity, maintenance
  authority, cancellation and the window are re-checked per command. Every
  limit is published as a `limitations` entry.
* **Logical questions versus transport commands (GREEN).** A question answered
  by two commands is counted once: the question counters stay question counts
  while `transport_commands` and `acquisition_expansions` count commands, and
  `command_evidence` carries `cmd-N`/`cmd-N.2` rows sharing one `question`.
* **Settlement defect found and fixed.** `settleExecution` judged completion by
  `guard.asked == planned.questions.len`; with an expansion the command count
  exceeds the question count, so a successful operation was reported `failed`.
  Completion now requires no unattempted question and no guard stop.
* **F02 — unused slots read as completed tests (RED → GREEN).** The 20-slot
  self-test page is classified from its 16-byte payloads: 1 established
  background extended test at 34,063 power-on hours, 19 unused slots. A zero
  power-on hour and an in-progress result stay established; malformed and
  duplicate slots stay distinct; unused slots emit **no** observation.
  `self_test_slots`, `self_test_established` and `self_test_unused_slots` are
  published beside `self_test_history`.
* **F03 — the informational-exceptions page was not decoded (RED → GREEN).**
  `0x2F/0x00` is now `informational_exceptions` (legacy `vendor_page_2f`
  resolves to it, so historical reports join). The physical
  `af 00 00 0c 0000 03 08 00 00 1d 44 43 00 00 00` yields ASC `0x00`,
  ASCQ `0x00`, 29 °C and "no informational exception reported by that
  observation". A nonzero pair is never normal; vendor parameters are
  preserved undecoded. The `0x0D` and `0x2F` temperatures are two observations
  with their own instants: neither overwrites the other and neither becomes
  zero when unavailable.
* **F04 — evidence semantics (RED → GREEN).** `evidence_semantics` states the
  six dimensions once (execution disposition, diagnostic completeness, command
  roster completion, evidence retention completeness, per-measurement status,
  media verdict); the receipt states the true execution disposition in its
  place; the HTTP receipt endpoint conserves the new members. The dashboard
  handoff is `docs/architecture/diagnostic-report-contract.md`.
* **Conserved facts.** `0x15/0x01` remains `device_rejected` /
  `observed_unsupported` with an **empty** count, never `0`; the 41 preserved
  background-scan events remain an explicitly **incomplete** history, never a
  pending-defect count; `sas-used-v2` was not relaxed; the historical
  `INCOMPLETE` media verdict is unchanged; no physical command was issued, no
  device was opened and nothing was deployed.
* **Offline reinterpretation.** `src/ironkeeper/storage/reinterpret.nim` and
  `tools/reinterpret_receipt.nim` read the original receipt and write a
  separately identified document (`origin: offline_reinterpretation`, decoder
  `irk-scsi-diagnostic-offline-v1`, receipt path, digest `61cbc4a2…`, job id,
  interpretation timestamp). The receipt digest is unchanged and the
  reinterpretation never enters the job registry.
* **Qualification.** New witnesses `A01–A12` and `D01–D10` (107 checks) plus a
  production composition/retrieval witness (21 checks incl. RPC, HTTP and
  restart). Four focused reversals each failed their intended witness and were
  restored byte-exact; the fourth exposed a genuine gap (a composition-path
  informational-exceptions witness), which was added. Native gate on the pinned
  Linux host (x86_64, Nim 2.2.4): aggregate unit `ok unit-suites`, contract
  suites `ok`, `embed_schemas --check` `OK (12 schemas, no drift)`. The macOS
  `service-durability` environmental failures (systemd unit state unobservable)
  were reproduced identically at ENTRY_HEAD `49c51e43…` and pass on the host.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01/`
  (`w0-…` through `w5-…` probes and reversal records,
  `offline-reinterpretation.json`, and the staged artifact manifest).

### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01-C1 — evidence correction fix-forward (2026-12-14)

A bounded fix-forward of four review findings on the `1a27e149` correction. The
predecessor F01–F04 corrections were preserved; the subject is ENTRY_HEAD
`2209ae4c…`.

* **W1 — realistic large response (RED → GREEN).** The incumbent parser's
  parameter bound was `512`, which could not represent a protocol-correct
  `0x15/0x00` page carrying 2,048 event parameters. `MaxLogParameters` is now
  `16384`, explicit and finite, derived from the 65,536-byte maximum admissible
  response (at most 16,383 parameters). A 49,172-byte page (12-byte status
  parameter + 2,048 × 20-byte events) traverses `parseLogPage`,
  `decodeBackgroundScan`, acquisition (1,024-byte prefix + one 49,172-byte
  expansion), guarded composition and `toJson` with every event conserved and
  the whole response retained (`rawLength` 49,172, `rawHex` 98,344 chars).
  Fixture transport gained an explicit `allocation_limited` flag so a
  variable-length device is represented honestly, and the operational harness
  gained `large_response()`/`large_scan_page()`.
* **W2 — observation truthfulness (RED → GREEN).** Informational-exceptions
  observations now require the answer to be `answered`/`truncated` **and** the
  field to be present: an unattempted page, guard refusal, device rejection,
  transport failure or missing parameter zero yields `unavailable`, a
  malformed/truncated parameter yields `invalid`, and a temperature of `0x00`
  is treated as the standard "not reported" sentinel. No unavailable evidence
  is ever published as an observed `0` or an observed empty string. Duplicate
  self-test identity detection moved **before** classification so unused/unused,
  unused/established and established/unused repetitions all resolve
  deterministically: both occurrences become `stsDuplicate`, the earlier one is
  demoted (an established slot is withdrawn and the unused count decremented),
  the roster is reported incomplete and the detail names the repetition.
* **W3 — accounting and reinterpretation (RED → GREEN).** Expansion
  affordability is `evidenceBudget - retainedPrefix`, so both responses of a
  question are charged. `assessment.acquisition_expansions` counts only issued
  expansions and the new `refused_expansions` counts refusals
  (reason `refused_by_authority`). `questionsAsked` is the authoritative
  logical-question count and completion requires every planned question to be
  attempted with none unattempted. The offline reinterpretation separates
  `inherited_limitations` (the receipt's own historical limits) from
  `decoder_limitations` (what the current decoder still cannot do), keeps their
  union in `remaining_limitations`, and states corrected counts **only** when
  the corrected reading established them.
* **W4 — qualification and delivery.** Three committed EOF whitespace errors
  were removed. Focused production-path witnesses were run (this ACT adds
  `L01–L07`, `E01–E10`, `F01–F03`, `G01–G05`; the correction suite holds 296
  checks), each finding was reversed to prove non-vacuity and the reversal was
  restored byte-exact with digests verified. The derived
  `offline-reinterpretation.json` was regenerated with the corrected decoder;
  the original receipt digest `61cbc4a2…` is unchanged. The historical
  `INCOMPLETE` media verdict, the unsupported pending-defect semantics (`count`
  empty, `count_observed` false) and the explicitly incomplete 41-event history
  are conserved. No physical command, no device wake, no deployment and no
  profile activation was performed.
* **Qualification at the committed subject.** The subject was committed with
  explicit pathspecs (`0e1393a9…`, parent `2209ae4c…`), exported with
  `git archive` (provenance file carries the commit) and built on the pinned
  Linux host (x86_64, Nim 2.2.4) by the repository's authoritative gate
  `tools/gate_build_test.sh`: every label `ok`, ending `gate: PASS build-test`
  (four type-checks, build, unit 45 suites incl. `scsi_diagnostic_correction`
  296 checks, contract 90 + 6 checks, integration 101 checks, isolation 4 + 2
  concurrent runs). `embed_schemas --check` reports `OK (12 schemas, no drift)`.
  The independent `check-jsonschema` validation is **not established**: neither
  the host (no `pip`, no module) nor the workstation provides the validator, and
  this is recorded as an environment limitation, not claimed as a pass. Exactly
  one successor artefact is staged — `/root/ironkeeper-staging/0e1393a/ironkeeper`,
  sha256 `fa0b0f69…`, 3,785,256 bytes, `build_variant=production`,
  `source_commit=0e1393a9…`, `source_qualified=true`, no test seam compiled in —
  and `1a27e149…` is marked superseded beside its retained staging record.
  Nothing was deployed.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01-C1/`
  (`w1-large-response.txt`, `w2-observations.txt`, `w3-accounting.txt`,
  `w4-qualification.txt`).

### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01-C2 — informational exceptions, evidence-derived interpretation and same-job restart (2026-12-14)

A bounded fix-forward of findings F01–F09 on the C1 correction. The subject is
entry head `bdc78196…`; the implementation commit is `0f6244f7…` (parents
`530e248f…` and `066e94b2…`). The protocol oracle was taken from published
documentation and an independent implementation, never from Ironkeeper's own
decoder or tests: Seagate SCSI Commands Reference Manual Rev. J (100293068)
§5.2.12, Table 312, pp. 337–338, and smartmontools `scsicmds.cpp`
`scsiCheckIE()`.

* **W1 — protocol correctness (F01, F02).** `0x00` in the temperature field is a
  *saturated observation* (at or below 0 °C), not "not reported"; `0xFF` is the
  unavailable sentinel and never an ordinary temperature; an absent field stays
  unavailable. The distinction is carried by an explicit bounded observation
  (`temperatureAtOrBelowZero` rendered `≤ 0 °C` by
  `informationalExceptionsTemperatureText`) plus the raw encoding
  (`temperatureRawEncoding`) and the source command, so no exact negative value
  is invented and no plausibility filter silently discards an unusual but valid
  encoding. "No exception reported" is now keyed on **ASC alone**
  (`noExceptionReported = asc == 0`); an ASCQ accompanying a zero ASC is
  preserved raw with its meaning explicitly unestablished
  (`ascqMeaningEstablished=false`). The historical physical response
  `af00000c0000030800001d4443000000` still reads ASC `0x00`, ASCQ `0x00`, no
  exception, 29 °C. The defective test expectations were corrected with the
  decoder, not beside it.
* **W2 — evidence-derived reinterpretation (F03).** `reinterpretReceipt()`
  separates `inherited_limitations` (only what the receipt itself evidences,
  through `acquisitionLimitation`/`backgroundScanLimitation`/
  `pendingDefectLimitation`) from `decoder_limitations` (what the current
  offline interpreter still cannot establish). An empty receipt acquires no
  device-specific assertion. Pending defects keep the input-evidence distinction
  (absent / unattempted / guard refusal / transport failure / conclusive
  rejection / inconclusive rejection / measurement / malformed) and the
  original device's unsupported capability remains unsupported with an absent
  count — never zero. Background-scan completeness describes the acquired page's
  event roster, not the device's lifetime.
* **W3 — same-job large-response restart (F04, F06, F07, F09).** The operational
  witness is parameterised by the actual job and its evidence identity (job,
  attempt, request, worker unit and InvocationID, executable pin, receipt path
  and digest, journal position, registry and invocation roster) instead of
  `POSITIVE_JOB`. The 49,172-byte response (2,048 events, 98,344 expanded hex
  characters, 13 logical questions, 14 transport commands, 1 expansion) is
  carried across a control-plane restart in one chain: submission → real systemd
  worker → guarded fixture transport → both acquisition responses → durable
  receipt → exact receipt over RPC → complete report over HTTP → restart →
  disposition, bytes, digest, event roster and order, and both raw literals
  conserved → identical request refused without replay → journal, registry and
  invocation roster unchanged. Event timestamps are accumulated power-on
  **minutes** (1..2048, bounded by the status parameter's accumulated operating
  time), not hours, and are never described as observations of the physical SAS
  device. The witness client's RPC reader is bounded (8 MiB, 180 s monotonic
  deadline), validates the complete JSON-RPC response and releases the socket on
  success and on exception. Campaign result: **113 checks, 0 failures**.
* **W4 — qualification and delivery (F05, F08).** Rebuilt with the repository
  pin (Nim 2.4.2, `tools/install_nim_toolchain.sh`, invocation-local, global
  compiler untouched), not the 2.2.4 used for the C1 artefact. Authoritative
  gates at `0f6244f7…`: `gate: PASS build-test` (exit 0), `gate: PASS
  schema-drift` (12 schemas, no drift), and `gate: PASS independent-check`
  (exit 0) using the recovered isolated `check-jsonschema 0.31.2`. Exactly one
  successor executable is staged at
  `/root/ironkeeper-staging/0f6244f71ca0baccc77a521fdc91203159629038/ironkeeper`,
  sha256 `df06f9cc…`, 3,784,896 bytes, `build_variant=production`,
  `qualified=1 dirty=0`, libblkid linked and no libblkid writing interface, no
  test seams; the corrected offline reinterpretation stands beside it
  (`2b11d52f…`). `0e1393a9…` is retained and marked superseded. The dashboard
  contract now documents saturated-zero and unavailable temperature encodings,
  raw versus interpreted ASCQ, diagnostic versus execution completeness,
  acquisition versus lifetime completeness, and historical versus current
  limitations. F08's inaccurate commit description is corrected in a new
  authored account rather than by editing the captured logs.
* **Evidence:**
  `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01-C2/`
  (`w0-oracle-and-reconciliation.txt`, `offline-reinterpretation.json`,
  `w3-operational-campaign.log`, `w4-qualification.txt`,
  `w4-evidence-account.txt`).


### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2 — residual dashboard findings (2026-12-15)

* **Status:** in progress — W1 and W2 attested, W3 landing, W4–W6 outstanding.
* **Board reconciliation:** this file **is** the incumbent epic board and the
  product roadmap. The predecessor account for this dashboard work asserted that
  no separate epic-board file existed; that assertion was wrong. The execution
  ledger is a coordination record and does not replace this roadmap.
* **Entry authority:** `b048b40d75fdb6da0ac6febadb6185ecebadc5ef` on
  `act/ironkeeper-device-ownership-safety-01`; history linear and compatible
  (`0ee6313 → ac9528d → 2fe05f6 → b048b40`); deployed `146f349` is an ancestor.
* **R01 (event oracle).** The entry oracle reconstructed paginated identities
  from `(index, lba)` only and accepted a substituted sense key/ASC/ASCQ and a
  flipped `unresolved`. Corrected to full semantic event conservation; E01–E15
  and H01–H17 controls pass (38 controls, 0 failed). Attested.
* **R02 (histogram oracle).** The entry oracle accepted a double-counted and
  omitted address and accepted the removal of `lba_observations`. The production
  partition is now mathematically correct and documented; the oracle derives the
  expected partition independently. Attested.
* **R03 (bounded retrieval, cache bounds).** Receipt observation, derived
  interpretation binding and the diagnostic projection now share the incumbent
  `atomic.observeFile` bounded read, with the digest computed from exactly the
  accepted bytes; the evidence index is bounded by an explicit entry count (64)
  and byte budget (64 MiB) with eviction that never hides evidence. B01–B15
  exercised. Attested.
* **R04 (frontend derived cache).** Original projections are reused as immutable;
  derived interpretations are reused only inside a 4000 ms freshness contract and
  are never retained when the answer is unavailable, refused, malformed or
  unbound; retention is bounded at 24 entries. C01–C12 witnessed against the
  **served** script with RED on the entry document for C02/C04 and GREEN after
  correction. Attested.
* **R05 (browser witness integrity).** The predecessor claim that
  `document.activeElement === control && control.parentNode !== null` proved the
  focused control survived body replacement is **withdrawn**: the shim removes
  children without detaching them, so it proves nothing about attachment. The
  shim-based tests remain valid JavaScript **logic** witnesses only.
  **Browser acceptance is `BROWSER_ACCEPTANCE_PENDING_OPERATOR`** — no browser
  automation exists in the execution environment (JXA is a JS engine, not a
  browser). The operator checklist is UI01–UI22 in the ACT evidence
  (`05-browser-witness.md`).
* **R06 (repository hygiene).** The committed
  `tests/operational/__pycache__/w2_witness.cpython-312.pyc` is removed and
  `__pycache__/`/`*.pyc` are ignored. The five files named by the digest carry no
  trailing whitespace and are newline-terminated. The captured raw witness log
  with its EOF blank line is conserved byte-for-byte (2,346 bytes).
* **Not yet established (do not read as done):** the implementation subject is
  not committed; no pinned native gate has run (Nim 2.4.2 / linux_amd64 / orc /
  IRK_BLKID=1); no production candidate is staged or served; browser acceptance
  is pending. Dashboard implementation is intended to be **frozen** after
  commissioning acceptance, subject only to concrete reproduced defects.
* **Unchanged mission:** physical SAS fleet qualification remains outstanding and
  is not advanced by this ACT.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2/`.


### ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2-CONTINUATION-01 — bounded observation, index accounting and observation states (2026-12-15)

* **Scope actually performed.** `W0` (repository and gate reconciliation) and
  `W1` (F01–F03). `W2`–`W5` were **not** executed and no condition belonging to
  them is claimed. This entry records what exists, not what was intended.
* **Implementation commits.**
  `bf25ed1499c3450dbe73d1a290ee4c2e5846fdee` (tree
  `14fb1306fe0287e5f8130909595926e75f5d4d9f`) corrects the production modules;
  `a0f5ae53ccde5b35eaa67d84761ce0b49f8f2e6a` (tree
  `e0ff57e07279a0063c35fe60f03a5becf2622c50`) adds the witnesses. Both descend
  from the entry subject `588e9cc…`.
* **F01 (bounded read) — corrected.** `atomic.readBounded` checked a size and
  then read the pathname unbounded, and `observeFile` inspected the path with
  `stat` before calling it, so growth between the two operations was read whole
  and a replaced name could substitute another object. Both now use the
  incumbent descriptor authority: one `open` (non-blocking, close-on-exec),
  `fstat` on the descriptor, at most `limit + 1` bytes consumed, the declared
  size reconciled against the bytes accepted, the digest computed from exactly
  those bytes, `EINTR` retried, no `readFile` fallback and no second open.
  `FileObservationKind` gained `fokTooLarge`.
* **F02 (index accounting) — corrected.** The `receiptAbsent` branch dropped an
  entry without retiring its byte count or its last-use stamp. There is now one
  removal authority (`forgetReceipt`) for absence, unobservability, invalid JSON,
  oversize, replacement and eviction, and `residentBytes` is derived from the
  entries, so occupancy equals the sum of the retained versions by construction.
  The 64-entry and 64 MiB limits are unchanged.
* **F03 (observation states) — corrected.** `too_large` was inferred from a
  reason string and an unobservable receipt was reported as a missing one. The
  dispositions are now typed: `no_terminal_receipt`, `receipt_empty`,
  `receipt_unobservable`, `receipt_too_large`, and `absent` / `unobservable` /
  `too_large` / `malformed` / `refused` / `bound` for a derived interpretation.
  An unreadable or oversized receipt never establishes a derived binding.
* **Witnesses.** `tests/unit/service_bounded_evidence_tests.nim`, registered in
  `tests/unit/all_unit_tests.nim`: BR01–BR15, CA01–CA15 and SB01–SB14 (the same
  states through `terminalReceipt`, `derivedInterpretationDocument` and the HTTP
  `route`). BR07 grows the object after the descriptor inspection and before its
  bytes are consumed, through a seam that exists only under
  `-d:ironkeeperTestSeams`; it does not observe a larger file twice.
  Result on the pinned toolchain: `service-bounded-evidence (104 checks)`, exit
  0, and `gate: PASS build-test` on the same tree. Reverting the corrections
  fails 12 of those checks (BR05, BR07, CA05–CA11, CA15).
* **Qualification status — deliberately not claimed.** The eight mandatory gates
  were **not** run as a subject-bound sweep; `gate_build_test` passed once on the
  working tree and is not a substitute for `W4`. No production executable was
  built for release, nothing is staged under `/root/ironkeeper-staging/`, no
  isolated candidate was served and browser acceptance was not attempted.
  `mutation_isolation` still fails 8/4 (successor) and 7/5 (entry); this
  continuation diagnoses but does **not** correct it: the publication probe
  archives its sandbox from a repository it is not running in, so the four
  `publication-boundary` failures are recorded before the publication invariant
  is observed at all.
* **Production unchanged.** `/usr/local/bin/ironkeeper`
  `750e2255756608ceb82d820cf34374669696e5155fab54201ee4f9cd5d62b9e1`,
  `ironkeeper.service` not restarted (`MainPID=1012017`, started 2026-12-14
  15:26:03 MSK), detector record `9ca2dbe6…`, both historical receipts
  byte-identical, maintenance authority unchanged, no worker submitted.
* **Dashboard status.** Source development remains **frozen** for this ACT; no
  feature was added. `IRONKEEPER_DIAGNOSTIC_DASHBOARD_CORRECTION_INCOMPLETE` is
  the truthful disposition of the continuation: W2–W5 are outstanding, so the
  dashboard cannot be described as qualified, staged or commissioning-ready, and
  `GO_OWNERSHIP_SAFETY` is **not** claimed.
* **Physical mission unchanged.** No device was opened, no diagnostic was
  submitted, no profile was activated and no storage was admitted. The seven
  remaining SAS disks and the capability-aware `sas-used-v2` decision remain
  outstanding and are not advanced by this ACT.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-DASHBOARD-01-FINALIZATION-01-C2/09-continuation-reconciliation.md`,
  `…/10-bounded-read-and-cache.md`, `…/acceptance-continuation.json`.


## ACT-IRONKEEPER-M2-QUALIFICATION-AND-DELIVERY-CONVERGENCE-01

**Disposition: `IRONKEEPER_DIAGNOSTIC_DASHBOARD_READY_FOR_OPERATOR_ACCEPTANCE`**

Entry `4d6b66c6e8e804a214557c7f5ccacdd736188051` / tree
`91c393aee8fb180b477231dd8785300f211d0142`; final subject
`ed9d1adca508b9cab1fb87384a984d79229a2792` (src `025a0e8f`, tests `90c7c10f`,
schemas `05ceda8c` conserved, tools `7a672273`), six files.

* **Predecessor campaign settled.** `gate_storage_non_vacuity` in
  `/root/irk-w4-campaign-4d6b66c` reached `CAMPAIGN_DONE` with exit 0 after 58 m
  32 s and 27 mutations retired. Its predecessor disposition `UNOBSERVED` was
  wrong: the gate executed and passed. No duplicate campaign was launched.
* **Mutation isolation — root cause found.** `cleanup()` in
  `gate_storage_non_vacuity.sh` decided ownership **by location** (a hardcoded
  `/tmp/*`, `/var/folders/*` allow-list) while the tree came from `mktemp -d`,
  which honours `$TMPDIR`. A run whose `$TMPDIR` was `/root/irk-w4b-tmp` left its
  tree behind **on a normal, uninterrupted exit** — established by A/B with only
  `$TMPDIR` differing (`A_LEFT=0`, `B_LEFT=1`). That single fact falsified every
  process-lifecycle hypothesis. `gate_mutation_isolation.sh:386` also printed a
  fixed "an injected interruption reached the primary tree" for any `FAILED>0`,
  and the oracle scanned all of `$TMPDIR` instead of the run's subtree.
  Corrected by provenance-based removal plus verification, `restore; cleanup ||
  exit 1`, a run-owned `$TMPDIR`, a narrowed oracle, labelled verdicts and a new
  `cleanup-failure` control. MI01 reproduced 11/1, corrected 13/0, MI11 reversal
  reproduced 11/2, MI10 roster conserved (0 removed, 1 added).
* **F17–F22 adjudicated.** F17 REPRODUCED_CORRECTED (kind/contradiction checks in
  `diagnosticReceiptFailure`; RED 18/217 → GREEN 217/217). F18
  REPRODUCED_CORRECTED (`diagDigestShape` 64-lowercase-hex plus request/job
  binding at both `diagCachePut` sites; reversal fails exactly FC13–FC15). F19
  REPRODUCED_CORRECTED (`linkEscape` on the derived interpretation path; 220/220).
  F20 PREEXISTING_CONTRACT (`witnessOrphanedClaimReclaim`; SY14 relabelled to
  "terminal publication claim" and now exercises republish refusal). F21
  PREEXISTING_CONTRACT (BR01–BR15, CA01–CA15 conserved and re-executed). F22
  REPRODUCED_CORRECTED (trailing blank line removed, `git diff --check` clean).
* **Eight gates established PASS by execution** at `ed9d1ad` in
  `/root/irk-w3-campaign-ed9d1ad`: required 8, pass 8, failed 0, unobserved 0,
  waived 0; mutation 13/0; `clean_after yes`, `tmp_leftovers 0`.
* **Staged candidate.** `/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper`
  sha256 `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3`,
  4 207 952 bytes, ELF64, build ID `a1579d86…`, production variant, embedded
  `ed9d1ad`, libblkid 2.41.5, no writing interfaces, 0 test seams against a
  detecting control of 1 in the testing build. Detector record `9ca2dbe6…`
  (7 entries) reconciled as applicable and not repeated. Corrected
  interpretation `4b18a53e…` derived from an immutable copy; the original
  `61cbc4a2…` is unchanged.
* **Actually served.** PID 2147832, PPID 1, `/proc/<pid>/exe` = `4b15eea8…`,
  isolated state root `/root/irk-w5/state`, port 19187. Live HTTP 15/15, live
  RPC 14/14 (55-byte request → 1 026-byte document, 0.30 s), restart
  conservation PASS (same digests, 4 jobs, no new job).
* **Operator handoff.** `ssh -N -L 19187:127.0.0.1:19187 root@192.168.50.201`
  then `http://127.0.0.1:19187/` — verified from the operator workstation
  (HTTP 200, 86 202-byte document, CSP meta present). Stop with `kill 2147832`.
* **Browser disposition.** `BROWSER_ACCEPTANCE_PENDING_OPERATOR`. No real
  browser is automatable here and JSC is not a browser, so no UI01–UI22 claim and
  no screenshot is made. This is the permitted handoff state because the
  qualified candidate is running and accessible.
* **Large-response evidence.** Conserved by reference with applicability
  established by code identity (pagination path byte-unchanged; `state.nim` adds
  only `diagnosticReceiptFailure` and `derivedInterpretationDocument`; `http.nim`
  untouched) plus a live bounded-pagination probe (page size 50, out-of-range
  pages return an empty slice). Limitation recorded: the 2,048-event roster was
  not re-served, because its fixture root no longer exists and fabricating one
  would manufacture evidence.
* **Production conservation.** Unchanged all the way through:
  `/usr/local/bin/ironkeeper` `750e2255…62b9e1`, `MainPID=1012017`,
  `NRestarts=0`, both historical receipts byte-identical, detector record and
  maintenance authority unchanged, 4 jobs, 0 active workers. Nothing restarted,
  replaced, admitted or submitted.
* **Still pending, deliberately.** Production deployment awaits operator
  approval; physical commissioning and the remaining SAS fleet are untouched;
  `GO_OWNERSHIP_SAFETY` is **not** claimed. Source qualification is not
  physical-device acceptance.
## ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1 — bounded presentation correction

Corrective successor of `ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01`. Ten review
findings were settled, the corrected presentation was frozen, qualified under the
pinned compiler and staged as one served candidate.

* **Findings F01–F10.** All ten are `REPRODUCED_CORRECTED` in
  `01-review-finding-dispositions.json`. Two changes are worth remembering: the
  predecessor's gate runner never pinned the compiler (it inherited Nim 2.2.4 from
  `PATH`), and `appendDiagnosticPanel` had no caller at all after the tab redesign —
  the capability was built and unreachable, not merely renamed.
* **Qualified implementation subject.** `9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8`
  (tree `5d0030bf…`, `src` `b96fbdf1…`, `tests` `682fad17…`). `schemas`
  `05ceda8c…` and `tools` `7a672273…` remain byte-identical to entry.
* **Qualification toolchain.** Nim **2.4.2** (`/root/irk-c2/nim/nim/nim-2.4.2/bin/nim`,
  sha256 `c0300375…`), ORC, Linux amd64, `IRK_BLKID=1`,
  `check-jsonschema` 0.31.2, `gitleaks` 8.30.1. The pin is applied per invocation
  because the repository toolchain pin was not changed.
* **Eight-gate matrix — 8/8 PASS** at that exact subject: `gate_build_test`,
  `gate_schema_drift`, `gate_independent_check`, `gate_secret_scan`,
  `gate_mutation_isolation`, `gate_storage_non_vacuity`,
  `gate_requalification_decision`, `gate_fault_injection`. Campaign log sha256
  `ec60dc34…`; `gate_storage_non_vacuity` alone ran 58 minutes of real non-vacuity
  execution.
* **Qualified artifact.** `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd`,
  4,261,192 bytes, ELF x86-64, build ID `eeb9ae5d…`, production variant,
  `source_qualified=true`, links `libblkid.so.1` with no metadata-writing interface.
  Test-seam exclusion was demonstrated with a *detecting* control
  (`IRONKEEPER_TEST_TOOL_DIR`: 0 in production, 1 in the test variant).
* **Current comparison candidate.** `http://127.0.0.1:19188/` serves that artifact
  from `/root/ironkeeper-staging/9d86f0ca…/`. The qualified predecessor on
  `19187` is untouched. The superseded preview (`e6435e1a…` / `44300523…`) is
  preserved and is **not** deployment-authorised.
* **Browser acceptance.** `BROWSER_ACCEPTANCE=PENDING_OPERATOR`. No real browser was
  exercised; all 24 B-properties are unobserved, and no screenshots are claimed.
  `BROWSER_ACCEPTED` and `PRODUCTION_DEPLOYMENT_AUTHORISED` are **not** claimed.
* **Large-response witness.** `HISTORICAL_LARGE_RESPONSE_EVIDENCE=CONSERVED`,
  `FINAL_SUBJECT_LARGE_RESPONSE_REEXERCISED=false`. The fixture that produced the
  2,048-event roster was not recovered and no synthetic roster was substituted.
* **Open serving defect, recorded not fixed.** An out-of-range or negative event page
  is *served* (`events/9999` → 200) instead of refused; only non-numeric pages are a
  `400`. The route is service code outside this ACT's authorised scope, so it is
  reported with a reproduction for a later decision.
* **Production deployment.** Not performed, not authorised. Production
  `/usr/local/bin/ironkeeper` `750e2255…62b9e1`, `MainPID=1012017`, `NRestarts=0`,
  both historical receipts (`09a38300…`, `61cbc4a2…`), the detector record
  (`9ca2dbe6…`) and the expired maintenance authority (`868c96cb…`) are all
  unchanged; 4 jobs, 0 active workers; no physical operation was issued.
* **Still outstanding across the epic.** Native diagnostic physical validation on the
  remaining SAS fleet; the seven remaining SAS candidates remain unauthorised; the
  proposed `sas-used-v2` profile remains **inactive**; multi-device maintenance
  authority remains pending and the installed one is expired; the large-response
  serving witness and `NV05` remain unexecuted.
* **Terminal disposition.** `IRONKEEPER_DASHBOARD_VISUAL_HIERARCHY_SERVING_INCOMPLETE`
  (**D2**): source corrections complete, eight-gate native qualification passed, one
  qualified artifact staged and serving — but a mandatory serving property
  (large-response) is unexecuted and one live HTTP check fails. M2 is **not**
  complete and ownership safety is **not** globally qualified.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C1/`
  (`00`–`14`, `01-review-finding-dispositions.json`, `acceptance-results.json`,
  `MANIFEST.sha256`).


## ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2 — bounded serving contract correction

**Status:** `IRONKEEPER_DASHBOARD_CORRECTION_INCOMPLETE` (class **D4**).
M2 is **not** complete. `GO_OWNERSHIP_SAFETY` is **not** claimed.

* **Final implementation identity:** NOT FROZEN. Two implementation changes
  exist: `2356870ac7a316c3cb5f89f697e050dee0f3a249` (pagination domain: three
  responsible authorities) and the F14 checkpoint-publication member
  correction carried in the same commit as this section. No subject-bound
  qualification label is attached to either.
* **F11–F20 dispositions:** F11 `BLOCKED`
  (`PREVIEW_ISOLATION_ENFORCEMENT_BLOCKED`); F12 `REPRODUCED_CORRECTED`; F13
  `NOT_EXECUTED`; F14 `REPRODUCED_CORRECTED` (member selection; the CP01–CP08
  population was not executed); F15, F16, F17, F18, F19, F20 `NOT_EXECUTED`.
* **Historical acceptance-identifier reconciliation:** AC29 and AC30 narrowed
  (absence of reference is not enforced inability); AC32 historical FAIL with
  UX01–UX22 retired as `HISTORICAL_DEFINITION_UNRECOVERED`; AC33 withdrawn
  (NV05 was never executed); AC46 historical FAIL; AC47 narrowed (refusal was
  established, positive retrieval was not); AC48 `NOT_EXECUTED` and mandatory;
  AC53 truthfully pending operator; AC58 narrowed. The remaining 49 claims are
  conserved as subject-bound evidence at `9d86f0c` and do not transfer.
* **Eight-gate qualification:** **0 established, 8 unobserved, 0 failed, 0
  waived.** The C1 campaign (8/8 at `9d86f0c`, log
  `ec60dc34…`) is conserved but its applicability to this subject was never
  established, so it is not counted. No gate was waived.
* **Staged artifact:** none. Only a scratch witness build exists
  (`/root/irk-c2-w2/build/ironkeeper`, 4 248 528 B, built from `2356870` with
  Nim 2.4.2/ORC without `IRK_BLKID=1`). It is not staged, not qualified and not
  served as a candidate.
* **Enforced candidate isolation:** **not established.** Both previews remain
  unconfined root processes on loopback. No `ISO01`–`ISO15` witness was taken,
  and no configuration assertion is offered in place of a boundary.
* **Large-response serving result:** established **on the witness fixture**,
  not on a candidate: 2 048 events / 50 per page / 41 pages / final page 48,
  all 41 pages over real HTTP, exact decimal-string LBAs with values above
  2^53−1, zero duplicates, zero omissions, two independent histograms each
  conserving 2 048, and an identical whole-roster digest across an isolated
  restart. Non-vacuity: reversing only the out-of-range guard failed exactly
  `PG04`/`PG04b` and was restored byte-for-byte.
* **Live HTTP and positive RPC results:** pagination route campaign 21/0 and
  conservation campaign 6/0 against the scratch instance. `attestation.report`
  was **never** exercised with a valid job; positive retrieval remains
  unestablished.
* **Restart conservation:** identical roster digest before and after restart on
  the scratch instance; the empty-roster convention survived it. No candidate
  restart conservation.
* **Operator URLs:** `http://127.0.0.1:19187/` (comparison, `4b15eea8…`) and
  `http://127.0.0.1:19188/` (successor, `0a81b159…`) — **both unchanged**, both
  unconfined. Forward with
  `ssh -N -o ExitOnForwardFailure=yes -L 19187:127.0.0.1:19187 -L 19188:127.0.0.1:19188 root@192.168.50.201`.
* **Browser acceptance:** `BROWSER_ACCEPTANCE=PENDING_OPERATOR`. No browser was
  exercised; no `B01`–`B24` observation is claimed.
* **Production deployment:** **pending and unauthorised.**
* **Physical diagnostic expansion validation:** pending and unauthorised.
* **sas-used-v2:** proposed and **inactive**.
* **Multi-device maintenance authority:** pending.
* **Remaining seven SAS candidates:** unauthorised.
* **Production conservation:** executable `750e2255…`, MainPID `1012017`,
  surface receipt `09a38300…`, diagnostic receipt `61cbc4a2…`, maintenance
  authority `868c96cb…`, checkpoint `8cc1cbd8…`, detector record `9ca2dbe6…` —
  identical at entry and closure. No physical operation was performed.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2/`
  (`00`–`10`, `01-review-dispositions.json`, `acceptance-results.json`,
  `MANIFEST.sha256`). Acceptance matrix: 12 PASS, 5 FAIL, 15 NOT_EXECUTED,
  1 BLOCKED of 33.
* **Next activity:** operator decision. The first unestablished boundary is
  `C204` (enforced preview isolation); nothing downstream of it can be claimed
  until a real containment boundary exists.

## ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01 — correction closure and qualified delivery

Parent: `…-C2-FINALIZATION` (last disposition D4). Final disposition: **D2 —
`IRONKEEPER_DASHBOARD_SERVING_CONTRACT_INCOMPLETE`**, because one service-level
semantic witness and the operator browser observation remain outstanding. This
section records the final subject; it does not claim M2 closure.

* **Final source and freeze:** commit
  `e48c3f2a89f472d9122abab8a6afacc141b11c8c`, tree
  `444d46ec1f7299305586679341cf741b5e358b62`, 28 files, +2501/−166, committed with
  explicit pathspecs on `act/ironkeeper-device-ownership-safety-01`. The exact
  checkout was materialised on the lab host from a git bundle and verified
  byte-for-byte (`DIRTY=0`, zero `NV*.nim` remnants, no generated binaries).
* **Product corrections settled:** F21 canonical decimals, F22 semantic surface
  receipt admission, F23 independent diagnostic dimensions, F28 absent/empty
  roster semantics, F31 ingestion crash. All 23 reversals declare independent
  expected-failure sets and discriminate on observed-equals-declared
  (`passed=23 failed=0 manifest=23`, `UNDECLARED=0`, `NOT_DISCRIMINATED=0`,
  sources restored byte-identically). WR01–WR12 are proven through the real CLI
  entry points (12/12). Positives at the frozen bytes: surface 46/46, diagnostic
  55/55, accessibility 16/16, arithmetic 9/9.
* **Eight mandatory gates:** one supervised campaign at the frozen commit —
  **8 required, 8 established PASS, 0 failed, 0 unobserved, 0 waived**, all
  EXECUTED (none carried forward), each with start/finish/exit/log digest
  (`CAMPAIGN_COMPLETE 2026-12-16T10:38:35Z`). `fault_injection` 21/21 and
  `mutation_isolation` 13/13 demonstrate the gates can fail, so the result is not
  vacuous. Pinned environment verified by execution: Nim 2.4.2 (Linux amd64),
  `--mm:orc`, `IRK_BLKID=1`, check-jsonschema 0.31.2, gitleaks 8.30.1 — the
  latter two are not on `PATH` and were supplied as absolute paths.
* **Qualified artefact:** `e0e8ecdef161fb2363b394e32199372a9e015fd33e473711b33f255354d5584e`,
  4,300,792 bytes, ELF 64-bit PIE, Build ID `7e22292439edc4c531e0e45fd8c8ad096388aa06`,
  production variant, native `/lib/x86_64-linux-gnu/libblkid.so.1` linkage with
  no metadata-writing interface, and non-vacuous seam exclusion
  (`IRONKEEPER_TEST_TOOL_DIR` 0× production vs 1× in the testing build). Staged
  under `/root/ironkeeper-staging/<commit>/` with `MANIFEST.sha256` verified.
  Seven-entry detector record conserved and its applicability reconciled to the
  host's libblkid 2.41.5.
* **Contained serving:** `irk-c2-final.service` serves this exact binary at
  `127.0.0.1:19188` as UID/GID 997/989 with all capability sets zero,
  `NoNewPrivs=1`, `Seccomp=2`, `PrivateDevices`, `DevicePolicy=closed`, and the
  production state/authority paths plus privileged systemd/D-Bus sockets masked.
  **Port 19187 is retired** (zero listeners) and was never restarted. The
  historical `e819ccb` binary (`f1734ab9…`) was preserved before replacement.
* **Campaigns on the successor:** historical HTTP 13/13 with both protected
  receipts byte-identical (`09a38300…`, `61cbc4a2…`); the 41-page synthetic
  roster 24/24 (50 events per full page, 48 on the tail, every event equal to the
  independent fixture field-for-field, no duplicates or omissions, exact decimal
  LBAs) with **both published histograms** equal to independently computed
  expectations, and oracle controls 23/23 proving the comparison rejects wrong
  values; Unix RPC 9/9 including unknown-job, invalid-method and
  malformed-framing refusals; CP07 foreign-identity refusal observed live. All
  re-observed after restart with the running digest unchanged (`e0e8ecde…`).
* **Known limitation carried openly:** F31's crash is fixed and its
  service-availability safety is re-proven on the final binary (three restart
  cycles with a manifest-less durable submission, no exit 70, neighbours still
  serving), but the malformed-versus-absent *semantic* contrast is not exhibited
  live because `/api/v1/jobs/{id}` publishes no submission-derived member — a
  malformed and a valid submission yield byte-identical documents apart from the
  job id. CP01–CP06 remain unit-level only, for the same identity-binding reason.
* **Operator URL:** `http://127.0.0.1:19188/` — forward with
  `ssh -N -o ExitOnForwardFailure=yes -L 19188:127.0.0.1:19188 root@192.168.50.201`.
  Stop procedure is identity-scoped: `systemctl stop irk-c2-final.service`. Never
  signal a historical PID and never touch `ironkeeper.service` or port 9187.
* **Browser acceptance:** `BROWSER_ACCEPTANCE=PENDING_OPERATOR`,
  `BROWSER_ACCEPTED=false`. No browser was exercised; the JavaScriptCore
  witnesses are not browser acceptance; no `B01`–`B24` observation is claimed.
* **Production conservation:** executable `750e2255…`, MainPID `1012017` on
  `127.0.0.1:9187`, registry 4 jobs, and all five protected objects byte-identical
  (`09a38300…`, `61cbc4a2…`, `8cc1cbd8…`, `9ca2dbe6…`, `868c96cb…`). No
  production restart, signal, configuration change, physical device access or
  authority creation occurred.
* **Evidence:** `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/`
  with `acceptance-results.json` (totals computed from the entries: 32 PASS,
  0 FAIL, 0 BLOCKED, 0 NOT_EXECUTED, 1 PENDING_OPERATOR of 33) and
  `MANIFEST.sha256`. The parent bundle is preserved unmodified.
* **Next activity:** operator browser acceptance against this exact contained
  successor. Separately authorised thereafter: production deployment,
  length-aware SAS validation, the `sas-used-v2` decision, per-device authority,
  the remaining seven SAS candidates, and M2 closure. Production deployment
  remains **unauthorised**; physical operations remain **unauthorised**;
  `sas-used-v2` remains **inactive**.


## ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01 (2026-12-16)

IRK-19 continuation. Bounded corrections delivered and re-verified at their
focused witnesses: F21/F22 canonical decimal equality and exact basis-point ratio
with authoritative receipt admission; F24/F29 strict inner reversal authority plus
qualification of the five actual shell entry points; F25 exact event typing and
mandatory field presence in the pagination oracle; F31 asserted recovery witnesses
at the ingestion and service boundaries; CP01-CP08 observed live through the served
checkpoint projection with restart conservation.

- Implementation subject (frozen): `91e69ec7ee386b90b8c4c25e4668bc7e88f37290`,
  tree `5759671a237b1deb2af575e293a242e8562ea46a`.
- Terminal disposition: `IRONKEEPER_DASHBOARD_SERVING_CONTRACT_INCOMPLETE` (D2).
  The eight native gates, the successor build and the successor staging were NOT
  executed at this subject, so D1 is not claimed and no PASS is asserted for them.
- Acceptance ledger: 33 conditions retained (19 PASS, 13 NOT_EXECUTED,
  1 PENDING_OPERATOR, 0 FAIL, 0 BLOCKED) — `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01/W6-closure.md`.
- Preview unchanged: `127.0.0.1:19188` still serves `e0e8ecde…` built from
  `e48c3f2a89`; production was not restarted, upgraded or replaced.
- Operator acceptance (C229) remains operator-owned; the three screenshots are
  partial evidence, not a browser PASS.

Next unfinished product work (not started by this ACT, in order):
1. Length-aware physical SAS diagnostic acquisition.
2. Capability-aware `sas-used-v2`.
3. Per-device maintenance authority.
4. Bounded concurrent disk qualification.
5. Remaining seven SAS disks.
6. M2 closure.

## ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01-C1 (2026-12-16)

IRK-19 continuation to **actual delivery**. Bounded residual corrections were made
and then the successor itself was frozen, gated, built, staged and exercised. This
section supersedes the tally recorded for
`ACT-IRONKEEPER-M2-DASHBOARD-FINAL-CONVERGENCE-01` above (19 PASS / 13
NOT_EXECUTED): that was the state before the native qualification was executed, and
it is preserved as history rather than restated as current.

- Implementation subject (frozen): `2df9a0fffbb3c47341cd5611731449c686a7f6d3`,
  tree `8457c224b805975d39aac72d61fdb8b5f1007b9e`, clean tree. Entry head
  `bf4486cadcd7f08f0fc71aa1dc52dfda3e0ab760` and predecessor implementation
  `91e69ec7ee386b90b8c4c25e4668bc7e88f37290` conserved.
- Corrections carried by this subject: residual receipt admission closed at the real
  admission path (`receiptCachePut/Get` → `surfaceCoverageConsistent`, all consumed
  quantity members validated, completion claim requiring both counts present, equal
  by canonical magnitude and non-vacuous capacity); F31 oracle defects repaired
  (failed observation no longer becomes an empty roster, conservation requires both
  observations, neighbour preservation requires real neighbours, expected identity
  and mandatory state members required, restart success established,
  malformed-versus-absent contrast exhibited); CP02b/CP-R1/CP-R2/CP08 assertions
  strengthened with independent digest recomputation and candidate-owned paths;
  candidate containment admitted before any fixture write or restart; RPC framing
  reconciled against the real socket contract with per-request id correlation;
  reversal entry points judged by causal refusal rather than bare non-zero exit.
- Native qualification environment (recovered, not provisioned new): laboratory host
  `pve`, Nim `2.4.2`, nimble `0.26.2`, dependencies `/opt/nimdeps/jschema/src`,
  validator `check-jsonschema 0.31.2`, scanner `gitleaks 8.30.1`, native backend
  `IRK_BLKID=1`.
- Native gates: **all eight executed at this exact subject, each exit 0** —
  `gate_build_test`, `gate_schema_drift`, `gate_independent_check`,
  `gate_secret_scan`, `gate_mutation_isolation`, `gate_storage_non_vacuity`,
  `gate_requalification_decision`, `gate_fault_injection` (campaign ended
  `2026-12-16T17:18:29+03:00`; `27 restored mutation(s) discharged`; 62 controlled
  mutation witnesses failed as expected; `21/0` fail-closed requalification).
- Qualified production artefact: `f4fefdc0be29f307249180621ea4f55d50d56d47e62eddbb0b0e7e92241ea082`,
  `build_variant=production`, `source_qualified=true`, resolves
  `libblkid.so.1`, references no libblkid metadata-writing interface, and carries
  **0** `IRONKEEPER_TEST_TOOL_DIR` occurrences against **1** in
  `build/ironkeeper-testing` (the non-vacuity control).
- Preview: `127.0.0.1:19188` now serves **that** executable under the unchanged
  contained unit `irk-c2-final.service`; the predecessor bytes are preserved as the
  rollback artefact `ironkeeper.rollback-e0e8ecde`. Containment re-established
  read-only as ISO01–ISO15 `passed: 15 failed: 0` — empty capability sets,
  `NoNewPrivs=1`, 9 seccomp filters, production state/config/socket masked with the
  production socket refusing a real connection, `DevicePolicy=closed` with no device
  node but `/dev/null`, listener scope only `127.0.0.1:19188`, and
  `ironkeeper.service` still active. Six unhardened dimensions are reported `UNSET`,
  not counted as passes.
- Integrated campaigns against the served successor: surface **49/0**, arithmetic
  **9/0** (N10 stays `PENDING_GATE`), diagnostic **55/0**, accessibility **16/0**,
  reversals **23/23 all discriminated**, real-HTTP pagination **23/0** (2 048 events
  over 41 pages, field-for-field against the independent fixture, both published
  histograms equal to independently computed expectations, exact decimal LBAs, no
  duplication or omission, every refusal case), checkpoints **16/0** including
  `CP00c` containment admission, `CP02b` independent digest agreement, `CP-R1`
  before/after identity and `CP-R2` byte stability, F31 **9 PASS / 0 FAIL**, three
  positive RPC receipts **27/0** with every request id answered.
- **Canonical ledger reconciled in place** (no competing authority):
  `.factory/evidence/ACT-IRONKEEPER-M2-DASHBOARD-VISUAL-HIERARCHY-01-C2-FINALIZATION-CONTINUATION-01/acceptance-results.json`
  — all 33 conditions C201–C233 re-dispositioned against this subject, each retaining
  its predecessor disposition under `prior`. Totals computed from the conditions
  array: **33 total, 32 PASS, 0 FAIL, 0 BLOCKED, 0 NOT_EXECUTED, 1
  PENDING_OPERATOR**.
- **Limitations carried openly, not converted into passes:** `F31-R08` is
  `INCONCLUSIVE` because the request-claim roster directory does not exist, and
  manufacturing it would fabricate the observation being measured; `PG13` is
  `NOT_ESTABLISHED` because no served job publishes a diagnostic classification, so
  no non-diagnostic control job could be nominated; six trailing-blank-line
  whitespace occurrences remain in historical evidence and are deliberately retained
  because rewriting them would change committed evidence bytes and their recorded
  digests (the ACT's count of seven was not reproduced — six were found and are
  enumerated); the "five changed historical manifest entries" do not reproduce as
  digest drift (all seven incumbent manifests verify with zero mismatches), and the
  discrepancy class that *does* reproduce is manifest **coverage** in two historical
  directories, recorded rather than repaired by rewriting their manifests.
- Owned resources settled: the eight synthetic candidate fixture jobs are
  **deliberately retained** under the contained preview authority (production
  carries **0** synthetic jobs and no production object was written); the rollback
  artefact is retained as the rollback point.
- Operator acceptance (C229) remains **operator-owned** and is not self-attested;
  the supplied screenshots remain partial predecessor visual evidence. Production
  deployment remains **unauthorised**, physical SAS qualification was **not started**
  in this ACT, and `sas-used-v2` remains **inactive**.

Next unfinished product work (unchanged, not started by this ACT, in order):
1. Length-aware physical SAS diagnostic acquisition.
2. Capability-aware `sas-used-v2`.
3. Per-device maintenance authority.
4. Bounded concurrent disk qualification.
5. Remaining seven SAS disks.
6. M2 closure.

