## The fresh identity and registration observation of one collection subject.
##
## A collection pass has to be able to say **which device it observed** and
## **which registration generation** of that device it observed, without
## taking either statement from its caller. Before this module existed the
## confidence of the persistent identity was a string a caller put into the
## request, and the guard read that string as though it were an observation.
## A sealed unsupported assertion is still an unsupported assertion, so the
## pass now performs the observation itself.
##
## ## What is observed
##
## * the **device directory** the kernel associates with the subject's device
##   number, through `<sysfs>/dev/block/<major>:<minor>`;
## * the **registration identity** - the kernel's `diskseq` attribute, the
##   same quantity the opened-descriptor verification compares against;
## * the **persistent identifiers** - a world-wide name or an NVMe namespace
##   identifier - from which the confidence follows, using the vocabulary of
##   `ironkeeper/storage/types.nim`;
## * the **duplication** of an identifier across the block devices this
##   invocation can enumerate, which is what makes an identity ambiguous
##   rather than merely present.
##
## Nothing here is inferred from the absence of an attribute: an identifier
## that was not read is recorded as a failure of the observation, and the
## confidence is then `unresolved`, never `probable`. An identity whose
## uniqueness could not be enumerated is never reported as authoritative.

import std/[os, posix, strutils, sets]

from ironkeeper/storage/types import IdentityConfidence, icAuthoritative,
  icProbable, icAmbiguous, icUnresolved, confidenceName
from ironkeeper/storage/identity import isUsableWwn, isAllZeroHex

const MaxIdentityNodes* = 1024
  ## The bound on the number of block devices the duplication scan visits.
  ## An enumeration that reaches the bound is **incomplete**, and an
  ## incomplete duplication scan never establishes a unique identity.

type
  SubjectIdentity* = object
    ## What this pass observed about the identity of its subject.
    observed*: bool
      ## True when the subject's device directory was found. A subject the
      ## kernel does not name cannot have an observed identity.
    kernelName*: string
      ## The kernel name the **observation** yielded, as a label.
    registration*: string
      ## The registration identity the kernel states for the subject, as the
      ## `diskseq` attribute. Empty when the kernel states none.
    registrationSource*: string
      ## The attribute the registration was read from.
    confidence*: IdentityConfidence
      ## The confidence that follows from the identifiers that were observed.
    identifiers*: seq[string]
      ## The persistent identifiers that were observed, as `kind=value`.
    sources*: seq[string]
      ## The attributes the identifiers were read from.
    duplicates*: seq[string]
      ## The identifiers another block device carries as well.
    incompleteDuplicationScan*: bool
      ## True when the duplication scan could not enumerate every device.
      ## The scan then establishes nothing about uniqueness.
    failures*: seq[string]
      ## Why an attribute could not be read. Absence of evidence is
      ## recorded, never converted into a value.

proc readAttribute(path: string): tuple[ok: bool, value: string] =
  ## Read one sysfs attribute. A missing file is `ok == false`: the value of
  ## an attribute that does not exist is not the empty string, it is absent.
  if not fileExists(path):
    return (ok: false, value: "")
  try:
    (ok: true, value: readFile(path).strip())
  except CatchableError:
    (ok: false, value: "")

proc normalizeIdentifier(value: string): string =
  ## The comparable form of an identifier: lower case and without the
  ## prefixes the kernel puts in front of it.
  var text = value.toLowerAscii()
  for prefix in ["naa-", "eui-", "nvme-eui.", "scsi-"]:
    if text.startsWith(prefix):
      text = text[prefix.len .. ^1]
  text.strip()

proc identifierOfDirectory(deviceDir: string):
                         tuple[found: bool, value: string, attribute: string] =
  ## The persistent identifier one device directory states, if any.
  for attribute in ["wwid", "device/wwid", "eui", "device/eui"]:
    let read = readAttribute(deviceDir / attribute)
    if read.ok and read.value.len > 0 and not isAllZeroHex(read.value) and
        isUsableWwn(read.value):
      return (found: true, value: read.value, attribute: attribute)
  (found: false, value: "", attribute: "")

proc classify(observed: bool, identifiers, duplicates: seq[string]):
             IdentityConfidence =
  ## The confidence that follows from what was observed.
  if duplicates.len > 0:
    return icAmbiguous
  if not observed or identifiers.len == 0:
    return icUnresolved
  icAuthoritative

proc readLinkTarget(path: string): string =
  ## The target of one symbolic link, resolved relative to the directory
  ## that holds it, or the empty text when `path` is not a link.
  try:
    var buffer: array[4096, char]
    let written = posix.readlink(path.cstring, addr buffer[0], 4095)
    if written <= 0:
      return ""
    var target = newString(written)
    copyMem(addr target[0], addr buffer[0], written)
    if target.startsWith("/"):
      target
    else:
      normalizedPath(path.parentDir / target)
  except IOError, OSError:
    ""

