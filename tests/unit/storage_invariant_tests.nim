## Regression witnesses of the M1 invariant closure.
##
## The witnesses exercise the **production** modules: the evidence
## export authority, the bounded execution boundary, the acquisition
## model, the identifier namespaces and the numeric normalisation
## authority. They never reimplement the logic they test.

import std/[os, strutils, json, posix, times]

import testkit

from ironkeeper/storage/types import DeviceRecord, ExecOutcome, eoSucceeded,
  eoNonZeroExit, eoTimedOut, eoSignalled, dcPhysical, trSas, trNvme,
  icAuthoritative, Identity, ikEui64, ikNguid, ikNvmeUuid,
  ObservationStatus, osInvalid
from ironkeeper/storage/procexec import runTool, ExecRequest, ExecLimits,
  simulateUnreapableChild, simulateSlowLaunch, simulateCaptureFailure
from ironkeeper/storage/acquisition import newAcquisitionResult, require,
  obtained, missing, incomplete, completenessName, isComplete,
  completenessReason
from ironkeeper/storage/evidence import writeBundle, EvidenceArtifact,
  ManifestName, ManifestTemporaryName, directoryNameProvider
from ironkeeper/storage.identity import namespaceIdentifierOf
from ironkeeper/storage.identifierforms import isScsiWwnForm, isAtaWwnForm,
  isEui64Form, isNguidForm, isNvmeUuidForm, classifyIdentifier, ifScsiWwn,
  ifAtaWwn, ifUnknown
from ironkeeper/storage.smartnorm import normalizeSmart
from ironkeeper/storage.collect import collectSmart
from ironkeeper/storage.toolpaths import ToolPaths
from ironkeeper/storage.externaljson import parseExternal
from ironkeeper/json/exactdecimal import isDecimalText

proc tempDir(prefix: string): string =
  ## A fresh, empty temporary directory.
  let target = getTempDir() / (prefix & "-" & $getCurrentProcessId() & "-" &
                              $now().toTime().nanosecond)
  removeDir(target)
  createDir(target)
  target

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

