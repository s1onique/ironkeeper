## The closed vocabulary of the ownership providers.
##
## An ownership report is only as trustworthy as the providers that
## produced it. A provider that is **absent**, **unavailable**,
## **unsupported**, **truncated** or **invalid** is an **incomplete
## obligation**: it can never be counted as an absence of ownership.
##
## This module therefore owns:
##
##   * the closed vocabulary of the providers (`ProviderId`);
##   * the closed vocabulary of their outcomes (`ProviderOutcome`);
##   * the evaluation of the **completeness of a required provider set**.
##
## The completeness of a collection is **derived** from the required
## provider set. It is never a Boolean that a caller can write: a caller
## that passes a set of provider results cannot turn an absent provider
## into a covered one.

type
  ProviderId* = enum
    ## The closed vocabulary of the ownership providers.
    pvBlockGraph
      ## The kernel block-device relationship graph.
    pvBlockDependencies
      ## The transitive consumer traversal of the graph.
    pvMountNamespaces
      ## The mount namespace enumeration.
    pvSwap
      ## The kernel swap inventory.
    pvZfsActiveMembership
      ## The active membership of the imported ZFS pools.
    pvZfsResidualLabel
      ## The residual ZFS label inspection.
    pvLvmActive
      ## The active LVM relationships of the sysfs tree.
    pvLvmResidual
      ## The residual LVM physical-volume metadata.
    pvMdActive
      ## The active MD RAID relationships.
    pvMdResidual
      ## The residual MD RAID member metadata.
    pvMultipath
      ## The multipath relationships.
    pvRawConsumers
      ## The raw consumers of the device.
    pvResidualSignature
      ## The residual filesystem and partition-table signature probe.

  ProviderOutcome* = enum
    ## How completely one provider covered its obligation.
    poNotReported
      ## Nothing was reported. A default-initialised result carries this
      ## state, and it is **never** completeness: an obligation that nobody
      ## answered is not an obligation that was answered correctly.
    poComplete
      ## The provider covered its obligation completely.
    poPartial
      ## The provider was read, but part of its obligation could not be
      ## resolved.
    poUnavailable
      ## The provider could not be read at all.
    poUnsupported
      ## The provider cannot cover this relationship on this deployment.
    poInvalid
      ## The provider produced a value that could not be interpreted.

  ProviderResult* = object
    ## The outcome of one provider.
    provider*: ProviderId
      ## The provider the result belongs to.
    outcome*: ProviderOutcome
      ## How completely the provider covered its obligation.
    reason*: string
      ## Why the provider did not cover its obligation completely.
    source*: string
      ## The backend that produced the result.
    sourceVersion*: string
      ## The version of the backend, where the backend has one.

proc providerName*(id: ProviderId): string =
  ## The stable wire name of a provider.
  case id
  of pvBlockGraph: "block_graph"
  of pvBlockDependencies: "block_dependencies"
  of pvMountNamespaces: "mount_namespaces"
  of pvSwap: "swap"
  of pvZfsActiveMembership: "zfs_active_membership"
  of pvZfsResidualLabel: "zfs_residual_label"
  of pvLvmActive: "lvm_active"
  of pvLvmResidual: "lvm_residual"
  of pvMdActive: "md_active"
  of pvMdResidual: "md_residual"
  of pvMultipath: "multipath"
  of pvRawConsumers: "raw_consumers"
  of pvResidualSignature: "residual_signature"

proc outcomeName*(outcome: ProviderOutcome): string =
  ## The stable wire name of a provider outcome.
  case outcome
  of poNotReported: "not_reported"
  of poComplete: "complete"
  of poPartial: "partial"
  of poUnavailable: "unavailable"
  of poUnsupported: "unsupported"
  of poInvalid: "invalid"

proc isComplete*(outcome: ProviderResult): bool =
  ## True when the provider covered its obligation completely.
  outcome.outcome == poComplete

proc reported*(results: seq[ProviderResult], id: ProviderId): bool =
  ## True when at least one result names this provider.
  ##
  ## The presence of a provider is a **structural** fact about the manifest.
  ## It is never inferred from the wording of a reason: a provider that
  ## reported an unavailable outcome with its own wording and a provider that
  ## never reported at all are different obligations, and the difference must
  ## survive any change to the human-readable text.
  for r in results:
    if r.provider == id:
      return true
  false

proc outcomeCounts*(results: seq[ProviderResult], id: ProviderId): int =
  ## How many results name this provider. More than one is a contradiction
  ## unless they agree exactly.
  for r in results:
    if r.provider == id:
      inc result

