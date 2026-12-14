## The library observation an established qualification rests on.
##
## ## The defect this boundary closes
##
## A producer witness used to be created from a **caller's description** of a
## library observation: the caller named the formats the library had recognised
## and the library configuration it had supposedly run under, and the creation
## rule checked only that the named medium existed. An existing empty regular
## file could therefore be paired with an invented list of recognised formats
## and an invented configuration, and the production qualification writer would
## record the result. The `stat` said a file was there; it said nothing about
## what the library recognised on it.
##
## ## What this module is
##
## A `MediumObservation` is what the **trusted acquisition path** established
## about one already-opened medium: the format names the library actually
## recognised, the library version and date it was recognised with, and the
## effective superblock and partition probing flags of that run. The value has
## private fields and exactly one constructor, `observeOpenedMedium`, which runs
## the incumbent qualified libblkid probe over a descriptor the caller opened
## read-only. There is no constructor that takes a format list or a
## configuration from a caller, so an observation cannot be composed: it can
## only be obtained by asking the library.
##
## `coversMedium` is the binding rule: it is one `stat` of the medium a
## witness names, and the identity it reports must be the identity of the
## object the probe actually read. A witness therefore cannot name a medium
## that the observation was not made on, and a path replaced between the probe
## and the record is refused instead of being described.
##
## ## What it cannot do
##
## It cannot prove that the medium was produced by the real producer of the
## format; the project has no provenance signature and invents none. It does
## establish that the recognition is the library's and not a caller's claim,
## which is the authority a qualification needs.

import std/posix

import ironkeeper/storage/safety.blkidapi as blkid

const
  MaxObservedFormats* = 16
    ## The largest number of recognised formats one observation may report.

type
  MediumObservation* = object
    ## What the library established about one opened medium.
    ##
    ## The fields are **private on purpose**. An observation can be obtained
    ## only through `observeOpenedMedium`, so the recognised formats and the
    ## configuration a qualification is recorded against are the library's
    ## answers and never a caller's. A test-enabled build adds one further
    ## constructor (`observeMediumForTest`), which is compiled out of the
    ## production artefact and therefore establishes no production authority.
    recognisedValue: seq[string]
      ## The format names (`TYPE` tags) the library actually recognised.
    libraryVersionValue: string
      ## The runtime library version the observation was made with.
    libraryDateValue: string
      ## The runtime library date the observation was made with.
    superblockFlagsValue: int
      ## The effective superblock probing flags of that run.
    partitionFlagsValue: int
      ## The effective partition probing flags of that run.
    deviceValue: uint64
      ## The `st_dev` of the object the probe read.
    inodeValue: uint64
      ## The `st_ino` of the object the probe read.

func recognised*(observation: MediumObservation): seq[string] =
  ## The format names the library actually recognised on the medium.
  observation.recognisedValue

func libraryVersion*(observation: MediumObservation): string =
  ## The runtime library version the observation was made with.
  observation.libraryVersionValue

func libraryDate*(observation: MediumObservation): string =
  ## The runtime library date the observation was made with.
  observation.libraryDateValue

func superblockFlags*(observation: MediumObservation): int =
  ## The effective superblock probing flags of that run.
  observation.superblockFlagsValue

func partitionFlags*(observation: MediumObservation): int =
  ## The effective partition probing flags of that run.
  observation.partitionFlagsValue

proc recognisedFormats(probe: blkid.BlkidProbeOutcome): seq[string] =
  ## The format names the library recognised on the probed medium.
  ##
  ## The names are the library's own: they are the `TYPE` tag of each
  ## candidate the probe produced. A library that recognised nothing
  ## publishes nothing.
  result = @[]
  for record in probe.records:
    for value in record.values:
      if value.name == "TYPE" and value.text.len > 0:
        if value.text notin result:
          result.add value.text

