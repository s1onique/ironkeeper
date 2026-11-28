## The records that one collection of one device produces.
##
## The module owns the vocabulary of a collection: the record of an
## external tool invocation and the result of a collection. It contains
## no I/O and no policy: the collectors fill the records and the
## documents render them.
##
## The collection result keeps the **acquisition** result apart from the
## observations: the presence of an execution record says that a process
## ran, and the acquisition result says what was actually obtained.

from ironkeeper/storage/types import Observation, ExecOutcome
from ironkeeper/storage/acquisition import AcquisitionResult

const
  SmartHealthObservation* = "device_reported_health"
    ## The mandatory health observation of an ATA or SCSI acquisition.
  NvmeHealthObservation* = "nvme.critical_warning"
    ## The mandatory health observation of an NVMe acquisition.
    ##
    ## The NVMe health log is controller-wide, and the device-reported
    ## health of an NVMe namespace is its critical warning.
  SmartAcquisitionObservation* = "smart.acquisition"
    ## The generic mandatory observation of a SMART acquisition that did
    ## not produce a usable response.
  CapacityTotalObservation* = "capacity.total_bytes"
    ## The mandatory observation of a capacity acquisition.
  CapacityBlockLengthObservation* = "capacity.logical_block_length"
    ## The second mandatory observation of a capacity acquisition.
  PendingDefectCountObservation* = "scsi.pending_defect_count"
    ## The mandatory observation of the defect-list scope.
    ##
    ## The defect-list scope reads the **pending** defect list of the
    ## device. The pending defect count and the grown defect count are
    ## two distinct quantities: the grown defect count never satisfies
    ## the coverage of the pending defect count.
  BackgroundScanObservation* = "scsi.background_scans_performed"
    ## The mandatory observation of the background scan scope.
  SasPhyCountersObservation* = "sas.phy_counters"
    ## The mandatory observation of the SAS PHY scope.
    ##
    ## The scope requests the **counters** of the PHYs of the device. The
    ## observation name is the name of the coverage, and the coverage is
    ## satisfied when at least one counter of a PHY was observed.
  SasPhyCounterSuffixes* = [".invalid_dword_count",
    ".running_disparity_error_count",
    ".loss_of_dword_synchronization_count",
    ".phy_reset_problem_count"]
    ## The name suffixes of the SAS PHY counters.
    ##
    ## A PHY object that carries none of them does not satisfy the
    ## coverage of the scope: the identity of a PHY is not a counter.

type
  ToolExecution* = object
    ## The record of one external tool invocation.
    tool*: string
    outcome*: ExecOutcome
    exitCode*: int
    signal*: int
    durationMs*: int
    message*: string
    stdout*: string
    stderr*: string
    truncated*: bool
    unreaped*: bool
      ## True when the process could not be reaped within the supported
      ## policy. The process state is then unresolved.

  CollectionResult* = object
    ## The result of one collection.
    observations*: seq[Observation]
    executions*: seq[ToolExecution]
    findings*: seq[string]
    attributionBound*: bool
    attributionReason*: string
    acquisition*: AcquisitionResult
      ## The authoritative coverage of the requested operation.