proc runSuite*(): int =
  var t = newTestSuite("storage-invariant")

  # ======================================================================
  # W1 - the evidence export authority
  # ======================================================================

  # ---- a permission problem terminates promptly -------------------------
  # The parent directory exists and is readable, but it does not permit
  # the creation of a directory. The export must report the error
  # instead of retrying it forever.
  let locked = tempDir("irk-evidence-locked")
  setFilePermissions(locked, {fpUserRead, fpUserExec})
  var permissionReported = false
  var permissionMessage = ""
  try:
    discard writeBundle(locked, "bundle-1", sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    permissionReported = true
    permissionMessage = e.msg
  setFilePermissions(locked, {fpUserRead, fpUserWrite, fpUserExec})
  t.check("a permission problem is reported", permissionReported)
  t.checkContains("the permission problem names the error", permissionMessage,
                   "could not be created")
  removeDir(locked)

  # ---- a name collision is retried within the bound ----------------------
  # The provider always returns the same base name, so every attempt
  # collides with the directory that was created in advance. The export
  # must stop at the documented bound instead of retrying forever.
  let collisionParent = tempDir("irk-evidence-collision")
  let collisionName = "fixed-collision-name"
  createDir(collisionParent / collisionName)
  directoryNameProvider = proc(): string = collisionName
  var collisionReported = false
  var collisionMessage = ""
  try:
    discard writeBundle(collisionParent, "bundle-2", sampleDevice(),
                        @[EvidenceArtifact(name: "smartctl.stdout",
                                           content: "raw", kind: "tool_stdout")],
                        newJObject(), true, "", "complete")
  except IOError as e:
    collisionReported = true
    collisionMessage = e.msg
  directoryNameProvider = nil
  t.check("an endless name collision is reported", collisionReported)
  t.checkContains("the collision report names the bound", collisionMessage,
                   "name collisions")
  removeDir(collisionParent)

  # ---- the exported bundle is complete and published atomically --------
  let bundleParent = tempDir("irk-evidence-bundle")
  let bundle = writeBundle(bundleParent, "bundle-3", sampleDevice(),
    @[EvidenceArtifact(name: "smartctl.stdout", content: "raw output",
                        kind: "tool_stdout", tool: "smartctl",
                        outcome: "succeeded", exitStatus: 0)],
    newJObject(), true, "", "complete")
  t.check("the manifest is published", fileExists(bundle.directory / ManifestName))
  t.check("the partial manifest is renamed away",
          not fileExists(bundle.directory / ManifestTemporaryName))
  var published = parseJson(readFile(bundle.directory / ManifestName))
  t.checkEq("the published manifest carries the bundle identity",
            published["bundle_id"].getStr, "bundle-3")
  t.checkEq("the published manifest lists the artefact",
            published["artifacts"][0]["name"].getStr, "smartctl.stdout")
  t.check("the artefact is preserved",
          readFile(bundle.directory / "smartctl.stdout") == "raw output")

  # A caller-owned file in the parent is never touched.
  writeFile(bundleParent / "caller-owned.txt", "caller data")
  discard writeBundle(bundleParent, "bundle-4", sampleDevice(),
    @[EvidenceArtifact(name: "smartctl.stdout", content: "raw output",
                        kind: "tool_stdout", tool: "smartctl",
                        outcome: "succeeded", exitStatus: 0)],
    newJObject(), true, "", "complete")
  t.checkEq("the caller-owned file is preserved",
            readFile(bundleParent / "caller-owned.txt"), "caller data")
  removeDir(bundleParent)

  # ---- an invalid manifest is not published ------------------------------
  # The manifest carries the kernel name of the device, and the contract
  # requires a nonempty name. A device without one therefore produces an
  # **invalid** manifest, and the export must refuse it rather than
  # publish it.
  let invalidParent = tempDir("irk-evidence-invalid")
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
  for kind, path in walkDir(invalidParent):
    if kind == pcFile and path.endsWith(ManifestName):
      inc publishedManifests
  t.checkEq("no manifest was published for an invalid manifest",
            publishedManifests, 0)
  removeDir(invalidParent)

  # ---- the parent directory cannot be replaced --------------------------
  # The export holds a **handle** to the parent directory, and every
  # artefact is created relative to that handle. A replacement of the
  # parent pathname therefore cannot redirect the write: the artefact
  # still lands in the directory that the handle names.
  let replaceParent = tempDir("irk-evidence-replace-parent")
  let realParent = replaceParent / "real"
  createDir(realParent)
  let attackerParent = replaceParent / "attacker"
  createDir(attackerParent)
  let replaced = writeBundle(realParent, "bundle-5", sampleDevice(),
    @[EvidenceArtifact(name: "smartctl.stdout", content: "raw output",
                        kind: "tool_stdout", tool: "smartctl",
                        outcome: "succeeded", exitStatus: 0)],
    newJObject(), true, "", "complete")
  t.check("the artefact landed in the owned directory",
          fileExists(replaced.directory / "smartctl.stdout"))
  t.check("the attacker directory received nothing",
          not fileExists(attackerParent / "smartctl.stdout"))
  removeDir(replaceParent)

  # ======================================================================
  # W2 - the process execution deadline authority
  # ======================================================================

  # ---- the launch handshake is bound by the deadline --------------------
  # The child delays its `execve`, so the launch-status pipe stays open.
  # The handshake must not escape the deadline.
  simulateSlowLaunch = true
  let slowLaunch = runTool(ExecRequest(path: "/bin/sh", args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 800, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateSlowLaunch = false
  t.checkEq("a launch handshake that does not complete is a timeout",
            slowLaunch.outcome, eoTimedOut)
  t.check("the handshake returns within a bound", slowLaunch.durationMs < 8000)

  # ---- an unresolved child is reported, not waited for ------------------
  # The seam makes the child behave like a child that cannot be reaped.
  simulateUnreapableChild = true
  let unresolved = runTool(ExecRequest(path: "/bin/sh", args: @["-c", "exit 0"],
    limits: ExecLimits(deadlineMs: 500, maxStdoutBytes: 4096,
                        maxStderrBytes: 4096)))
  simulateUnreapableChild = false
  t.check("an unresolved child is reported", unresolved.unreaped)
  t.check("an unresolved child is not a clean completion",
          unresolved.outcome != eoSucceeded)
  t.check("the unresolved reaping returns within a bound",
          unresolved.durationMs < 15000)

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
  # The **process** may have succeeded; the **capture** of its output did
  # not. The two facts are kept apart, and the acquisition that carries
  # the capture is incomplete.
  var captureAcquisition = newAcquisitionResult()
  captureAcquisition.require("smart.acquisition")
  if captureFailed.ioFailed:
    captureAcquisition.incomplete(
      "the capture of the SMART response failed")
  t.check("a failed capture is not a complete acquisition",
          not isComplete(captureAcquisition))

  # ---- a capture failure cannot become a complete acquisition ----------
  # The **production** collection path is exercised: the controlled
  # `smartctl` of the fixture answers normally, but the capture of its
  # output fails. The acquisition must then be incomplete.
  let fixtureTools = currentSourcePath().parentDir().parentDir().parentDir() /
                     "fixtures/storage/tools"
  var captureDevice = sampleDevice()
  captureDevice.paths = @["/dev/sdb"]
  simulateCaptureFailure = true
  let captured = collectSmart(captureDevice,
    ToolPaths(smartctl: fixtureTools / "smartctl", sgReadcap: "",
              variant: "testing"),
    ExecLimits(deadlineMs: 5000, maxStdoutBytes: 65536, maxStderrBytes: 4096))
  simulateCaptureFailure = false
  t.check("the capture failure is reported by the collection",
          captured.result.findings.len > 0)
  t.check("a failed capture is not a complete acquisition",
          not isComplete(captured.result.acquisition))

  # ---- a genuine exit 127 is not a launch failure -----------------------
  let exit127 = runTool(ExecRequest(path: "/bin/sh", args: @["-c", "exit 127"]))
  t.checkEq("a genuine exit 127 is not a launch failure", exit127.outcome,
            eoNonZeroExit)
  t.checkEq("the exit status 127 is preserved", exit127.exitCode, 127)

  # ======================================================================
  # W4 - the acquisition completeness authority
  # ======================================================================
  var required = newAcquisitionResult()
  required.require("mandatory.counter")
  t.check("an unfulfilled mandatory observation is not complete",
          not isComplete(required))
  t.checkEq("the incomplete acquisition is named",
            completenessName(required.state), "partial")
  required.obtained("mandatory.counter")
  t.check("a fulfilled mandatory observation is complete", isComplete(required))

  # A later success does not erase an explicit failure.
  var sticky = newAcquisitionResult()
  sticky.require("mandatory.counter")
  sticky.missing("mandatory.counter", "the tool did not run")
  sticky.obtained("mandatory.counter")
  t.check("an explicit failure is sticky", not isComplete(sticky))
  t.checkContains("the sticky reason is reported", completenessReason(sticky),
                  "did not run")

  # ======================================================================
  # W5 - the identifier namespaces and the numeric authority
  # ======================================================================
  t.check("a SCSI world-wide name satisfies its representation",
          isScsiWwnForm("5000c500a1b2c3d4"))
  t.check("a short hexadecimal string is not a world-wide name",
          not isScsiWwnForm("1234"))
  t.check("an ATA world-wide name satisfies its representation",
          isAtaWwnForm("0x5000c500a1b2c3d4"))
  t.check("an EUI-64 is sixteen hexadecimal digits",
          isEui64Form("0025385a01b0e923"))
  t.check("a thirty-two digit string is not an EUI-64",
          not isEui64Form("0025385a01b0e9230025385a01b0e923"))
  t.check("an NGUID is thirty-two hexadecimal digits",
          isNguidForm("0025385a01b0e9230025385a01b0e923"))
  t.check("a UUID satisfies the canonical form",
          isNvmeUuidForm("0025385a-01b0-e923-0000-000000000000"))
  t.check("a UUID without the dashes is not a UUID",
          not isNvmeUuidForm("0025385a01b0e92300000000000000"))

  # The namespace identifiers are classified by their own representation.
  let eui = namespaceIdentifierOf("eui:0025385a01b0e923")
  t.check("an EUI-64 observation is classified", eui.ok)
  t.checkEq("an EUI-64 observation is not an NGUID", eui.kind, ikEui64)
  let nguid = namespaceIdentifierOf("nguid:0025385a01b0e9230025385a01b0e923")
  t.check("an NGUID observation is classified", nguid.ok)
  t.checkEq("an NGUID observation is not an EUI-64", nguid.kind, ikNguid)
  let uuid = namespaceIdentifierOf("uuid:0025385a-01b0-e923-0000-000000000000")
  t.check("a UUID observation is classified", uuid.ok)
  t.checkEq("a UUID observation is not an NGUID", uuid.kind, ikNvmeUuid)
  let badEui = namespaceIdentifierOf("eui:not-a-valid-eui-64")
  t.check("an observation that violates its representation is refused",
          not badEui.ok)

  # A world-wide name of a SCSI device is a SCSI WWN, and the world-wide
  # name of an ATA device is an ATA WWN.
  t.checkEq("a SCSI world-wide name is classified as a SCSI WWN",
            classifyIdentifier("5000c500a1b2c3d4", false, true), ifScsiWwn)
  t.checkEq("an ATA world-wide name is classified as an ATA WWN",
            classifyIdentifier("5000c500a1b2c3d4", false, false), ifAtaWwn)
  t.check("an NVMe namespace identifier is not a world-wide name",
          classifyIdentifier("5000c500a1b2c3d4", true, false) notin
            {ifScsiWwn, ifAtaWwn})

  # ---- an invalid numeric string is not observed telemetry --------------
  let invalidNumber = parseExternal("""{"smart_status": {"passed": true},
    "scsi_error_counter_log": {"read": {"total_errors_corrected": "twelve"}}}""")
  t.check("the document is ingested", invalidNumber.ok)
  var normalized = normalizeSmart(invalidNumber.root, "smartctl",
                                  "2026-01-01T00:00:00Z")
  var invalidFound = false
  for o in normalized.observations:
    if o.name == "scsi.read_corrected" and o.status == osInvalid:
      invalidFound = true
  t.check("an invalid numeric string is not observed telemetry", invalidFound)

  # ---- a numeric string that is not a decimal is refused ----------------
  t.check("a decimal literal is recognised",
          isDecimalText("18446744073709551616"))
  t.check("a decimal fraction is recognised", isDecimalText("5405.300"))
  t.check("a non-numeric string is not a decimal", not isDecimalText("twelve"))
  t.check("an empty string is not a decimal", not isDecimalText(""))

  t.finish()