proc resultFor*(results: seq[ProviderResult], id: ProviderId): ProviderResult =
  ## The result of one provider, or an **unavailable** result when the
  ## provider did not report at all.
  ##
  ## An omitted provider is **not** "not applicable": it is an
  ## obligation that nobody covered.
  for r in results:
    if r.provider == id:
      return r
  ProviderResult(provider: id, outcome: poUnavailable,
                 reason: "the provider did not report a result")

proc evaluateCompleteness*(results: seq[ProviderResult],
                           required: seq[ProviderId]): tuple[complete: bool,
                                                            missing: seq[ProviderId],
                                                            unresolved: seq[ProviderId],
                                                            contradictions: seq[ProviderId]] =
  ## Derive the completeness of a collection from the required providers.
  ##
  ## A required provider that is absent, unavailable, unsupported,
  ## truncated or invalid leaves the collection **incomplete**. The
  ## completeness is a derived value: no caller can write it.
  ##
  ## A required provider that reported **twice** with outcomes that do not
  ## agree is a contradiction, and a contradiction is never resolved by
  ## preferring the later or the more favourable entry: it leaves the
  ## obligation unresolved and the collection incomplete.
  result.complete = true
  result.missing = @[]
  result.unresolved = @[]
  result.contradictions = @[]
  for id in required:
    if not results.reported(id):
      result.missing.add id
      result.complete = false
      continue
    var outcomes: seq[ProviderOutcome] = @[]
    for entry in results:
      if entry.provider == id:
        outcomes.add entry.outcome
    if outcomes.len == 0:
      # `reported` said something about this provider and yet no result
      # carries it. That is an inconsistency of the evidence set, and it is
      # recorded as a missing obligation rather than read out of an empty
      # container. The check precedes any indexing of `outcomes` so that the
      # inconsistency cannot raise.
      result.missing.add id
      result.complete = false
      continue
    # ## Results that agree are not a contradiction
    #
    # A provider may legitimately report **more than once** in one manifest:
    # the staged admission path runs the pass twice, and the same obligation
    # is observed in both passes - the stage-A pass before the descriptor was
    # acquired, and the stage-C pass that probes the residual metadata
    # through the held descriptor. Two results that **agree exactly** are one
    # obligation observed twice, not a contradiction, and reading them as a
    # contradiction made the required set permanently unresolved: the
    # post-acquisition revalidation could then never pass, and the operation
    # was refused for a reason that had nothing to do with the medium.
    #
    # The rule is the one this module already states elsewhere (`outcomeCounts`):
    # more than one result is a contradiction **unless they agree exactly**.
    var agree = true
    for outcome in outcomes:
      if outcome != outcomes[0]:
        agree = false
    if not agree:
      # Results that **disagree** are a genuine contradiction: the evidence
      # set says two incompatible things about one obligation, and it is
      # never resolved by preferring the later or the more favourable entry.
      result.contradictions.add id
      result.unresolved.add id
      result.complete = false
      continue
    if outcomes[0] != poComplete:
      result.unresolved.add id
      result.complete = false

proc activeProviders*(): seq[ProviderId] =
  ## The providers an **ownership assessment** requires.
  ##
  ## These are the providers that establish who currently holds the device:
  ## the graph, its transitive consumers, the mount namespaces, the swap
  ## inventory, the active LVM, MD and multipath relationships and the
  ## active membership of the imported ZFS pools. ZFS membership is part of
  ## the assessment because a pool member is an owner: without it the
  ## assessment cannot claim that no one holds the device, so a collection
  ## that did not run it has **no** complete ownership assessment - not a
  ## complete assessment with one obligation missing.
  @[pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap,
    pvLvmActive, pvMdActive, pvMultipath, pvZfsActiveMembership]

proc prerequisiteProviders*(): seq[ProviderId] =
  ## The providers an **intrusive operation prerequisite** requires.
  ##
  ## These are the residual-ownership obligations: what a device still
  ## carries after the kernel stopped using it. They are separate from the
  ## active assessment because an active answer says nothing about a
  ## residual label, and a residual answer says nothing about an active
  ## consumer.
  @[pvZfsResidualLabel, pvLvmResidual, pvMdResidual, pvRawConsumers,
    pvResidualSignature]

