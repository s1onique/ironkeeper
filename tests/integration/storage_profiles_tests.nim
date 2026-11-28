## Integration witnesses of the protocol-specific acquisition profiles.
##
## The witnesses exercise the **compiled binary** against the synthetic
## sysfs tree and the controlled backend executables of the repository
## fixture. They exercise the production path of the acquisition: the
## scopes, their observations, their evidence and their completeness.
##
## The witnesses pin down the separation of the core SMART acquisition
## from the capability-dependent extended observations:
##
##   * a successful core acquisition survives a failing extended scope;
##   * a core-only request never runs an extended command;
##   * an extended scope that fails is partial, and never a fabricated
##     success;
##   * an unsupported capability is reported as unsupported, and never as
##     a success and never as a failure of the core acquisition;
##   * an identity contradiction inside an extended scope refuses the
##     attribution and stops the continuation;
##   * the evidence of one scope never overwrites the evidence of another
##     scope.

import std/[json, os, osproc, strutils, tables, strtabs, streams]

import testkit

type
  RunResult = object
    exitCode: int
    stdoutText: string
    stderrText: string

proc binaryPath(): string =
  let fromEnv = getEnv("IRONKEEPER_BIN")
  if fromEnv.len > 0:
    return fromEnv
  let root = currentSourcePath().parentDir().parentDir().parentDir()
  return root / "build" / "ironkeeper-testing"

proc fixtureRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir() / "tests/fixtures/storage"

proc runBinary(args: seq[string],
               env: Table[string, string] = initTable[string, string]()): RunResult =
  let target = binaryPath()
  var fullEnv = newStringTable(mode = StringTableMode.modeCaseSensitive)
  fullEnv["PATH"] = getEnv("PATH")
  for loaderVar in ["LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH"]:
    let value = getEnv(loaderVar)
    if value.len > 0:
      fullEnv[loaderVar] = value
  for key, value in env:
    fullEnv[key] = value
  let process = startProcess(target, args = args, options = {}, env = fullEnv)
  var outText = ""
  var errText = ""
  if process.outputStream != nil:
    outText = process.outputStream.readAll()
  if process.errorStream != nil:
    errText = process.errorStream.readAll()
  let code = process.waitForExit()
  process.close()
  RunResult(exitCode: code, stdoutText: outText, stderrText: errText)

proc storageEnv(extra: Table[string, string] = initTable[string, string]()): Table[string, string] =
  let root = fixtureRoot()
  result = initTable[string, string]()
  result["IRONKEEPER_SYSFS_ROOT"] = root / "sys"
  result["IRONKEEPER_DEV_ROOT"] = root / "dev"
  result["IRONKEEPER_UDEV_ROOT"] = root / "run/udev/data"
  result["IRONKEEPER_TEST_TOOL_DIR"] = root / "tools"
  for key, value in extra:
    result[key] = value

proc parseDoc(text: string): JsonNode =
  try:
    result = parseJson(text)
  except JsonParsingError:
    result = newJObject()

proc groupState(doc: JsonNode, scope: string): string =
  ## The state of one acquisition group of a document.
  if not doc.hasKey("acquisition_groups"):
    return ""
  for g in doc["acquisition_groups"]:
    if g["scope"].getStr == scope:
      return g["state"].getStr
  ""

proc groupInvoked(doc: JsonNode, scope: string): bool =
  ## True when the scope was actually invoked.
  for g in doc["acquisition_groups"]:
    if g["scope"].getStr == scope:
      return g["invoked"].getBool
  false

proc groupExit(doc: JsonNode, scope: string): int =
  for g in doc["acquisition_groups"]:
    if g["scope"].getStr == scope:
      return g["exit_status"].getInt
  -1

proc groupEvidence(doc: JsonNode, scope: string): seq[string] =
  result = @[]
  for g in doc["acquisition_groups"]:
    if g["scope"].getStr == scope and g.hasKey("evidence"):
      for e in g["evidence"]:
        result.add e.getStr

proc observationStatus(doc: JsonNode, name: string): string =
  ## The status of one observation of a document.
  for o in doc["observations"]:
    if o["name"].getStr == name:
      return o["status"].getStr
  ""

