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
    var agree = true
    for outcome in outcomes:
      if outcome != outcomes[0]:
        agree = false
    if not agree or outcomes.len > 1:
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
  @[pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap,
    pvLvmActive, pvMdActive, pvMultipath, pvZfsActiveMembership]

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