proc passiveUndertaking*(): seq[ProviderId] =
  ## The obligations a **passive** sysfs/procfs collection undertakes.
  ##
  ## The active membership of the imported ZFS pools **is** part of it: the
  ## membership is published by the ZFS module through procfs, so reading it
  ## needs no device access and no write of any kind. The obligation was
  ## previously declared un-undertaken only because this build had no way of
  ## reading it; the kstat observation in
  ## `ironkeeper/storage/ownership/zfs.nim` supplies that way, and an
  ## obligation the build can observe must not be hidden from the assessment
  ## that depends on it.
  ##
  ## ## The raw consumers are part of the passive undertaking
  ##
  ## The raw-consumer observation reads `/proc/<pid>/fd` and the `fdinfo` of
  ## each descriptor. It opens no block device, it reads no sector of the
  ## medium and it writes nothing: it is a **passive** observation of the host,
  ## exactly like the block graph and the swap inventory.
  ##
  ## That matters for the **staged** admission path. The initial stage
  ## assesses the **passive** conflict of the subject - who currently holds
  ## it open - and that assessment is exactly what the raw-consumer
  ## observation answers. A process that holds the subject open is a consumer
  ## of it, and it is a conflict that stage A is able to see.
  ##
  ## The obligation therefore belongs to the passive undertaking, so that it
  ## is attempted in stage A rather than only after the descriptor has been
  ## acquired. It also remains a **prerequisite** of an intrusive operation
  ## (see `prerequisiteProviders`), because an operation that may change the
  ## device rests on knowing that no consumer holds it. A provider may belong
  ## to both sets: the two sets answer two different questions, and neither
  ## of them is exclusive.
  ##
  ## It was previously absent from this set, and no caller declared it, so the
  ## obligation was never covered by any pass: the raw-consumer provider never
  ## reported, the intrusive prerequisite set could therefore never be
  ## complete, and the post-acquisition revalidation could never pass. The
  ## path was unsatisfiable for a reason that had nothing to do with the
  ## medium.
  @[pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap,
    pvLvmActive, pvMdActive, pvMultipath, pvZfsActiveMembership,
    pvRawConsumers]

const
  selfObservationSources* = ["procfs", "metadata_probe"]
    ## The sources a provider result carries when the pass observed the
    ## obligation **itself**.
    ##
    ## The distinction matters at the merge: a result whose source is one of
    ## these is the pass's own observation of the obligation, and a second
    ## result about the same obligation is a second observation of it. A
    ## result from any other source is a **caller's** claim, and two claims
    ## from one caller that disagree stay a contradiction.

  selfObservedObligations* = {pvResidualSignature, pvZfsResidualLabel,
                               pvLvmResidual, pvMdResidual, pvRawConsumers}
    ## The obligations a pass observes **itself**.
    ##
    ## These are the obligations the pass answers from its own observation
    ## rather than from the passive sysfs and procfs sweep of the host: the
    ## residual obligations are answered by the bounded metadata probe over the
    ## descriptor the pass holds, and the raw-consumer obligation is answered
    ## by the pass's own enumeration of the declared process scope.
    ##
    ## They are the obligations a pass may legitimately observe **twice** inside
    ## one interval - once by the observation the pass ran itself, and once by
    ## the caller that ran the same observation and reported what it saw - and
    ## the two observations are of the **same** scope at different moments.
    ##
    ## So a later observation of one of these obligations **supersedes** the
    ## earlier one rather than contradicting it: the later answer describes the
    ## same observation from the observer that made it. The core providers the
    ## pass established from sysfs and procfs are **not** in this set: for those
    ## the no-replace condition holds, and a differing result stays a
    ## contradiction.
    ##
    ## The supersession is deliberately one-directional in its **effect**: the
    ## obligation is answered by the later observation, and the earlier one is
    ## recorded as the observation it was. A later observation that is
    ## **weaker** than the earlier one does not make the obligation weaker -
    ## the obligation is answered by what the pass itself established, and a
    ## caller's weaker claim never overwrites it. That is the same no-replace
    ## condition, applied to the self-observed obligations as well.

proc requestedProviders*(intrusive: bool): seq[ProviderId] =
  ## The provider set a collection **undertakes** to cover.
  ##
  ## The intrusive set is a **superset** of the passive set: an intrusive
  ## operation needs the residual metadata providers and the raw-consumer
  ## providers as well.
  ##
  ## This is the *requested observation* completeness and nothing more. It
  ## answers the question "did this collection do what it said it would
  ## do", and it is never the answer to "is the ownership of the device
  ## established" or "may an intrusive operation run".
  if intrusive:
    activeProviders() & prerequisiteProviders()
  else:
    activeProviders()

proc requiredProviders*(intrusive: bool): seq[ProviderId] =
  ## The union of the assessment and the prerequisite obligations.
  ##
  ## Retained as the **declaration** of every obligation a collection must
  ## name in its manifest, so that an intrusive consumer never discovers an
  ## obligation as absent. It is not the measure of any single completeness:
  ## the three completenesses are computed from the three distinct sets.
  if intrusive:
    requestedProviders(true)
  else:
    activeProviders()