proc observationObserved(doc: JsonNode, name: string): bool =
  ## True when at least one observation of that name was observed.
  ##
  ## A name may occur more than once: the core scope and an extended
  ## scope may both report it, and only one of them may have observed it.
  for o in doc["observations"]:
    if o["name"].getStr == name and o["status"].getStr == "observed":
      return true
  false

proc observationValue(doc: JsonNode, name: string): string =
  for o in doc["observations"]:
    if o["name"].getStr == name:
      return o["value"].getStr
  ""

proc copyTree(source: string, target: string) =
  let process = startProcess("/bin/cp", args = @["-R", source, target])
  var output = ""
  if process.outputStream != nil:
    output = process.outputStream.readAll()
  let code = process.waitForExit()
  process.close()
  if code != 0:
    raise newException(IOError, "the fixture tree could not be copied: " & output)

proc runSuite*(): int =
  var t = newTestSuite("storage-profiles")
  let exe = binaryPath()
  t.check("the binary under test exists (" & exe & ")", fileExists(exe))
  if not fileExists(exe):
    return t.finish()

  let root = fixtureRoot()

  # ---- the core acquisition and the extended scopes are independent --------
  # A device whose extended acquisition fails with the status that reports
  # a failed device command. The core acquisition of the same device
  # succeeds, and it stays complete.
  var r = runBinary(@["device", "inspect", "--path", root / "dev/sdx", "--smart",
                      "--smart-extended", "--allow-wake", "--json"],
                    storageEnv())
  var doc = parseDoc(r.stdoutText)
  t.check("the observation document was produced", doc.kind == JObject)
  t.checkEq("the core scope is complete", groupState(doc, "core_smart"),
            "complete")
  t.checkEq("the failing extended scope is partial",
            groupState(doc, "extended_background"), "partial")
  t.checkEq("the failing extended scope reports the exit status of the tool",
            groupExit(doc, "extended_background"), 4)
  t.checkEq("the failing extended scope is not reported as unsupported",
            groupState(doc, "extended_sasphy"), "partial")
  t.checkEq("the collection of a failing extended scope is partial",
            doc["completeness"]["status"].getStr, "partial")
  t.check("the core observations are retained",
          observationStatus(doc, "device_reported_health") == "observed")
  t.check("the attribution of the collection is bound",
          doc["attribution"]["status"].getStr == "bound")
  t.checkEq("the process reports the incomplete collection", r.exitCode, 3)

  # ---- a core-only request runs no extended command ------------------------
  # The controlled `smartctl` records every execution. A core-only request
  # must produce exactly one invocation, and it must not ask for an
  # extended log.
  let markerDir = uniqueTempPath("ironkeeper-profile-marker")
  copyTree(root / "tools-marker", markerDir)
  var markerEnv = storageEnv()
  markerEnv["IRONKEEPER_TEST_TOOL_DIR"] = markerDir
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdb", "--smart",
                  "--allow-wake", "--json"], markerEnv)
  let marker = markerDir / "executed.marker"
  t.check("the controlled tool recorded its invocation", fileExists(marker))
  if fileExists(marker):
    let recorded = readFile(marker)
    var lines: seq[string] = @[]
    for line in recorded.splitLines():
      if line.strip().len > 0:
        lines.add line
    t.checkEq("a core-only request runs exactly one command", lines.len, 1)
    t.checkNotContains("the core command does not ask for the background log",
                       recorded, "-l background")
    t.checkNotContains("the core command does not ask for the SAS PHY log",
                       recorded, "-l sasphy")
    t.checkNotContains("the core command does not ask for the defect list",
                       recorded, "-l defects")

  # ---- the extended scopes of a device that supports them -----------------
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdb", "--smart",
                  "--smart-extended", "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("the core scope of a healthy device is complete",
            groupState(doc, "core_smart"), "complete")
  t.checkEq("the background scope is complete",
            groupState(doc, "extended_background"), "complete")
  t.checkEq("the SAS PHY scope is complete",
            groupState(doc, "extended_sasphy"), "complete")
  t.checkEq("the defect scope is complete",
            groupState(doc, "extended_defects"), "complete")
  t.checkEq("the collection of a complete acquisition is complete",
            doc["completeness"]["status"].getStr, "complete")
  t.checkEq("the process reports the complete collection", r.exitCode, 0)
  t.check("the background scan result is observed",
          observationObserved(doc, "scsi.background_scans_performed"))
  t.check("the SAS PHY counter is observed",
          observationObserved(doc, "sas.port_0.phy_0.invalid_dword_count"))

  # ---- the evidence of one scope never overwrites another scope -----------
  let coreEvidence = groupEvidence(doc, "core_smart")
  let extendedEvidence = groupEvidence(doc, "extended_background")
  t.check("the core scope owns its evidence", coreEvidence.len > 0)
  t.check("the extended scope owns its evidence", extendedEvidence.len > 0)
  for name in coreEvidence:
    t.checkNotContains("the extended scope does not overwrite the core " &
      "evidence", extendedEvidence.join(","), name)
  for name in extendedEvidence:
    t.checkNotContains("the core scope does not overwrite the extended " &
      "evidence", coreEvidence.join(","), name)

  # ---- an unsupported capability is reported as unsupported ---------------
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdw", "--smart",
                  "--smart-extended", "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("the core scope of the device is complete",
            groupState(doc, "core_smart"), "complete")
  t.checkEq("the unsupported scope is unsupported",
            groupState(doc, "extended_background"), "unsupported")
  t.checkEq("the unsupported scope is not a failure",
            groupState(doc, "extended_sasphy"), "complete")
  t.checkEq("the unsupported scope is never a fabricated success",
            observationStatus(doc, "smart.extended.background"), "unsupported")

  # ---- an identity contradiction inside an extended scope -----------------
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdz", "--smart",
                  "--smart-extended", "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("the attribution of a contradicted extended scope is refused",
            doc["attribution"]["status"].getStr, "refused")
  t.check("the contradiction is reported",
          doc["attribution"].hasKey("reason"))
  t.check("the extended scope that was not run is not invoked",
          not groupInvoked(doc, "extended_sasphy"))
  t.check("the extended scope that was not run is not complete",
          groupState(doc, "extended_sasphy") != "complete")

  # ---- an extended scope that observed nothing is not complete ------------
  # The device whose response carries no SAS PHY member: the extended
  # scope obtains no observation at all, and it does not claim a
  # complete coverage of the quantity that it requested.
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdc", "--smart",
                  "--smart-extended", "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("the core scope of the device with the failing status is complete",
            groupState(doc, "core_smart"), "complete")
  t.checkEq("an extended scope that observed nothing is partial",
            groupState(doc, "extended_sasphy"), "partial")

  # ---- the non-medium error count of the original textual output ----------
  # The device whose core response preserves the original textual output
  # reports an observed zero, and the device whose response carries no
  # count reports the count as unavailable.
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdx", "--smart",
                  "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("the non-medium error count of the original textual output is " & "observed", observationStatus(doc, "scsi.non_medium_errors"),
            "observed")
  t.checkEq("the non-medium error count is an observed zero",
            observationValue(doc, "scsi.non_medium_errors"), "0")
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdb", "--smart",
                  "--allow-wake", "--json"], storageEnv())
  doc = parseDoc(r.stdoutText)
  t.checkEq("a non-medium error count that the tool did not report is " & "unavailable", observationStatus(doc, "scsi.non_medium_errors"),
            "unavailable")

  # ---- the extended observations require the core acquisition --------------
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdb",
                  "--smart-extended", "--allow-wake", "--json"], storageEnv())
  t.checkEq("the extended observations require --smart", r.exitCode, 2)
  t.check("the refusal names the missing option",
          (r.stdoutText & r.stderrText).contains("--smart-extended requires --smart"))

  # ---- the passive inspection stays passive --------------------------------
  r = runBinary(@["device", "inspect", "--path", root / "dev/sdb", "--json"],
                storageEnv())
  t.checkEq("the passive inspection succeeds", r.exitCode, 0)
  doc = parseDoc(r.stdoutText)
  t.check("the passive inspection invokes no scope",
          not groupInvoked(doc, "core_smart"))

  t.finish()
