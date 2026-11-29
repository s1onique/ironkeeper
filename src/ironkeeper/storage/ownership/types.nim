## Typed contracts of the ownership-evidence domain.
##
## This module owns the vocabulary of the ownership subsystem: the closed
## vocabulary of evidence categories, the evidence status, the evidence
## record itself and the eligibility decision.
##
## ## What is kept apart
##
## The ownership domain keeps four things apart, because collapsing any two
## of them produces a wrong answer:
##
##   1. **Ownership evidence** - what was observed about the use of a device
##      (`OwnershipEvidence`). It is an observation, never a verdict.
##   2. **Evidence completeness** - whether the required coverage was
##      obtained (`EvidenceStatus` and the coverage of a collection).
##   3. **Operation intent** - what an operator asked for. It lives in
##      `ironkeeper/storage/safety/policy.nim`.
##   4. **Operation eligibility** - the decision that the policy produces
##      from the evidence (`Decision`).
##
## A device can be healthy, correctly identified, an active pool member and
## ineligible for a surface qualification at the same time. The evidence
## record never carries a health claim and the decision never carries a
## health claim.

type
  EvidenceCategory* = enum
    ## The closed vocabulary of ownership evidence categories.
    ecMount
      ## A filesystem mounted from a device.
    ecSwap
      ## A swap area on a device.
    ecPartition
      ## A partition of a whole disk.
    ecBlockHolder
      ## A consumer that holds a block device open through the kernel.
    ecBlockDependency
      ## A dependency between two block devices.
    ecLvmPv
      ## A physical volume of a volume group.
    ecLvmLv
      ## A logical volume of a volume group.
    ecMdMember
      ## A member device of an MD array.
    ecMdArray
      ## An assembled MD array.
    ecDmMapping
      ## A device-mapper mapping.
    ecMultipath
      ## A multipath aggregate or one of its paths.
    ecZfsActiveMember
      ## A device that belongs to an imported ZFS pool.
    ecZfsLabel
      ## A residual ZFS label on a device.
    ecFilesystemSignature
      ## A filesystem signature found by a metadata probe.
    ecPartitionTable
      ## A partition table found by a metadata probe.
    ecRawDeviceConsumer
      ## A raw consumer of the device that the kernel did not attribute.
    ecKernelExclusiveClaim
      ## A kernel-level exclusive claim on the device.
    ecUnsupportedStorageRelationship
      ## A storage relationship that Ironkeeper cannot interpret.

  EvidenceStatus* = enum
    ## How an ownership observation was obtained.
    esPresent
      ## The relationship was positively observed.
    esAbsentWithinScope
      ## The relationship was looked for in a named scope and not found.
    esUnavailable
      ## The source could not be read or was not reachable.
    esUnsupported
      ## The source cannot cover this relationship for this device.
    esInvalid
      ## The source provided a value that could not be interpreted.
    esConflicting
      ## Two sources provided contradictory values.

  Decision* = enum
    ## The outcome of an operation-specific eligibility evaluation.
    dEligible
      ## Every required check of the declared operation passed within the
      ## supported deployment scope at the evaluation boundary.
    dDenied
      ## Positive evidence establishes a policy violation or a conflicting
      ## owner.
    dIndeterminate
      ## The available evidence is insufficient to establish eligibility.

  OwnershipEvidence* = object
    ## One ownership observation.
    evidenceId*: string
      ## The stable identity of this evidence record.
    subject*: string
      ## The device the evidence is about, as `major:minor`.
    registration*: string
      ## The device registration identity the evidence was observed for.
    source*: string
      ## The backend that produced the evidence, for example `sysfs`.
    sourceVersion*: string
      ## The version of the source, where the source has one.
    scope*: string
      ## The observation scope the evidence belongs to.
    collectedAt*: string
      ## The RFC 3339 timestamp of the collection.
    category*: EvidenceCategory
      ## The category of the evidence.
    status*: EvidenceStatus
      ## The status of the evidence.
    claim*: string
      ## The human-readable claim the evidence supports.
    relationships*: seq[string]
      ## The supporting relationships, as `major:minor` pairs.
    reason*: string
      ## Why the evidence is unavailable, unsupported, invalid or
      ## conflicting.
    rawReference*: string
      ## The reference to the preserved raw evidence, when there is one.

proc categoryName*(c: EvidenceCategory): string =
  ## The stable wire name of an evidence category.
  case c
  of ecMount: "mount"
  of ecSwap: "swap"
  of ecPartition: "partition"
  of ecBlockHolder: "block_holder"
  of ecBlockDependency: "block_dependency"
  of ecLvmPv: "lvm_pv"
  of ecLvmLv: "lvm_lv"
  of ecMdMember: "md_member"
  of ecMdArray: "md_array"
  of ecDmMapping: "dm_mapping"
  of ecMultipath: "multipath"
  of ecZfsActiveMember: "zfs_active_member"
  of ecZfsLabel: "zfs_label"
  of ecFilesystemSignature: "filesystem_signature"
  of ecPartitionTable: "partition_table"
  of ecRawDeviceConsumer: "raw_device_consumer"
  of ecKernelExclusiveClaim: "kernel_exclusive_claim"
  of ecUnsupportedStorageRelationship: "unsupported_storage_relationship"

proc statusName*(s: EvidenceStatus): string =
  ## The stable wire name of an evidence status.
  case s
  of esPresent: "present"
  of esAbsentWithinScope: "absent_within_scope"
  of esUnavailable: "unavailable"
  of esUnsupported: "unsupported"
  of esInvalid: "invalid"
  of esConflicting: "conflicting"

proc decisionName*(d: Decision): string =
  ## The stable wire name of an eligibility decision.
  case d
  of dEligible: "eligible"
  of dDenied: "denied"
  of dIndeterminate: "indeterminate"