proc observeOpenedMedium*(fd: cint): tuple[ok: bool, reason: string,
                                           observation: MediumObservation] =
  ## Establish what the library recognises on an already opened medium.
  ##
  ## The caller owns the descriptor and opens it read-only with the project's
  ## `O_NOFOLLOW` boundary; this procedure runs the incumbent qualified libblkid
  ## probe over it and records the library's own answers. It never opens a
  ## medium itself and never writes to one.
  ##
  ## A probe that did not reach the descriptor, a configuration the build
  ## cannot offer, and a probe whose execution bound expired are each a
  ## **refusal**: none of them is an observation, so none of them can become
  ## the evidence a qualification rests on. A completed probe that recognised
  ## nothing **is** an observation - it is the library's answer that there is
  ## nothing to recognise - and the witness rule refuses it later, where the
  ## answer is judged rather than where it is observed.
  result = (ok: false, reason: "", observation: MediumObservation())
  if fd < 0:
    result.reason = "no descriptor was given, so nothing was observed"
    return
  var information: Stat
  if posix.fstat(fd, information) != 0:
    result.reason = "the descriptor could not be identified, so the observation " &
      "cannot be bound to a medium"
    return
  var configuration = blkid.BlkidConfiguration()
  blkid.qualifiedConfiguration(configuration)
  if not configuration.available:
    result.reason = "the residual-signature backend is not available in this " &
      "build, so no detector can be qualified"
    return
  let probe = blkid.probeDescriptor(fd)
  if not probe.performed:
    result.reason = "the bounded probe did not reach the medium"
    return
  if probe.outcome == blkid.bkUnresolved:
    result.reason = "the bounded probe did not finish within its execution " &
      "bound, so it established nothing about the medium"
    return
  result = (ok: true, reason: "", observation: MediumObservation(
    recognisedValue: recognisedFormats(probe),
    libraryVersionValue: configuration.libraryVersion,
    libraryDateValue: configuration.libraryDate,
    superblockFlagsValue: configuration.superblockFlags,
    partitionFlagsValue: configuration.partitionFlags,
    deviceValue: uint64(information.st_dev),
    inodeValue: uint64(information.st_ino)))

proc coversMedium*(observation: MediumObservation,
                   medium: string): tuple[ok: bool, reason: string] =
  ## Whether `medium` is the object the observation was made on.
  ##
  ## This is the one effect of the binding rule: a `stat` of the medium a
  ## witness names. The identity it reports - device and inode - must be the
  ## identity of the object the probe read, so an observation of one medium
  ## cannot be recorded as an observation of another, and a medium that has
  ## been replaced since the probe is refused rather than described.
  result = (ok: false, reason: "")
  if medium.len == 0:
    result.reason = "a producer witness must name the medium it observed"
    return
  var information: Stat
  if posix.stat(medium.cstring, information) != 0:
    result.reason = "the medium " & medium & " does not exist, so nothing was " &
      "observed on it and it cannot be the witness a qualification rests on"
    return
  if uint64(information.st_dev) != observation.deviceValue or
     uint64(information.st_ino) != observation.inodeValue:
    result.reason = "the medium " & medium & " is not the object the library " &
      "probe read, so the observation was not made on it and it cannot be the " &
      "witness a qualification rests on"
    return
  result = (ok: true, reason: "")

when defined(ironkeeperTestSeams):
  proc observeMediumForTest*(medium: string, recognised: openArray[string],
                             libraryVersion, libraryDate: string,
                             superblockFlags, partitionFlags: int):
                               tuple[ok: bool, reason: string,
                                     observation: MediumObservation] =
    ## Establish an observation **for witnesses only**.
    ##
    ## A unit witness needs an observation of a medium it can create, and the
    ## library on a workstation may recognise nothing on it (or the build may
    ## carry no backend at all). This constructor states the recognised formats
    ## and the configuration the witness means to exercise, and binds them to
    ## the identity of a medium that must exist.
    ##
    ## It is compiled **only** under `ironkeeperTestSeams`. A production build
    ## contains no such constructor, so it establishes no production
    ## qualification authority: the only way an observation comes into
    ## existence in production is `observeOpenedMedium` asking the library.
    result = (ok: false, reason: "", observation: MediumObservation())
    if medium.len == 0:
      result.reason = "a producer witness must name the medium it observed"
      return
    if recognised.len > MaxObservedFormats:
      result.reason = "a witness names more recognised formats than the bound"
      return
    var information: Stat
    if posix.stat(medium.cstring, information) != 0:
      result.reason = "the medium " & medium & " does not exist, so nothing was " &
        "observed on it and it cannot be the witness a qualification rests on"
      return
    var formats = newSeq[string](recognised.len)
    for index, format in recognised:
      formats[index] = format
    result = (ok: true, reason: "", observation: MediumObservation(
      recognisedValue: formats, libraryVersionValue: libraryVersion,
      libraryDateValue: libraryDate, superblockFlagsValue: superblockFlags,
      partitionFlagsValue: partitionFlags,
      deviceValue: uint64(information.st_dev),
      inodeValue: uint64(information.st_ino)))
