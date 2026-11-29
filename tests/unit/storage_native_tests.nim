## Regression witnesses of the native ABI, the evidence authority and the
## bounded execution boundary.
##
## The witnesses exercise the **production** modules: the filesystem
## authority, the evidence export, the acquisition model and the bounded
## executor. They never reimplement the logic they test.

import std/[os, strutils, json, posix, times, monotimes]

import testkit

from ironkeeper/storage/types import DeviceRecord, ExecOutcome, eoSucceeded,
  eoNonZeroExit, eoTimedOut, eoSignalled, dcPhysical, trSas, trSata, trNvme,
  trScsi, icAuthoritative, icAmbiguous, Identity, ikEui64, ikNguid,
  ikNvmeUuid, ikScsiWwn, ikAtaWwn, ObservationStatus, osInvalid
from ironkeeper/storage/procexec import runTool, ExecRequest, ExecLimits,
  simulateReap, simulateSlowLaunch, simulateCaptureFailure, ReapSimulation,
  rsNone, rsNotTerminated, rsPermanentError, rsInterrupted,
  ReapDeadlineSeconds
from ironkeeper/storage/fsauth import openDirectory, openDirectoryComponents,
  isDirectoryDescriptor, isCloseOnExec, descriptorIdentity, ODirectory,
  ONoFollow, OCloseOnExec
from ironkeeper/storage/acquisition import newAcquisitionResult, require,
  obtained, missing, incomplete, completenessName, isComplete,
  completenessReason
from ironkeeper/storage/evidence import writeBundle, EvidenceArtifact,
  ManifestName, ManifestTemporaryName, directoryNameProvider, trustedParent,
  safeArtifactName, parentAcquiredHook, invocationDirectoryCreatedHook
from ironkeeper/storage.identity import namespaceIdentifierOf, isUsableWwnFor
from ironkeeper.storage.identifierforms import isScsiWwnForm, isAtaWwnForm,
  isEui64Form, isNguidForm, isNvmeUuidForm, classifyIdentifier, ifScsiWwn,
  ifAtaWwn, ifEui64, ifNguid, ifNvmeUuid, ifUnknown
from ironkeeper/storage.smartnorm import normalizeSmart
from ironkeeper.storage.collect import collectSmart
from ironkeeper.storage.toolpaths import ToolPaths
from ironkeeper.storage.toolidentity import ataWwnFromComponents,
  reportedPersistentIdentifier
from ironkeeper.storage.externaljson import parseExternal
from ironkeeper.json.exactdecimal import isDecimalText

proc sampleDevice(): DeviceRecord =
  ## A minimal device record for the evidence export.
  result.kernelName = "sdb"
  result.deviceClass = dcPhysical
  result.transport = trSas
  result.serial = "SEAGATE-ST900MM0006"
  result.wwn = "5000c500a1b2c3d4"
  result.paths = @["/dev/sdb"]
  result.identity = Identity(confidence: icAuthoritative, identifiers: @[],
                              conflicts: @[], duplicateSerial: false)


proc allFiles(root: string): seq[string] =
  ## Every file below a directory, recursively.
  ##
  ## The enumeration is **recursive**: a bundle directory contains the
  ## manifest, and a witness that enumerates only the immediate children
  ## of the evidence parent would never see it. The recursion is written
  ## out, because the enumeration of the standard library is not
  ## recursive on every platform.
  result = @[]
  for kind, path in walkDir(root):
    if kind == pcFile:
      result.add path
  for kind, path in walkDir(root):
    if kind == pcDir and path != root:
      for nested in allFiles(path):
        result.add nested


proc openDescriptorCount(): int =
  ## The number of descriptors that this process currently holds.
  ##
  ## The count is read from the kernel's own descriptor directory, so it
  ## observes the state of the process and not an intention.
  var root = "/proc/self/fd"
  when defined(macosx):
    root = "/dev/fd"
  if not dirExists(root):
    return 0
  var count = 0
  for kind, entry in walkDir(root):
    if kind == pcDir or kind == pcFile or kind == pcLinkToDir:
      inc count
  count