proc resolveDeviceDir(link: string): string =
  ## The device directory a sysfs device-number entry points at.
  ##
  ## The chain is followed by hand and bounded: a symlink loop is a failure
  ## of the observation, never a hang.
  var current = link
  for _ in 0 ..< 16:
    let next = readLinkTarget(current)
    if next.len == 0:
      return if dirExists(current): current else: ""
    current = next
  ""

proc observeSubjectIdentity*(sysfsRoot, subjectKey: string): SubjectIdentity =
  ## Observe the identity and the registration of `subjectKey` from `sysfsRoot`.
  ##
  ## The observation is independent of any caller's statement: the device
  ## directory is resolved from the **device number**, which is what the
  ## canonical subject of the guard is, and the registration is read from the
  ## attribute the kernel publishes. A subject the kernel does not name is
  ## reported as unobserved, which is a refusal, not an empty observation.
  result.confidence = icUnresolved
  if subjectKey.len == 0:
    result.failures.add "the subject names no device number"
    return
  let link = sysfsRoot / "dev/block" / subjectKey
  if not (fileExists(link) or dirExists(link)):
    result.failures.add "the sysfs device-number entry " & link &
      " does not exist, so the subject is not a device this host names"
    return
  let deviceDir = resolveDeviceDir(link)
  if not dirExists(deviceDir):
    result.failures.add "the device directory of " & subjectKey &
      " could not be resolved from " & link
    return
  result.observed = true
  result.kernelName = deviceDir.lastPathPart

  # ---- the registration identity ------------------------------------------
  let direct = readAttribute(deviceDir / "diskseq")
  if direct.ok and direct.value.len > 0:
    result.registration = direct.value
    result.registrationSource = deviceDir / "diskseq"
  else:
    # A partition carries no `diskseq` of its own: its registration is the
    # registration of the whole disk it lives on, which in sysfs is the
    # parent directory of the partition.
    let parent = readAttribute(deviceDir.parentDir / "diskseq")
    if parent.ok and parent.value.len > 0:
      result.registration = parent.value
      result.registrationSource = deviceDir.parentDir / "diskseq"
    else:
      result.failures.add "the kernel states no diskseq attribute for " &
        subjectKey & ", so the registration of this generation of the " &
        "device cannot be observed"

  # ---- the persistent identifiers -----------------------------------------
  var seen = initHashSet[string]()
  let own = identifierOfDirectory(deviceDir)
  if own.found:
    let normalized = normalizeIdentifier(own.value)
    seen.incl(normalized)
    result.identifiers.add own.attribute.replace('/', '_') & '=' & own.value
    result.sources.add deviceDir / own.attribute

  # ---- the duplication scan -------------------------------------------------
  #
  # An identifier that another block device also carries identifies nothing,
  # so the scan is what separates `authoritative` from `ambiguous`. A scan
  # that could not enumerate every device establishes neither.
  let classDir = sysfsRoot / "class/block"
  if not dirExists(classDir):
    result.incompleteDuplicationScan = true
    result.failures.add "the block-device class directory " & classDir &
      " does not exist, so uniqueness of the identity was not established"
  else:
    var visited = 0
    var complete = true
    try:
      for kind, path in walkDir(classDir):
        if kind != pcDir and kind != pcFile:
          continue
        inc visited
        if visited > MaxIdentityNodes:
          complete = false
          break
        let otherDir = resolveDeviceDir(path)
        if not dirExists(otherDir):
          complete = false
          continue
        let otherKey = readAttribute(otherDir / "dev")
        if otherKey.ok and otherKey.value == subjectKey:
          continue
        let other = identifierOfDirectory(otherDir)
        if other.found and seen.containsOrIncl(normalizeIdentifier(other.value)):
          result.duplicates.add other.value
    except CatchableError as error:
      complete = false
      result.failures.add "the duplication scan failed: " & error.msg
    result.incompleteDuplicationScan = not complete
    if not complete:
      result.failures.add "the duplication scan reached its bound or could " &
        "not resolve a device, so uniqueness of the identity was not " &
        "established"
  if result.duplicates.len > 0:
    result.failures.add "another block device carries the same persistent " &
      "identifier, so the identity is ambiguous"
  result.confidence = classify(result.observed, result.identifiers,
                               result.duplicates)
  if result.incompleteDuplicationScan and result.confidence == icAuthoritative:
    # `authoritative` is a claim that this identifier belongs to this one
    # device. A scan that did not enumerate the devices cannot support it.
    result.confidence = icProbable

proc confidenceLabel*(identity: SubjectIdentity): string =
  ## The stable wire name of the observed confidence.
  confidenceName(identity.confidence)

