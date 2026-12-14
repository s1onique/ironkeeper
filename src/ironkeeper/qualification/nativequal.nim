## The native qualification of the residual detectors.
##
## ## What this module is
##
## The residual obligations - the ZFS label, the LVM physical volume, the MD
## member - are answered by the **detectors** of the runtime libblkid. A
## detector that the library carries is not yet a **qualified** detector: the
## qualification says that the detector recognises what it is supposed to
## recognise, and only a medium created by the **real producer** of the
## format can establish that.
##
## This module performs that qualification. It opens a producer-created
## medium read-only, runs the qualified libblkid probe over the descriptor,
## checks that the library recognised the **expected** format of that
## medium, and records the witness with the digest of the evidence it rests
## on.
##
## ## What it never does
##
##   * it never writes to the medium, and it never invokes a metadata-writing
##     interface of the library;
##   * it never qualifies a detector that the **library** does not carry: the
##     qualification records that the detector recognised a real format, not
##     that the library has the code for it;
##   * it never qualifies a detector on the strength of a medium that was
##     **not** produced by the producer of the format - a fixture written by
##     this project proves nothing about a real producer's output;
##   * it never claims that a **negative** observation qualifies anything: a
##     medium that carries no signature of the format is not a witness for
##     the detector of that format.
##
## ## The record
##
## The qualification is written into the deployment's own record through
## `metadataprobe.recordNativeDetectorWitness`, which is the only writer of
## that file and which checks every precondition. The record binds the
## detector to the exact runtime library configuration it was established
## against, so a qualification is never inherited by another library version
## or another probing configuration.
##
## ## The scope
##
## The media this module qualifies against are **named by the operator**,
## and each name is paired with the format the operator expects the library to
## recognise on it. A medium whose producer-created content is not what the
## operator said it is produces no qualification: the expectation is checked
## against what the library actually recognised.

import std/[os, strutils]

import std/posix

import ironkeeper/storage/safety.blkidapi as blkid
import ironkeeper/storage/ownership.metadataprobe as metadataprobe
from ironkeeper/storage/ownership.producerwitness import ProducerWitnessEvidence,
  producerEvidenceDigest
from ironkeeper/storage.fsauth import OCloseOnExec, ONoFollow

type
  QualificationWitness* = object
    ## One medium to qualify against, and the format it is expected to carry.
    path*: string
      ## The device node of the producer-created medium.
    expected*: string
      ## The libblkid format name the library is expected to recognise on it.
      ##
      ## The expectation is the operator's, and it is checked against what the
      ## library **actually** recognised: a medium that carries a different
      ## format produces no qualification, and the mismatch is reported.
    detector*: string
      ## The detector the qualification is recorded against.
      ##
      ## A detector may be named differently from the format it recognises -
      ## the LVM physical volume is recognised as `LVM2_member` and the
      ## qualification may be recorded against the alias that covers both
      ## names - and the detector is the name the **record** carries.

proc opensReadOnly(path: string): tuple[ok: bool, fd: cint, reason: string] =
  ## Open one device node read-only.
  ##
  ## The descriptor is opened `O_RDONLY` and with `O_NOFOLLOW`, so the
  ## qualification never writes and never follows a symlink to a device it
  ## was not told about. The descriptor is the caller's: the probe reads
  ## through it and the caller closes it.
  result.ok = false
  result.fd = -1
  result.reason = ""
  if path.len == 0:
    result.reason = "no device path was given"
    return
  var fd: cint = -1
  try:
    fd = posix.open(path.cstring, O_RDONLY or OCloseOnExec() or ONoFollow())
  except IOError, OSError:
    result.reason = "the device " & path & " could not be opened: " &
      osErrorMsg(osLastError())
    return
  if fd < 0:
    result.reason = "the device " & path & " could not be opened"
    return
  result.ok = true
  result.fd = fd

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

proc qualifyDetector*(witness: QualificationWitness,
                      stateRoot: string): tuple[ok: bool, reason: string,
                                                digest: string] =
  ## Qualify one detector against one producer-created medium.
  ##
  ## The medium is opened read-only, the qualified libblkid probe runs over
  ## the descriptor, and the qualification is recorded only when the library
  ## recognised the **expected** format of that medium.
  ##
  ## The digest published with the result is the digest of the evidence the
  ## qualification rests on: the recognised formats of the medium and the
  ## runtime configuration they were recognised with. It is an integrity
  ## check over the bytes of that evidence, not a proof of provenance.
  result.ok = false
  result.reason = ""
  result.digest = ""

  let opened = opensReadOnly(witness.path)
  if not opened.ok:
    result.reason = opened.reason
    return

  var configuration = blkid.BlkidConfiguration()
  blkid.qualifiedConfiguration(configuration)
  if not configuration.available:
    discard posix.close(opened.fd)
    result.reason = "the residual-signature backend is not available in this " &
      "build, so no detector can be qualified"
    return

  let probe = blkid.probeDescriptor(opened.fd)
  discard posix.close(opened.fd)

  if not probe.performed:
    result.reason = "the bounded probe did not reach the medium " & witness.path
    return
  if probe.outcome == blkid.bkUnresolved:
    result.reason = "the bounded probe did not finish within its execution " &
      "bound, so it established nothing about the medium"
    return

  let recognised = recognisedFormats(probe)
  if recognised.len == 0:
    result.reason = "the qualified detector set recognised no format on " &
      witness.path & ", so the medium is not a witness for any detector"
    return
  if witness.expected.len > 0 and witness.expected notin recognised:
    result.reason = "the qualified detector set recognised " &
      recognised.join(", ") & " on " & witness.path &
      " and not the expected format " & witness.expected &
      ", so the medium is not a witness for the detector " & witness.detector
    return

  # The **observation** the qualification rests on: the formats the library
  # actually recognised on the medium, the format the operator expected, the
  # medium itself, and the runtime configuration it was recognised with. The
  # digest is derived from this observation by `producerEvidenceDigest` and is
  # never a literal composed here, so the recorded digest is a function of the
  # evidence and not of a string this module invented.
  let evidence = ProducerWitnessEvidence(detector: witness.detector,
    medium: witness.path, expected: witness.expected, recognised: recognised,
    libraryVersion: configuration.libraryVersion,
    libraryDate: configuration.libraryDate,
    superblockFlags: configuration.superblockFlags,
    partitionFlags: configuration.partitionFlags)

  let recorded = metadataprobe.recordNativeDetectorWitness(evidence, stateRoot)
  if not recorded.ok:
    result.reason = recorded.reason
    return
  result.ok = true
  result.reason = ""
  result.digest = producerEvidenceDigest(evidence)

proc qualifyAll*(witnesses: seq[QualificationWitness],
                 stateRoot: string): seq[tuple[detector: string,
                                               ok: bool, reason: string,
                                               digest: string]] =
  ## Qualify every named detector against its named medium.
  ##
  ## Every witness is attempted, so that one medium that does not qualify
  ## does not hide the others: a qualification is a fact about a detector and
  ## a medium, and the failures are facts too.
  result = @[]
  for witness in witnesses:
    let outcome = qualifyDetector(witness, stateRoot)
    result.add (detector: witness.detector, ok: outcome.ok,
                reason: outcome.reason, digest: outcome.digest)