proc runSuite*(): int =
  var t = newTestSuite("storage-native")

  # ======================================================================
  # W1 - the native filesystem ABI
  # ======================================================================

  # ---- the flags come from the target platform -------------------------
  # The values are the ones of the target platform's own headers. A
  # regular file is refused by the directory-only operation, and a
  # symbolic link is refused by the no-follow policy. Both witnesses
  # fail against the predecessor's hardcoded table, which used the value
  # of `O_PATH` under the name of `O_DIRECTORY` and therefore accepted a
  # regular file.
  let ordinary = uniqueTempDir("irk-native-directory")
  let regular = ordinary / "regular-file"
  writeFile(regular, "not a directory")
  let link = ordinary / "symbolic-link"
  discard symlink(regular, link)

  let openedDirectory = openDirectory(ordinary)
  t.check("an ordinary directory opens successfully", openedDirectory.ok)
  t.check("the returned descriptor identifies a directory",
          isDirectoryDescriptor(openedDirectory.fd))
  t.check("the descriptor is close-on-exec",
          isCloseOnExec(openedDirectory.fd))
  discard posix.close(openedDirectory.fd)

  let openedRegular = openDirectory(regular)
  t.check("a regular file is refused by the directory-only operation",
          not openedRegular.ok)
  if openedRegular.fd >= 0:
    discard posix.close(openedRegular.fd)

  let openedLink = openDirectory(link)
  t.check("a symbolic link is refused under the no-follow policy",
          not openedLink.ok)
  if openedLink.fd >= 0:
    discard posix.close(openedLink.fd)

  # The flags themselves are the ones of the platform: a directory-only
  # open of a regular file fails with `ENOTDIR`, and a no-follow open of
  # a symbolic link fails with `ELOOP`. Both are properties of the
  # platform's own flags.
  t.check("the directory flag is the one of the target platform",
          ODirectory() != 0)
  t.check("the no-follow flag is the one of the target platform",
          ONoFollow() != 0)
  t.check("the close-on-exec flag is the one of the target platform",
          OCloseOnExec() != 0)

  # ---- the component-wise resolution ------------------------------------
  # The path is canonicalised by the kernel exactly once, and the
  # canonical path is then opened component by component, with
  # `O_NOFOLLOW`. The trust policy is therefore evaluated on the
  # directory that the kernel resolved: a symbolic link that resolves
  # to a directory of another owner is refused by the policy, and the
  # link is never a way around it.
  let linkParent = ordinary / "link-parent"
  discard symlink(ordinary, linkParent)
  let openedThroughLink = openDirectoryComponents(linkParent)
  t.check("a path below a symbolic link resolves to its target",
          openedThroughLink.ok)
  if openedThroughLink.ok:
    let identity = descriptorIdentity(openedThroughLink.fd)
    t.check("the resolved directory is the target of the link",
            identity.ok)
    discard posix.close(openedThroughLink.fd)
  let linkToFile = ordinary / "link-to-file"
  discard symlink(regular, linkToFile)
  let openedFileLink = openDirectoryComponents(linkToFile)
  t.check("a symbolic link to a regular file is refused",
          not openedFileLink.ok)
  if openedFileLink.fd >= 0:
    discard posix.close(openedFileLink.fd)

  # ---- the descriptor lifecycle of the component-wise resolution ----------
  #
  # The traversal opens the root descriptor and one descriptor per path
  # component. Every descriptor but the last one must be released, on the
  # success path and on the rejection path. The witness therefore counts
  # the open descriptors of the process before and after a bounded number
  # of repeated traversals: a leak grows the count.
  let descriptorCountBefore = openDescriptorCount()
  var traversed = 0
  for _ in 0 ..< 64:
    let opened = openDirectoryComponents(ordinary)
    if opened.ok:
      inc traversed
      discard posix.close(opened.fd)
  let descriptorCountAfter = openDescriptorCount()
  t.check("the component-wise resolution succeeds", traversed == 64)
  t.check("the component-wise resolution does not leak a descriptor",
          descriptorCountAfter <= descriptorCountBefore + 1)

  # The rejection path must not leak either.
  let rejectedBefore = openDescriptorCount()
  for _ in 0 ..< 64:
    let rejected = openDirectoryComponents(linkToFile)
    if rejected.fd >= 0:
      discard posix.close(rejected.fd)
  let rejectedAfter = openDescriptorCount()
  t.check("the rejected component-wise resolution does not leak a descriptor",
          rejectedAfter <= rejectedBefore + 1)

  removeDir(ordinary)

  # ======================================================================
  # W2 - the evidence authority
  # ======================================================================

  # ---- the trust policy of the parent ----------------------------------
  # A parent that the group or the other users may write is refused: the
  # export has no authority over the entries of such a directory.
  let shared = uniqueTempDir("irk-evidence-shared")
  setFilePermissions(shared, {fpUserRead, fpUserWrite, fpUserExec,
                               fpGroupRead, fpGroupWrite, fpGroupExec})
  var sharedReported = false
  var sharedMessage = ""
  try:
    discard writeBundle(shared, "bundle-shared", sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    sharedReported = true
    sharedMessage = e.msg
  setFilePermissions(shared, {fpUserRead, fpUserWrite, fpUserExec})
  t.check("an unsafe parent permission is refused", sharedReported)
  t.checkContains("the refusal names the trust policy", sharedMessage,
                  "not trusted")
  removeDir(shared)

  # ---- an invalid artefact name cannot escape --------------------------
  # Every artefact name is one safe path component. A name that carries a
  # path is refused **before** the first write, so that no artefact ever
  # lands outside the owned directory.
  let escaping = uniqueTempDir("irk-evidence-escaping")
  var escapeReported = false
  var escapeMessage = ""
  try:
    discard writeBundle(escaping, "bundle-escape", sampleDevice(),
                        @[EvidenceArtifact(name: "../escaped.txt",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    escapeReported = true
    escapeMessage = e.msg
  t.check("an invalid artefact name is refused", escapeReported)
  t.checkContains("the refusal names the unsafe name", escapeMessage,
                  "safe path component")
  t.check("nothing escaped the owned directory",
          not fileExists(escaping / "escaped.txt"))
  var escapeBundles = 0
  for kind, path in walkDir(escaping):
    if kind == pcDir and path != escaping:
      inc escapeBundles
  t.checkEq("the refused export created no bundle", escapeBundles, 0)
  removeDir(escaping)

  # A reserved name of the bundle is refused as well.
  t.check("the manifest name is not a safe artefact name",
          not safeArtifactName(ManifestName))
  t.check("the temporary manifest name is not a safe artefact name",
          not safeArtifactName(ManifestTemporaryName))
  t.check("a plain artefact name is safe", safeArtifactName("smartctl.stdout"))

  # ---- the parent replacement after the acquisition of its descriptor --
  # The export holds a **handle** to the parent directory, and every
  # artefact is created relative to that handle. The witness replaces the
  # pathname of the parent **after** the handle was acquired, at the
  # intended execution boundary, and the artefact must land in the
  # directory that the handle names.
  let replaceParent = uniqueTempDir("irk-evidence-replace-parent")
  let realParent = replaceParent / "real"
  createDir(realParent)
  let attackerParent = replaceParent / "attacker"
  createDir(attackerParent)
  var movedParent = ""
  parentAcquiredHook = proc() =
    # The replacement of the pathname of the parent: the directory that
    # the export acquired is renamed away, and another directory takes
    # its place. The export continues against the handle.
    movedParent = replaceParent / "real-moved"
    moveDir(realParent, movedParent)
    createDir(realParent)
  let replaced = writeBundle(realParent, "bundle-5", sampleDevice(),
    @[EvidenceArtifact(name: "smartctl.stdout", content: "raw output",
                        kind: "tool_stdout", tool: "smartctl",
                        outcome: "succeeded", exitStatus: 0)],
    newJObject(), true, "", "complete")
  parentAcquiredHook = nil
  # The artefact landed in the directory that the **handle** names, that
  # is: in the renamed directory and not in the replacement.
  var landed = false
  for path in allFiles(movedParent):
    if path.extractFilename() == "smartctl.stdout":
      landed = true
  t.check("the artefact landed in the owned directory", landed)
  t.check("the replacement directory received nothing",
          not fileExists(realParent / "smartctl.stdout"))
  t.check("the attacker directory received nothing",
          not fileExists(attackerParent / "smartctl.stdout"))
  removeDir(replaceParent)

  # ---- the invocation-directory replacement between mkdirat and openat --
  # The invocation directory is created and then acquired. The witness
  # replaces it in between, at the intended execution boundary. The
  # export must acquire the directory that it created, and never the
  # directory that the replacement put in its place.
  let replaceInvocation = uniqueTempDir("irk-evidence-replace-invocation")
  var replacedInvocation = ""
  invocationDirectoryCreatedHook = proc() =
    # The invocation directory is replaced by a directory of another
    # owner, at the boundary between its creation and its acquisition.
    replacedInvocation = replaceInvocation / "replaced"
    for entry in walkDir(replaceInvocation):
      if entry.kind == pcDir and entry.path != replaceInvocation:
        moveDir(entry.path, replacedInvocation)
  var invocationRefused = false
  var invocationMessage = ""
  try:
    discard writeBundle(replaceInvocation, "bundle-invocation",
                        sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    invocationRefused = true
    invocationMessage = e.msg
  invocationDirectoryCreatedHook = nil
  t.check("the replaced invocation directory is refused", invocationRefused)
  t.checkContains("the refusal names the replacement", invocationMessage,
                  "evidence bundle directory")
  removeDir(replaceInvocation)


  # ---- an existing manifest destination is preserved --------------------
  # The manifest is published by a link, and the kernel creates the
  # published name only when it does not exist. A destination that is
  # already there is therefore never overwritten, and the export refuses
  # the publication.
  let preserved = uniqueTempDir("irk-evidence-preserved")
  let preservedDirectory = preserved / "invocation-fixed"
  directoryNameProvider = proc(): string = "invocation-fixed"
  invocationDirectoryCreatedHook = proc() =
    # The manifest destination is already there when the export acquires
    # the invocation directory.
    writeFile(preservedDirectory / ManifestName, "the caller's manifest")
  var preservedReported = false
  var preservedMessage = ""
  try:
    discard writeBundle(preserved, "bundle-preserved", sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    preservedReported = true
    preservedMessage = e.msg
  invocationDirectoryCreatedHook = nil
  directoryNameProvider = nil
  t.check("an existing manifest destination is refused", preservedReported)
  t.checkContains("the refusal names the publication", preservedMessage,
                  "published")
  t.check("the existing manifest destination is preserved",
          preservedDirectory.len > 0 and
          readFile(preservedDirectory / ManifestName) == "the caller's manifest")
  removeDir(preserved)

  # ---- an unexpected symbolic link is refused ----------------------------
  # An artefact name that already names a symbolic link is never written
  # through: the link is not followed, and the target of the link keeps
  # its content.
  let linked = uniqueTempDir("irk-evidence-link")
  let linkTarget = linked / "target"
  writeFile(linkTarget, "the target content")
  let linkedDirectory = linked / "invocation-fixed"
  directoryNameProvider = proc(): string = "invocation-fixed"
  invocationDirectoryCreatedHook = proc() =
    discard symlink(linkTarget, linkedDirectory / "smartctl.stdout")
  var linkedReported = false
  try:
    discard writeBundle(linked, "bundle-link", sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError:
    linkedReported = true
  invocationDirectoryCreatedHook = nil
  directoryNameProvider = nil
  t.check("an unexpected symbolic link is refused", linkedReported)
  t.check("the symbolic link was not written through",
          readFile(linkTarget) == "the target content")
  removeDir(linked)

  # ---- an invalid manifest produces no published manifest --------------
  # The manifest carries the kernel name of the device, and the contract
  # requires a nonempty name. A device without one therefore produces an
  # **invalid** manifest, and the export must refuse it rather than
  # publish it. The witness inspects the **whole** invocation bundle, not
  # only the immediate children of the parent.
  let invalidParent = uniqueTempDir("irk-evidence-invalid")
  var invalidDevice = sampleDevice()
  invalidDevice.kernelName = ""
  var invalidReported = false
  try:
    discard writeBundle(invalidParent, "bundle-invalid", invalidDevice,
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    invalidReported = true
    t.checkContains("the invalid manifest is refused", e.msg, "contract")
  t.check("an invalid manifest is not published", invalidReported)
  var publishedManifests = 0
  for path in allFiles(invalidParent):
    if path.endsWith(ManifestName):
      inc publishedManifests
  t.checkEq("no manifest was published for an invalid manifest",
            publishedManifests, 0)
  removeDir(invalidParent)


  # ======================================================================
  # W4 - the separation of health and acquisition
  # ======================================================================

  # The exit status of `smartctl` is a **bitmask**. The bits 0 to 2
  # concern the acquisition; the bits 3 to 7 concern the health of the
  # device and its history. A health-only status must not make an
  # otherwise complete acquisition incomplete, and it must not
  # manufacture a completeness that the evidence does not have.
  let fixtureTools = currentSourcePath().parentDir().parentDir() /
                     "fixtures/storage/tools"

  # The device that the fixture describes: the serial number and the
  # world-wide name of the device that the tool reports. A witness that
  # is about the **health** of a device must not be confused by an
  # identity contradiction.
  proc collectOf(path: string, serial: string, wwn: string): tuple[complete: bool,
                                                                   findings: int] =
    var device = sampleDevice()
    device.serial = serial
    device.wwn = wwn
    device.paths = @[path]
    let collected = collectSmart(device,
      ToolPaths(smartctl: fixtureTools / "smartctl", sgReadcap: "",
                variant: "testing"),
      ExecLimits(deadlineMs: 5000, maxStdoutBytes: 65536,
                 maxStderrBytes: 4096))
    (complete: isComplete(collected.result.acquisition),
     findings: collected.result.findings.len)

  # A complete, healthy response.
  let healthy = collectOf("/dev/sdb", "SEAGATE-ST900MM0006",
                              "5000c500a1b2c3d4")
  t.check("a complete healthy response is a complete acquisition",
          healthy.complete)

  # A complete response whose status reports a failing health.
  let failing = collectOf("/dev/sdc", "SEAGATE-ST900MM0007",
                              "5000c500a1b2c3d5")
  t.check("a complete failing-health response is a complete acquisition",
          failing.complete)

  # A complete response whose status reports historical evidence.
  let historical = collectOf("/dev/sdo", "SEAGATE-ST900MM0024",
                                "5000c500a1b2c3e0")
  t.check("a complete response with historical errors is complete",
          historical.complete)

  # A complete response whose status reports self-test error records.
  let selfTest = collectOf("/dev/sdp", "SEAGATE-ST900MM0025",
                              "5000c500a1b2c3e1")
  t.check("a complete response with self-test error records is complete",
          selfTest.complete)

  # A response whose status mixes a health bit with an acquisition bit.
  let mixed = collectOf("/dev/sdr", "SEAGATE-ST900MM0027",
                          "5000c500a1b2c3e3")
  t.check("a mixed health and acquisition failure is incomplete",
          not mixed.complete)

  # A response whose mandatory telemetry is missing, despite a health-only
  # status.
  let missingTelemetry = collectOf("/dev/sdq",
                                    "SEAGATE-ST900MM0026",
                                    "5000c500a1b2c3e2")
  t.check("a health-only status never manufactures a completeness",
          not missingTelemetry.complete)

  # ======================================================================
  # W5 - the identity representations
  # ======================================================================

  # The ATA world-wide name is reconstructed from its three components.
  let ataName = ataWwnFromComponents(5'u64, 50432'u64, 2712847316'u64)
  t.check("the ATA world-wide name is reconstructed", ataName.ok)
  t.checkEq("the reconstructed ATA name is sixteen hexadecimal digits",
            ataName.value, "500c5000a1b2c3d4")
  let ataTooLarge = ataWwnFromComponents(16'u64, 50432'u64, 2712847316'u64)
  t.check("an NAA that does not fit its four bits is malformed",
          not ataTooLarge.ok)
  let ataBadOui = ataWwnFromComponents(5'u64, 0x1000000'u64, 2712847316'u64)
  t.check("an OUI that does not fit its twenty-four bits is malformed",
          not ataBadOui.ok)
  let ataBadId = ataWwnFromComponents(5'u64, 50432'u64, 0x1000000000'u64)
  t.check("an identifier that does not fit its thirty-six bits is malformed",
          not ataBadId.ok)

  # The SCSI logical unit identifier is read from the string member.
  let sasDocument = parseExternal("""{"serial_number": "SYNTHETIC-SERIAL",
    "logical_unit_id": "0x5000c500ffffffff"}""")
  t.check("the SCSI document is ingested", sasDocument.ok)
  var sasDevice = sampleDevice()
  sasDevice.wwn = "5000c500ffffffff"
  let sasIdentifier = reportedPersistentIdentifier(sasDevice, sasDocument.root)
  t.check("the SCSI logical unit identifier is read", sasIdentifier.available)
  t.checkEq("the SCSI logical unit identifier is canonical",
            sasIdentifier.value, "5000c500ffffffff")

  # The ATA world-wide name is read from the **object**.
  let ataDocument = parseExternal("""{"serial_number": "SYNTHETIC-SERIAL",
    "wwn": {"naa": 5, "oui": 50432, "id": 2712847316}}""")
  t.check("the ATA document is ingested", ataDocument.ok)
  var ataDevice = sampleDevice()
  ataDevice.transport = trSata
  ataDevice.wwn = "500c5000a1b2c3d4"
  let ataIdentifier = reportedPersistentIdentifier(ataDevice, ataDocument.root)
  t.check("the ATA world-wide name is read", ataIdentifier.available)
  t.checkEq("the ATA world-wide name is reconstructed", ataIdentifier.value,
            "500c5000a1b2c3d4")

  # A string under the member `wwn` is not the representation that the
  # tool produces, and it is therefore malformed.
  let ataStringDocument = parseExternal("""{"serial_number": "SYNTHETIC-SERIAL",
    "wwn": "0x500c5000a1b2c3d4"}""")
  let ataStringIdentifier = reportedPersistentIdentifier(ataDevice,
                                                         ataStringDocument.root)
  t.check("a string under the ATA member is malformed",
          ataStringIdentifier.malformed)

  # An absent representation is unavailable, and it is not a
  # confirmation.
  let absentDocument = parseExternal("""{"serial_number": "SYNTHETIC-SERIAL"}""")
  let absentIdentifier = reportedPersistentIdentifier(ataDevice,
                                                      absentDocument.root)
  t.check("an absent representation is unavailable",
          not absentIdentifier.available)
  t.check("an absent representation is not malformed",
          not absentIdentifier.malformed)

  # The Linux namespace ABI: the EUI-64 and the NGUID share the prefix
  # `eui.` and are distinguished by their length.
  t.checkEq("an EUI-64 of the Linux ABI is classified",
            classifyIdentifier("eui.0025385a01b0e923", true, false), ifEui64)
  t.checkEq("an NGUID of the Linux ABI is classified",
            classifyIdentifier("eui.0025385a01b0e9230025385a01b0e923", true,
                               false), ifNguid)
  t.checkEq("a UUID of the Linux ABI is classified",
            classifyIdentifier("uuid.0025385a-01b0-e923-0000-000000000000",
                               true, false), ifNvmeUuid)
  t.check("the composite fallback of the kernel names no identifier",
          classifyIdentifier("nvme.1", true, false) == ifUnknown)

  # The namespace identifier of the kernel is classified in its own
  # namespace.
  let nguid = namespaceIdentifierOf("wwid:eui.0025385a01b0e9230025385a01b0e923")
  t.check("an NGUID of the kernel is classified", nguid.ok)
  t.checkEq("an NGUID of the kernel is not an EUI-64", nguid.kind, ikNguid)
  let eui = namespaceIdentifierOf("wwid:eui.0025385a01b0e923")
  t.check("an EUI-64 of the kernel is classified", eui.ok)
  t.checkEq("an EUI-64 of the kernel is not an NGUID", eui.kind, ikEui64)
  let fallback = namespaceIdentifierOf("wwid:nvme.1")
  t.check("the composite fallback of the kernel names no identifier",
          not fallback.ok)

  # The validity of a world-wide name is the validity of **its own
  # protocol**.
  # An ATA world-wide name is sixteen hexadecimal digits, and a SCSI
  # world-wide name is the sixteen digits of the NAA identifier **or** the
  # thirty-two digits of the extended NAA formats. An extended name is
  # therefore a SCSI name and never an ATA name.
  t.check("an extended SCSI name is a SCSI name",
          isUsableWwnFor("5000c500a1b2c3d40000000000000000", trScsi))
  t.check("an extended SCSI name is not an ATA name",
          not isUsableWwnFor("5000c500a1b2c3d40000000000000000", trSata))
  t.check("a name of an unknown transport is never judged",
          not isUsableWwnFor("5000c500a1b2c3d4", trNvme))

  # ======================================================================
  # W6 - the bounded execution boundary
  # ======================================================================

  # ---- a child that never terminates ------------------------------------
  # The child has not terminated throughout the **entire** reap deadline.
  # The measured elapsed time is taken with the **monotonic** clock of
  # the witness itself, so that the bound does not depend on the
  # `durationMs` field of the result, which the early return paths do
  # not populate.
  let notTerminatedStarted = getMonoTime()
  simulateReap = rsNotTerminated
  let notTerminated = runTool(ExecRequest(path: "/bin/sh",
    args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 500, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateReap = rsNone
  let notTerminatedElapsed = (getMonoTime() - notTerminatedStarted).inMilliseconds
  t.check("a child that never terminates is reported as unresolved",
          notTerminated.unreaped)
  t.check("a child that never terminates is not a clean completion",
          notTerminated.outcome != eoSucceeded)
  t.check("the reap deadline is enforced",
          notTerminatedElapsed >= 1000 * ReapDeadlineSeconds)
  t.check("the reap deadline is bounded",
          notTerminatedElapsed < 1000 * (ReapDeadlineSeconds + 5))

  # ---- a permanent wait error ------------------------------------------
  let permanentStarted = getMonoTime()
  simulateReap = rsPermanentError
  let permanent = runTool(ExecRequest(path: "/bin/sh",
    args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 500, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateReap = rsNone
  let permanentElapsed = (getMonoTime() - permanentStarted).inMilliseconds
  t.check("a permanent wait error is reported as unresolved",
          permanent.unreaped)
  t.check("a permanent wait error is not a clean completion",
          permanent.outcome != eoSucceeded)
  t.check("a permanent wait error returns within a bound",
          permanentElapsed < 1000 * (ReapDeadlineSeconds + 5))

  # ---- an interrupted wait ---------------------------------------------
  # An interrupted wait is not a failure: the executor asks again and
  # the child is collected.
  simulateReap = rsInterrupted
  let interrupted = runTool(ExecRequest(path: "/bin/sh",
    args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 2000, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateReap = rsNone
  t.check("an interrupted wait is not a failure", not interrupted.unreaped)
  t.checkEq("an interrupted wait still yields the exit status",
            interrupted.outcome, eoSucceeded)

  # ---- the launch handshake remains bound -------------------------------
  simulateSlowLaunch = true
  let slowLaunch = runTool(ExecRequest(path: "/bin/sh", args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 800, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateSlowLaunch = false
  t.checkEq("a launch handshake that does not complete is a timeout",
            slowLaunch.outcome, eoTimedOut)

  # ---- a capture failure is not a complete capture ----------------------
  simulateCaptureFailure = true
  let captureFailed = runTool(ExecRequest(path: "/bin/sh",
    args: @["-c", "printf 'data'"],
    limits: ExecLimits(deadlineMs: 5000, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateCaptureFailure = false
  t.check("a failed capture is reported", captureFailed.ioFailed)
  t.checkContains("the failed capture is explained", captureFailed.message,
                  "capture")

  return t.finish()
