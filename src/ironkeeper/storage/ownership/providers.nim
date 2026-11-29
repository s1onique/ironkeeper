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
  of poComplete: "complete"
  of poPartial: "partial"
  of poUnavailable: "unavailable"
  of poUnsupported: "unsupported"
  of poInvalid: "invalid"

proc isComplete*(outcome: ProviderResult): bool =
  ## True when the provider covered its obligation completely.
  outcome.outcome == poComplete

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
                                                            unresolved: seq[ProviderId]] =
  ## Derive the completeness of a collection from the required providers.
  ##
  ## A required provider that is absent, unavailable, unsupported,
  ## truncated or invalid leaves the collection **incomplete**. The
  ## completeness is a derived value: no caller can write it.
  result.complete = true
  result.missing = @[]
  result.unresolved = @[]
  for id in required:
    let r = resultFor(results, id)
    if r.outcome == poUnavailable and r.reason.len > 0 and
       r.reason == "the provider did not report a result":
      result.missing.add id
    elif not r.isComplete:
      result.unresolved.add id
    if r.outcome != poComplete:
      result.complete = false

proc requiredProviders*(intrusive: bool): seq[ProviderId] =
  ## The required provider set of an operation.
  ##
  ## The intrusive set is a **superset** of the passive set: an intrusive
  ## operation needs the residual metadata providers and the raw-consumer
  ## and maintenance-scope providers as well.
  if intrusive:
    @[pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap,
      pvLvmActive, pvMdActive, pvMultipath,
      pvZfsActiveMembership, pvZfsResidualLabel, pvLvmResidual, pvMdResidual,
      pvRawConsumers, pvResidualSignature]
  else:
    @[pvBlockGraph, pvBlockDependencies, pvMountNamespaces, pvSwap,
      pvLvmActive, pvMdActive, pvMultipath]
