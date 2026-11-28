## The closed set of acquisition profiles of Ironkeeper.
##
## ## What it does
##
## The module names the operations that Ironkeeper is allowed to request
## and turns a scope into the **fixed** argument list of the tool that
## implements it. The set of arguments is closed: there is no way to pass
## an arbitrary argument to `smartctl`, and there is no plugin mechanism.
##
## ## The two families
##
## The **core** profile obtains the mandatory observations of a device:
## its identity, its reported health, its temperature, its power-on time,
## its grown defect count, its available error counters and its available
## self-test history.
##
## The **extended** profiles obtain optional observations. Every extended
## profile is a **separately bounded** command, so that the failure of one
## optional observation never removes the observations of another one and
## never removes the observations of the core profile.
##
## ## The protocol
##
## A SAS or a SCSI device uses the `-a` form of the core profile: the
## extended SCSI log pages are obtained by the extended profiles and not
## by the core one. An ATA or an NVMe device keeps the `-x` form that it
## always had: the behaviour of those protocols is not changed here.
##
## ## What this module never does
##
## It never runs a command, and it never decides whether a device is
## healthy. It only says which command implements a scope.

from ironkeeper/storage/types import Transport, trSas, trScsi

type
  SmartScope* = enum
    ## The SMART scopes that Ironkeeper supports.
    ssCoreSmart
      ## The mandatory observations of a device.
    ssExtendedBackground
      ## The background scan results log.
    ssExtendedSasPhy
      ## The SAS PHY counters of the device.
    ssExtendedDefects
      ## The pending and the grown defect lists.

  AcquisitionScope* = enum
    ## Every scope that Ironkeeper can acquire.
    acsCoreSmart
    acsExtendedBackground
    acsExtendedSasPhy
    acsExtendedDefects
    acsCapacity

const
  CoreSmartScopeName* = "core_smart"
    ## The stable wire name of the core SMART scope.
  ExtendedBackgroundScopeName* = "extended_background"
    ## The stable wire name of the background scan scope.
  ExtendedSasPhyScopeName* = "extended_sasphy"
    ## The stable wire name of the SAS PHY scope.
  ExtendedDefectsScopeName* = "extended_defects"
    ## The stable wire name of the defect list scope.
  CapacityScopeName* = "capacity"
    ## The stable wire name of the capacity scope.

  BackgroundUnsupportedMarker* =
    "Device does not support Background scan results logging"
    ## The exact line that `smartctl` prints when a device does not
    ## support the background scan results log.
    ##
    ## It is the **only** positive evidence of an unsupported capability
    ## that Ironkeeper accepts for the extended scopes. An exit status
    ## alone is never such an evidence.

proc scopeName*(scope: AcquisitionScope): string =
  ## The stable wire name of a scope.
  case scope
  of acsCoreSmart: CoreSmartScopeName
  of acsExtendedBackground: ExtendedBackgroundScopeName
  of acsExtendedSasPhy: ExtendedSasPhyScopeName
  of acsExtendedDefects: ExtendedDefectsScopeName
  of acsCapacity: CapacityScopeName

proc smartScopeOf*(scope: AcquisitionScope): SmartScope =
  ## The SMART scope of an acquisition scope.
  case scope
  of acsCoreSmart: ssCoreSmart
  of acsExtendedBackground: ssExtendedBackground
  of acsExtendedSasPhy: ssExtendedSasPhy
  of acsExtendedDefects: ssExtendedDefects
  of acsCapacity:
    raise newException(ValueError,
      "the capacity scope is not a SMART scope")

proc scopeOfSmart*(scope: SmartScope): AcquisitionScope =
  ## The acquisition scope of a SMART scope.
  case scope
  of ssCoreSmart: acsCoreSmart
  of ssExtendedBackground: acsExtendedBackground
  of ssExtendedSasPhy: acsExtendedSasPhy
  of ssExtendedDefects: acsExtendedDefects

proc extendedSmartScopes*(): seq[SmartScope] =
  ## The extended SMART scopes, in the order in which they are acquired.
  ##
  ## The set is closed and small. A scope that is not in this list is not
  ## acquired.
  @[ssExtendedBackground, ssExtendedSasPhy, ssExtendedDefects]

proc isScsiTransport*(transport: Transport): bool =
  ## True when the transport is a SAS or a plain SCSI transport.
  transport == trSas or transport == trScsi

proc unsupportedMarker*(scope: SmartScope): string =
  ## The exact line that reports an unsupported capability for a scope,
  ## or the empty string when Ironkeeper knows no such line.
  case scope
  of ssExtendedBackground: BackgroundUnsupportedMarker
  else: ""

proc smartctlArguments*(scope: SmartScope, devicePath: string,
                        scsi: bool): seq[string] =
  ## The fixed argument list that implements a SMART scope.
  ##
  ## The device path is the last argument, and it is the only value that
  ## the caller supplies.
  case scope
  of ssCoreSmart:
    if scsi:
      # A SAS or SCSI device: the core profile does not ask for the
      # extended log pages. The extended profiles do that, one page at a
      # time, so that a failing page never removes the core
      # observations.
      @["-a", "--json=ov", devicePath]
    else:
      # An ATA or an NVMe device keeps the behaviour that it always had.
      @["-x", "--json=o", devicePath]
  of ssExtendedBackground:
    @["-i", "-l", "background", "--json=ov", devicePath]
  of ssExtendedSasPhy:
    @["-i", "-l", "sasphy", "--json=ov", devicePath]
  of ssExtendedDefects:
    @["-i", "-l", "defects", "--json=ov", devicePath]

proc commandText*(tool: string, args: seq[string]): string =
  ## The human-readable form of an actual invocation.
  ##
  ## The form is a report, not a parser: it is never read back.
  result = tool
  for a in args:
    result.add " " & a

proc scopeObservationName*(scope: SmartScope): string =
  ## The stable name of the observation that reports the state of a
  ## scope.
  case scope
  of ssCoreSmart: "smart.core"
  of ssExtendedBackground: "smart.extended.background"
  of ssExtendedSasPhy: "smart.extended.sasphy"
  of ssExtendedDefects: "smart.extended.defects"

proc artifactStem*(scope: AcquisitionScope): string =
  ## The stem of the evidence artefacts of a scope.
  ##
  ## Every scope has its own stem, so that the evidence of one scope
  ## never overwrites the evidence of another scope.
  case scope
  of acsCoreSmart: "smartctl"
  of acsExtendedBackground: "smartctl.extended.background"
  of acsExtendedSasPhy: "smartctl.extended.sasphy"
  of acsExtendedDefects: "smartctl.extended.defects"
  of acsCapacity: "capacity"
