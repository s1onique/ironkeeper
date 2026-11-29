## Integration tests of the storage commands.
##
## The tests exercise the **compiled binary** against a synthetic sysfs
## tree and controlled backend executables. They need no root, no
## physical storage device and no access to the runner's real block
## devices.
##
## The synthetic tree is the repository-owned fixture in
## `tests/fixtures/storage/`. The controlled executables are the fixture
## scripts in `tests/fixtures/storage/tools/`.

import std/[json, os, osproc, strutils, tables, strtabs, streams]

import testkit

from ironkeeper/storage/evidence import sha256Hex

type
  RunResult = object
    exitCode: int
    stdoutText: string
    stderrText: string

const
  capacityMarkerScript* = """#!/bin/sh
echo "executed $*" >> "$(dirname "$0")/capacity.marker"
exit 0
"""
  ## The controlled `sg_readcap` that records whether the capacity
  ## command ran. The witness uses it to prove that the capacity command
  ## was **not** executed after a refused attribution.

proc binaryPath(): string =
  ## The **test-enabled** binary under test.
  ##
  ## The compiled-CLI integration tests need the controlled fixture
  ## seams, and those seams exist only in the test-enabled build. The
  ## production build is exercised separately, by the seam-isolation
  ## witness below, which proves that it ignores the very same
  ## environment variables.
  let fromEnv = getEnv("IRONKEEPER_BIN")
  if fromEnv.len > 0:
    return fromEnv
  let root = currentSourcePath().parentDir().parentDir().parentDir()
  return root / "build" / "ironkeeper-testing"

proc productionBinaryPath(): string =
  ## The production binary under test.
  let fromEnv = getEnv("IRONKEEPER_PRODUCTION_BIN")
  if fromEnv.len > 0:
    return fromEnv
  let root = currentSourcePath().parentDir().parentDir().parentDir()
  return root / "build" / "ironkeeper"

proc fixtureRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir() / "tests/fixtures/storage"

proc runBinary(args: seq[string], env: Table[string, string] = initTable[string, string](),
               exe = ""): RunResult =
  ## Execute the binary with a controlled environment.
  let target = if exe.len > 0: exe else: binaryPath()
  var fullEnv = newStringTable(mode = StringTableMode.modeCaseSensitive)
  fullEnv["PATH"] = getEnv("PATH")
  # The dynamic loader path is passed through, because the binary links
  # the PCRE runtime dynamically and the loader must find it.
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
  ## The environment that points the binary at the synthetic tree.
  let root = fixtureRoot()
  result = initTable[string, string]()
  result["IRONKEEPER_SYSFS_ROOT"] = root / "sys"
  result["IRONKEEPER_DEV_ROOT"] = root / "dev"
  result["IRONKEEPER_UDEV_ROOT"] = root / "run/udev/data"
  result["IRONKEEPER_TEST_TOOL_DIR"] = root / "tools"
  for key, value in extra:
    result[key] = value

proc parseDoc(text: string): JsonNode =
  ## Parse a machine-readable document, or fail the test loudly.
  try:
    result = parseJson(text)
  except JsonParsingError:
    result = newJObject()

proc runSuite*(): int =
  var t = newTestSuite("storage-integration")

  let exe = binaryPath()
  t.check("the binary under test exists (" & exe & ")", fileExists(exe))
  if not fileExists(exe):
    return t.finish()

  proc copyTree(source: string, target: string) =
    ## Copy a directory tree.
    ##
    ## The permissions matter: the controlled tools of the fixture are
    ## shell scripts, and a copy that loses the executable bit would not
    ## run. The copy is therefore delegated to the platform tool, which
    ## carries the permissions and the symbolic links over.
    let process = startProcess("/bin/cp", args = @["-R", source, target])
    var output = ""
    if process.outputStream != nil:
      output = process.outputStream.readAll()
    let code = process.waitForExit()
    process.close()
    if code != 0:
      raise newException(IOError,
        "the fixture tree could not be copied: " & output)

  # ---- the passive inventory ---------------------------------------------
  var r = runBinary(@["inventory", "list", "--json"], storageEnv())
  t.checkEq("the passive inventory exits successfully", r.exitCode, 0)
  var inventory = parseDoc(r.stdoutText)
  t.check("the inventory is a JSON document", inventory.kind == JObject)
  t.checkEq("the inventory declares its schema version",
            inventory["schema_version"].getInt, 1)
  t.check("the inventory is complete", inventory["complete"].getBool)
  var names: seq[string] = @[]
  for d in inventory["devices"]:
    names.add d["kernel_name"].getStr
  t.checkContains("the SAS disk is discovered", names.join(","), "sdb")
  t.checkContains("the NVMe namespace is discovered", names.join(","), "nvme0n1")
  t.checkContains("the partition is discovered", names.join(","), "sdb1")
  t.checkContains("the device mapper is discovered", names.join(","), "dm-0")

  # The passive inventory must not classify a partition as a physical disk.
  var partitionClass = ""
  var virtualClass = ""
  var mapperClass = ""
  for d in inventory["devices"]:
    if d["kernel_name"].getStr == "sdb1":
      partitionClass = d["device_class"].getStr
    if d["kernel_name"].getStr == "vda":
      virtualClass = d["device_class"].getStr
    if d["kernel_name"].getStr == "dm-0":
      mapperClass = d["device_class"].getStr
  t.checkEq("a partition is not a physical disk", partitionClass, "partition")
  t.checkEq("a virtual disk is not a physical disk", virtualClass, "virtual")
  t.checkEq("a device mapper is not a physical disk", mapperClass, "device_mapper")

  # A 4Kn device: the capacity is the sector count times 512.
  var capacity = ""
  for d in inventory["devices"]:
    if d["kernel_name"].getStr == "sdd":
      capacity = d["capacity_bytes"].getStr
  t.checkEq("a 4Kn device reports the correct byte capacity", capacity,
            "2000398934016")

  # ---- the passive discovery runs no observation tool ---------------------
  # The controlled `smartctl` records every execution in a marker file.
  # A passive command must never create it.
  # `copyTree` requires a destination that does not exist, so the path is
  # reserved without being created.
  let markerDir = uniqueTempPath("ironkeeper-passive-marker")
  copyTree(fixtureRoot() / "tools-marker", markerDir)
  let marker = markerDir / "executed.marker"
  var markerEnv = storageEnv()
  markerEnv["IRONKEEPER_TEST_TOOL_DIR"] = markerDir
  r = runBinary(@["inventory", "list", "--json"], markerEnv)
  t.checkEq("the passive inventory succeeds", r.exitCode, 0)
  t.check("the passive inventory runs no observation tool", not fileExists(marker))

  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--json"],
                markerEnv)
  t.checkEq("the passive inspection succeeds", r.exitCode, 0)
  t.check("the passive inspection runs no observation tool",
          not fileExists(marker))

  # ---- the passive ownership inspection ------------------------------------
  #
  # The ownership fixture is a synthetic host: one SAS disk with a
  # partition, a logical volume on the partition, a mounted filesystem on
  # the logical volume and an active swap area on the partition.
  let ownershipRoot = fixtureRoot() / "ownership"
  var ownershipEnv = initTable[string, string]()
  ownershipEnv["IRONKEEPER_SYSFS_ROOT"] = ownershipRoot / "sys"
  ownershipEnv["IRONKEEPER_DEV_ROOT"] = ownershipRoot / "dev"
  ownershipEnv["IRONKEEPER_UDEV_ROOT"] = ownershipRoot / "run/udev/data"
  ownershipEnv["IRONKEEPER_PROC_ROOT"] = ownershipRoot / "proc"

  r = runBinary(@["device", "ownership", "--wwn", "5000c500a1b2c3d4", "--json"],
                ownershipEnv)
  t.checkEq("the ownership command succeeds", r.exitCode, 0)
  var ownership = parseDoc(r.stdoutText)
  t.check("the ownership document is a JSON document", ownership.kind == JObject)
  t.checkEq("the ownership document declares its schema version",
            ownership["schema_version"].getInt, 1)
  t.checkEq("the ownership subject is the selected device",
            ownership["subject"].getStr, "8:16")
  var claims = ""
  for e in ownership["evidence"]:
    claims.add e["claim"].getStr & " | "
  t.checkContains("the ownership evidence names the logical volume", claims, "dm-0")
  t.checkContains("the ownership evidence names the mounted filesystem", claims,
                  "mounted from")
  t.checkContains("the ownership evidence names the swap area", claims, "swap")

  r = runBinary(@["device", "preflight", "--wwn", "5000c500a1b2c3d4",
                  "--operation", "surface_read", "--json"], ownershipEnv)
  t.checkEq("the preflight command succeeds", r.exitCode, 0)
  var preflight = parseDoc(r.stdoutText)
  t.checkEq("the preflight of an owned device is denied",
            preflight["decision"].getStr, "denied")
  t.checkEq("the preflight grants no execution authority",
            preflight["execution_authority"].getStr, "not_granted")
  t.check("the preflight carries the policy version",
          preflight["policy_version"].getStr.len > 0)

  # A passive preflight of an intrusive operation is legitimately
  # indeterminate when the residual metadata has not been probed.
  r = runBinary(@["device", "preflight", "--wwn", "5000c500a1b2c3d4",
                  "--operation", "metadata_probe", "--json"], ownershipEnv)
  t.checkEq("the metadata probe preflight succeeds", r.exitCode, 0)
  preflight = parseDoc(r.stdoutText)
  # The metadata probe of a device that carries a positive ownership
  # blocker is **indeterminate**: the blocker is reported, and the
  # decision is never `eligible`.
  t.check("the metadata probe preflight of an owned device is not eligible",
          preflight["decision"].getStr != "eligible")

  # An unknown operation is refused.
  r = runBinary(@["device", "preflight", "--wwn", "5000c500a1b2c3d4",
                  "--operation", "erase", "--json"], ownershipEnv)
  t.check("an unknown operation is refused", r.exitCode != 0)

  # ---- the required provider coverage --------------------------------------
  #
  # The completeness of the ownership evidence is derived from the
  # required provider set. A missing swap inventory is an **unavailable**
  # provider, and it never becomes complete coverage.
  let swapVariantRoot = uniqueTempDir("ironkeeper-swap-variant")
  copyTree(fixtureRoot() / "ownership", swapVariantRoot / "noswaps")
  removeFile(swapVariantRoot / "noswaps/proc/swaps")
  var noSwapEnv = initTable[string, string]()
  noSwapEnv["IRONKEEPER_SYSFS_ROOT"] = swapVariantRoot / "noswaps/sys"
  noSwapEnv["IRONKEEPER_DEV_ROOT"] = swapVariantRoot / "noswaps/dev"
  noSwapEnv["IRONKEEPER_UDEV_ROOT"] = swapVariantRoot / "noswaps/run/udev/data"
  noSwapEnv["IRONKEEPER_PROC_ROOT"] = swapVariantRoot / "noswaps/proc"
  r = runBinary(@["device", "ownership", "--wwn", "5000c500a1b2c3d4", "--json"],
                noSwapEnv)
  t.checkEq("the ownership command succeeds without a swap inventory",
            r.exitCode, 0)
  ownership = parseDoc(r.stdoutText)
  t.check("a missing swap inventory is not complete coverage",
          not ownership["complete"].getBool)
  var swapProviderStatus = ""
  for p in ownership["providers"]:
    if p["name"].getStr == "swap":
      swapProviderStatus = p["status"].getStr
  t.checkEq("the missing swap inventory is an unavailable provider",
            swapProviderStatus, "unavailable")

  # A malformed swap inventory stays incomplete.
  copyTree(fixtureRoot() / "ownership", swapVariantRoot / "malformed")
  writeFile(swapVariantRoot / "malformed/proc/swaps",
            "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n" &
            "not a swap record\n")
  var malformedSwapEnv = initTable[string, string]()
  malformedSwapEnv["IRONKEEPER_SYSFS_ROOT"] = swapVariantRoot / "malformed/sys"
  malformedSwapEnv["IRONKEEPER_DEV_ROOT"] = swapVariantRoot / "malformed/dev"
  malformedSwapEnv["IRONKEEPER_UDEV_ROOT"] =
    swapVariantRoot / "malformed/run/udev/data"
  malformedSwapEnv["IRONKEEPER_PROC_ROOT"] = swapVariantRoot / "malformed/proc"
  r = runBinary(@["device", "ownership", "--wwn", "5000c500a1b2c3d4", "--json"],
                malformedSwapEnv)
  ownership = parseDoc(r.stdoutText)
  t.check("a malformed swap inventory is not complete coverage",
          not ownership["complete"].getBool)
  swapProviderStatus = ""
  for p in ownership["providers"]:
    if p["name"].getStr == "swap":
      swapProviderStatus = p["status"].getStr
  t.checkEq("the malformed swap inventory is a partial provider",
            swapProviderStatus, "partial")

  # A missing required provider prevents the intrusive eligibility: the
  # residual-metadata providers and the raw-consumer provider are not
  # implemented in this build, so the intrusive preflight is
  # indeterminate and names the missing provider.
  r = runBinary(@["device", "preflight", "--wwn", "5000c500a1b2c3d4",
                  "--operation", "smart_short_self_test", "--json"], ownershipEnv)
  t.checkEq("the intrusive preflight succeeds", r.exitCode, 0)
  preflight = parseDoc(r.stdoutText)
  t.check("the intrusive preflight is not eligible",
          preflight["decision"].getStr != "eligible")
  # The obligation is **named** and its status is `not_reported`: the
  # manifest is closed, so a consumer of the document sees the obligation
  # that this build did not cover instead of discovering its absence. It is
  # never reported as covered.
  var residualStatus = ""
  var residualMentions = 0
  for p in preflight["providers"]:
    if p["name"].getStr == "residual_signature":
      residualStatus = p["status"].getStr
      inc residualMentions
  t.checkEq("the intrusive manifest names the residual-metadata obligation",
            residualMentions, 1)
  t.checkEq("the unimplemented residual-metadata obligation is not reported",
            residualStatus, "not_reported")
  var coveredResidual = false
  for p in preflight["providers"]:
    if p["name"].getStr == "residual_signature" and
        p["status"].getStr == "complete":
      coveredResidual = true
  t.check("the absent residual-metadata provider is not claimed as covered",
          not coveredResidual)
  # The **active** ZFS membership is a different obligation and this build
  # does observe it, so it is reported rather than left not reported. The two
  # are never conflated: an observed ZFS state says nothing about a residual
  # label, and an unobserved residual label stays open however completely the
  # active membership was observed.
  var zfsStatus = ""
  for p in preflight["providers"]:
    if p["name"].getStr == "zfs_active_membership":
      zfsStatus = p["status"].getStr
  t.check("the active ZFS membership is reported, not left unreported",
          zfsStatus != "" and zfsStatus != "not_reported")
  t.check("the intrusive preflight is still refused with an open residual " &
          "obligation", preflight["decision"].getStr != "eligible")

  # ---- the transport filter ----------------------------------------------
  r = runBinary(@["inventory", "list", "--transport", "nvme", "--json"],
                storageEnv())
  inventory = parseDoc(r.stdoutText)
  var onlyNvme = true
  for d in inventory["devices"]:
    if d["transport"].getStr != "nvme":
      onlyNvme = false
  t.check("the transport filter keeps only the requested transport", onlyNvme)

  # ---- the missing discovery root ----------------------------------------
  var missingEnv = storageEnv()
  missingEnv["IRONKEEPER_SYSFS_ROOT"] = fixtureRoot() / "absent"
  r = runBinary(@["inventory", "list", "--json"], missingEnv)
  inventory = parseDoc(r.stdoutText)
  t.check("a missing discovery root is not a successful inventory",
          not inventory["complete"].getBool)
  t.check("a missing discovery root reports a finding",
          inventory["findings"].len > 0)

  # ---- the active inspection requires an explicit intent ------------------
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--smart"],
                storageEnv())
  t.checkEq("an active inspection without --allow-wake is refused", r.exitCode, 2)
  t.checkNotContains("the refusal does not run a tool", r.stdoutText, "observations")

  # ---- the passive inspection of an explicitly selected device ------------
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--json"],
                storageEnv())
  t.checkEq("the passive inspection exits successfully", r.exitCode, 0)
  var doc = parseDoc(r.stdoutText)
  t.checkEq("the passive inspection names the device",
            doc["device"]["kernel_name"].getStr, "sdb")
  t.check("the passive inspection produces no observations",
          doc["observations"].len == 0)

  # ---- the active inspection ---------------------------------------------
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--smart",
                  "--capacity", "--allow-wake", "--json"], storageEnv())
  t.checkEq("the active inspection exits successfully", r.exitCode, 0)
  doc = parseDoc(r.stdoutText)
  var names2: seq[string] = @[]
  var values: Table[string, string] = initTable[string, string]()
  for o in doc["observations"]:
    names2.add o["name"].getStr
    if o.hasKey("value"):
      values[o["name"].getStr] = o["value"].getStr
  t.checkContains("the SMART observations are present", names2.join(","),
                  "scsi.grown_defect_count")
  t.checkContains("the capacity observations are present", names2.join(","),
                  "capacity.total_bytes")
  t.checkEq("the capacity is computed exactly", values["capacity.total_bytes"],
            "900185481216")
  t.checkEq("the health status is reported as the device reported it",
            values["device_reported_health"], "pass")
  t.check("the document carries no verdict", not doc.hasKey("verdict"))
  t.check("the document carries no assessment", not doc.hasKey("assessment"))
  t.checkNotContains("the document does not claim PASS", r.stdoutText, "\"PASS\"")

  # ---- a device that reports a failing condition --------------------------
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d5", "--smart",
                  "--allow-wake", "--json"], storageEnv())
  t.checkEq("a failing device is not a CLI failure", r.exitCode, 0)
  doc = parseDoc(r.stdoutText)
  var failValues: Table[string, string] = initTable[string, string]()
  for o in doc["observations"]:
    if o.hasKey("value"):
      failValues[o["name"].getStr] = o["value"].getStr
  t.checkEq("the failing status is preserved", failValues["device_reported_health"],
            "fail")
  t.checkEq("the failing exit bit is decoded",
            failValues["smartctl.exit.device_reported_failing"], "true")
  t.checkEq("the grown defect count is preserved",
            failValues["scsi.grown_defect_count"], "17")

  # ---- the NVMe counters beyond 64 bits ----------------------------------
  r = runBinary(@["device", "inspect", "--path",
                  fixtureRoot() / "dev/nvme0n1", "--smart", "--allow-wake",
                  "--json"], storageEnv())
  t.checkEq("the NVMe inspection exits successfully", r.exitCode, 0)
  doc = parseDoc(r.stdoutText)
  var nvmeValues: Table[string, string] = initTable[string, string]()
  for o in doc["observations"]:
    if o.hasKey("value"):
      nvmeValues[o["name"].getStr] = o["value"].getStr
  t.checkEq("a counter beyond 64 bits keeps every digit",
            nvmeValues["nvme.data_units_read"], "18446744073709551616")

  # ---- an ambiguous selector is refused -----------------------------------
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--smart",
                  "--allow-wake", "--json"], storageEnv())
  t.checkEq("an unambiguous selector is accepted", r.exitCode, 0)

  # ---- the ownership evidence bundle --------------------------------------
  # An ownership command publishes the evidence of the collection pass that
  # produced it, not a copy of a structure a caller happened to hold. The
  # manifest is validated by the production bundle boundary, every digest is
  # re-checked against the preserved bytes, and the identity of the pass is
  # preserved alongside the records it binds.
  let ownershipEvidence = uniqueTempDir("ironkeeper-ownership-evidence")
  r = runBinary(@["device", "ownership", "--wwn", "5000c500a1b2c3d4",
                  "--evidence-dir", ownershipEvidence, "--json"], ownershipEnv)
  t.checkEq("the ownership evidence export exits successfully", r.exitCode, 0)
  var ownershipBundles: seq[string] = @[]
  for kind, path in walkDir(ownershipEvidence):
    if kind == pcDir:
      ownershipBundles.add path
  t.checkEq("the ownership export creates exactly one bundle",
            ownershipBundles.len, 1)
  if ownershipBundles.len == 1:
    let bundle = ownershipBundles[0]
    for name in ["manifest.json", "ownership.json", "ownership-evidence.json",
                 "collection-identity.json"]:
      t.check("the ownership bundle contains " & name, fileExists(bundle / name))
    var ownershipManifest = parseDoc(readFile(bundle / "manifest.json"))
    t.checkEq("the ownership manifest declares its schema version",
              ownershipManifest["schema_version"].getInt, 1)
    t.check("the ownership manifest lists the artefacts",
            ownershipManifest["artifacts"].len >= 3)
    var ownershipDigestsOk = true
    for a in ownershipManifest["artifacts"]:
      if a["sha256"].getStr != sha256Hex(readFile(bundle / a["name"].getStr)):
        ownershipDigestsOk = false
    t.check("every ownership manifest digest matches the preserved bytes",
            ownershipDigestsOk)
    let passIdentity = parseDoc(readFile(bundle / "collection-identity.json"))
    let passSubject = passIdentity["subject"].getStr
    var preserved = parseDoc(readFile(bundle / "ownership-evidence.json"))
    t.check("the bundle preserves the evidence records of the pass",
            preserved.len > 0)
    var recordsMatch = true
    for record in preserved:
      if record["subject"].getStr.len == 0 or
          record["subject"].getStr != passSubject:
        recordsMatch = false
    t.check("every preserved record is bound to one selected subject",
            recordsMatch)
    t.check("the identity of the pass is preserved", passIdentity["ordinal"].getInt > 0)
    t.check("the identity names the subject the pass was run for",
            passSubject.len > 0)
    t.check("the identity binds the digest of the content it produced",
            passIdentity["digest"].getStr.len == 64)
    let published = parseDoc(r.stdoutText)
    let preservedDocument = parseDoc(readFile(bundle / "ownership.json"))
    t.check("the bundle preserves the document the command published",
            preservedDocument == published)

  # ---- the preflight evidence bundle --------------------------------------
  # A preflight that denies still publishes the evidence behind the denial,
  # and the published evidence says the same thing the command said: an
  # evidence export never turns a denial into a grant.
  let preflightEvidence = uniqueTempDir("ironkeeper-preflight-evidence")
  r = runBinary(@["device", "preflight", "--wwn", "5000c500a1b2c3d4",
                  "--operation", "surface_read", "--evidence-dir",
                  preflightEvidence, "--json"], ownershipEnv)
  t.checkEq("the preflight evidence export exits successfully", r.exitCode, 0)
  var preflightBundles: seq[string] = @[]
  for kind, path in walkDir(preflightEvidence):
    if kind == pcDir:
      preflightBundles.add path
  t.checkEq("the preflight export creates exactly one bundle",
            preflightBundles.len, 1)
  if preflightBundles.len == 1:
    let bundle = preflightBundles[0]
    for name in ["manifest.json", "preflight.json", "ownership-evidence.json",
                 "collection-identity.json"]:
      t.check("the preflight bundle contains " & name, fileExists(bundle / name))
    let preflightManifest = parseDoc(readFile(bundle / "manifest.json"))
    var preflightDigestsOk = true
    for a in preflightManifest["artifacts"]:
      if a["sha256"].getStr != sha256Hex(readFile(bundle / a["name"].getStr)):
        preflightDigestsOk = false
    t.check("every preflight manifest digest matches the preserved bytes",
            preflightDigestsOk)
    let preservedPreflight = parseDoc(readFile(bundle / "preflight.json"))
    t.checkEq("the preserved preflight still denies",
              preservedPreflight["decision"].getStr, "denied")
    t.checkEq("the preserved preflight grants no execution authority",
              preservedPreflight["execution_authority"].getStr, "not_granted")

  # ---- the evidence bundle ------------------------------------------------
  let evidenceParent = uniqueTempDir("ironkeeper-evidence-tests")
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--smart",
                  "--capacity", "--allow-wake", "--evidence-dir", evidenceParent,
                  "--json"], storageEnv())
  t.checkEq("the evidence export exits successfully", r.exitCode, 0)
  var bundles: seq[string] = @[]
  for kind, path in walkDir(evidenceParent):
    if kind == pcDir:
      bundles.add path
  t.checkEq("exactly one bundle directory is created", bundles.len, 1)
  if bundles.len == 1:
    for name in ["manifest.json", "observation.json", "smartctl.stdout",
                 "smartctl.stderr", "capacity.stdout", "capacity.stderr"]:
      t.check("the bundle contains " & name, fileExists(bundles[0] / name))
    var manifest = parseDoc(readFile(bundles[0] / "manifest.json"))
    t.checkEq("the manifest declares its schema version",
              manifest["schema_version"].getInt, 1)
    t.check("the manifest lists the artefacts", manifest["artifacts"].len > 0)
    # The manifest carries the authoritative completeness, and the
    # stored observation document agrees with it semantically.
    t.checkEq("the manifest carries the completeness",
              manifest["completeness"]["status"].getStr, "complete")
    var stored = parseDoc(readFile(bundles[0] / "observation.json"))
    t.checkEq("the stored document carries the same completeness",
              stored["completeness"]["status"].getStr,
              manifest["completeness"]["status"].getStr)
    t.checkEq("the stored document carries the same attribution",
              stored["attribution"]["status"].getStr,
              manifest["attribution"]["status"].getStr)
    var digestsOk = true
    for a in manifest["artifacts"]:
      let name = a["name"].getStr
      let expected = a["sha256"].getStr
      let actual = sha256Hex(readFile(bundles[0] / name))
      if expected != actual:
        digestsOk = false
    t.check("every manifest digest matches the preserved bytes", digestsOk)

  # A caller-owned file in the parent directory is never overwritten.
  let callerFile = evidenceParent / "caller-owned.txt"
  writeFile(callerFile, "caller data")
  r = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4", "--smart",
                  "--allow-wake", "--evidence-dir", evidenceParent, "--json"],
                storageEnv())
  t.checkEq("the second evidence export exits successfully", r.exitCode, 0)
  t.checkEq("the caller-owned file is preserved", readFile(callerFile), "caller data")

  # ---- the attribution witnesses -----------------------------------------
  # The witnesses need a **mutable** copy of the synthetic tree: the
  # controlled tool removes or replaces the synthetic device while it
  # runs. The copy is therefore made per witness, and the repository
  # fixture is never modified.
  proc mutableFixture(): string =
    ## A fresh copy of the synthetic fixture tree.
    ## The copy is reserved under a name that belongs to this process
    ## alone, so that a concurrent run cannot delete it.
    let target = uniqueTempPath("ironkeeper-mutable-fixture")
    copyTree(fixtureRoot(), target)
    target

  proc mutableEnv(root: string): Table[string, string] =
    ## The environment that points the binary at a copied fixture tree.
    result = initTable[string, string]()
    result["IRONKEEPER_SYSFS_ROOT"] = root / "sys"
    result["IRONKEEPER_DEV_ROOT"] = root / "dev"
    result["IRONKEEPER_UDEV_ROOT"] = root / "run/udev/data"
    result["IRONKEEPER_TEST_TOOL_DIR"] = root / "tools"

  # A device that disappears while the tool runs refuses the attribution.
  var mutableRoot = mutableFixture()
  var witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d6",
                            "--smart", "--allow-wake", "--json"],
                           mutableEnv(mutableRoot))
  t.checkEq("a disappearing device is not a CLI success", witness.exitCode, 3)
  var witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a disappearing device refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")
  t.checkEq("a disappearing device does not claim complete evidence",
            witnessDoc["completeness"]["status"].getStr, "partial")

  # A device that is replaced while the tool runs refuses the
  # attribution, even though the kernel name, the device numbers and the
  # world-wide name stay the same.
  mutableRoot = mutableFixture()
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d7",
                         "--smart", "--allow-wake", "--json"],
                      mutableEnv(mutableRoot))
  t.checkEq("a replaced device is not a CLI success", witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a replaced device refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")

  # A rediscovery that does not complete cannot establish an unchanged
  # identity, so the attribution is refused.
  mutableRoot = mutableFixture()
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d8",
                         "--smart", "--allow-wake", "--json"],
                      mutableEnv(mutableRoot))
  t.checkEq("a failed rediscovery is not a CLI success", witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a failed rediscovery refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")

  # A SMART response that reports a different persistent identifier
  # produces unbound evidence. The device is the **SAS** disk whose
  # logical unit identifier the tool contradicts.
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d9",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a contradicting tool identity is not a CLI success",
            witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a contradicting tool identity refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")

  # The **serial** contradiction has the same continuation effect: the
  # capacity command must never run after a refused attribution.
  mutableRoot = mutableFixture()
  let serialMarker = mutableRoot / "tools/capacity.marker"
  writeFile(mutableRoot / "tools/sg_readcap", capacityMarkerScript)
  setFilePermissions(mutableRoot / "tools/sg_readcap",
                     {fpUserRead, fpUserWrite, fpUserExec})
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d9",
                        "--smart", "--capacity", "--allow-wake", "--json"],
                       mutableEnv(mutableRoot))
  t.checkEq("a contradicting serial is not a CLI success", witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a contradicting serial refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")
  t.checkEq("a contradicting serial makes the collection incomplete",
            witnessDoc["completeness"]["status"].getStr, "partial")
  t.check("the capacity command never executed after a serial contradiction",
          not fileExists(serialMarker))

  # ---- the single continuation authority -------------------------------
  # The SMART response of this device reports the **expected serial
  # number** and a **contradictory persistent identifier**. The serial
  # agreement must not rescue the contradiction, and the capacity command
  # must never run: the collection was already refused.
  #
  # The witness needs a mutable copy of the synthetic tree, because the
  # capacity tool is replaced by a marker that records whether it ran.
  mutableRoot = mutableFixture()
  let capacityMarker = mutableRoot / "tools/capacity.marker"
  writeFile(mutableRoot / "tools/sg_readcap", capacityMarkerScript)
  setFilePermissions(mutableRoot / "tools/sg_readcap",
                     {fpUserRead, fpUserWrite, fpUserExec})
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d9",
                        "--smart", "--capacity", "--allow-wake", "--json"],
                       mutableEnv(mutableRoot))
  t.checkEq("a contradictory persistent identifier is not a CLI success",
            witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a contradictory persistent identifier refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")
  t.checkEq("a contradictory persistent identifier makes the collection incomplete",
            witnessDoc["completeness"]["status"].getStr, "partial")
  t.check("the capacity command never executed",
          not fileExists(capacityMarker))
  t.check("the observations are retained as unbound evidence",
          witnessDoc["observations"].len > 0)

  # The raw SMART output is preserved in the evidence bundle, and the
  # bundle carries the refused attribution and the incomplete collection.
  let contradictionEvidence = uniqueTempDir("ironkeeper-contradiction-evidence")
  mutableRoot = mutableFixture()
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d9",
                        "--smart", "--capacity", "--allow-wake",
                        "--evidence-dir", contradictionEvidence, "--json"],
                       mutableEnv(mutableRoot))
  t.checkEq("the contradictory evidence export is not a CLI success",
            witness.exitCode, 3)
  var contradictionBundles: seq[string] = @[]
  for kind, path in walkDir(contradictionEvidence):
    if kind == pcDir:
      contradictionBundles.add path
  t.checkEq("the contradictory export creates one bundle",
            contradictionBundles.len, 1)
  if contradictionBundles.len == 1:
    t.check("the raw SMART output is retained",
            fileExists(contradictionBundles[0] / "smartctl.stdout"))
    t.checkContains("the retained raw output carries the contradiction",
                    readFile(contradictionBundles[0] / "smartctl.stdout"),
                    "0x5000c500ffffffff")
    var contradictionManifest =
      parseDoc(readFile(contradictionBundles[0] / "manifest.json"))
    t.checkEq("the manifest refuses the attribution",
              contradictionManifest["attribution"]["status"].getStr, "refused")
    t.checkEq("the manifest reports the incomplete collection",
              contradictionManifest["completeness"]["status"].getStr, "partial")

  # A stable identity remains attributable, and the acquisition is
  # complete.
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a stable identity is a CLI success", witness.exitCode, 0)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a stable identity stays bound",
            witnessDoc["attribution"]["status"].getStr, "bound")
  t.checkEq("a stable identity yields a complete acquisition",
            witnessDoc["completeness"]["status"].getStr, "complete")


  # ======================================================================
  # The actual identity wire formats
  # ======================================================================
  #
  # The witnesses use the shapes that `smartctl` actually produces: the
  # string member `logical_unit_id` for a SCSI device and the **object**
  # `wwn` with the members `naa`, `oui` and `id` for an ATA device.

  # ---- a SAS device whose logical unit identifier agrees ---------------
  var sas = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a matching SAS logical unit identifier is a CLI success",
            sas.exitCode, 0)
  var sasDoc = parseDoc(sas.stdoutText)
  t.checkEq("a matching SAS logical unit identifier stays bound",
            sasDoc["attribution"]["status"].getStr, "bound")
  t.checkEq("a matching SAS logical unit identifier is complete",
            sasDoc["completeness"]["status"].getStr, "complete")

  # ---- an ATA device whose world-wide name agrees -----------------------
  var ata = runBinary(@["device", "inspect", "--wwn", "500c5000a1b2c3d4",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a matching ATA world-wide name is a CLI success", ata.exitCode, 0)
  var ataDoc = parseDoc(ata.stdoutText)
  t.checkEq("a matching ATA world-wide name stays bound",
            ataDoc["attribution"]["status"].getStr, "bound")
  t.checkEq("a matching ATA world-wide name is complete",
            ataDoc["completeness"]["status"].getStr, "complete")

  # ---- an ATA device whose world-wide name contradicts ------------------
  # The serial number agrees and the persistent identifier disagrees. The
  # serial agreement must not rescue the contradiction, the attribution is
  # refused, the acquisition is incomplete, and the capacity command is
  # never executed.
  mutableRoot = mutableFixture()
  let ataMarker = mutableRoot / "tools/capacity.marker"
  writeFile(mutableRoot / "tools/sg_readcap", capacityMarkerScript)
  setFilePermissions(mutableRoot / "tools/sg_readcap",
                     {fpUserRead, fpUserWrite, fpUserExec})
  witness = runBinary(@["device", "inspect", "--wwn", "500c5000a1b2c3d5",
                        "--smart", "--capacity", "--allow-wake", "--json"],
                       mutableEnv(mutableRoot))
  t.checkEq("a contradicting ATA world-wide name is not a CLI success",
            witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a contradicting ATA world-wide name refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")
  t.checkEq("a contradicting ATA world-wide name makes the collection incomplete",
            witnessDoc["completeness"]["status"].getStr, "partial")
  t.check("the capacity command never executed after an ATA contradiction",
          not fileExists(ataMarker))
  t.check("the observations are retained as unbound evidence",
          witnessDoc["observations"].len > 0)

  # ---- an ATA device whose world-wide name is malformed -----------------
  witness = runBinary(@["device", "inspect", "--wwn", "500c5000a1b2c3d6",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a malformed ATA world-wide name is not a CLI success",
            witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("a malformed ATA world-wide name refuses the attribution",
            witnessDoc["attribution"]["status"].getStr, "refused")

  # ---- an ATA device whose world-wide name is unavailable ---------------
  witness = runBinary(@["device", "inspect", "--wwn", "500c5000a1b2c3d7",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("an unavailable ATA world-wide name is a CLI success",
            witness.exitCode, 0)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("an unavailable ATA world-wide name does not refuse the attribution",
            witnessDoc["attribution"]["status"].getStr, "bound")

  # ---- a SCSI device whose logical unit identifier contradicts ---------
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3e2",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a contradicting SAS logical unit identifier is not a CLI success",
            witness.exitCode, 3)

  # ---- a SCSI device whose logical unit identifier is malformed ---------
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3e4",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a malformed SAS logical unit identifier is not a CLI success",
            witness.exitCode, 3)

  # ---- a SCSI device whose logical unit identifier is unavailable -------
  witness = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3e5",
                        "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("an unavailable SAS logical unit identifier is a CLI success",
            witness.exitCode, 0)

  # ======================================================================
  # The separation of health and acquisition
  # ======================================================================

  # A complete response whose exit status reports only the health of the
  # device: the acquisition is complete.
  var healthOnly = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3e0",
                               "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a health-only status is a CLI success", healthOnly.exitCode, 0)
  var healthDoc = parseDoc(healthOnly.stdoutText)
  t.checkEq("a health-only status keeps the acquisition complete",
            healthDoc["completeness"]["status"].getStr, "complete")

  # A response whose status mixes a health bit with an acquisition bit:
  # the acquisition is incomplete.
  var mixed = runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3e3",
                          "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("a mixed health and acquisition failure is not a CLI success",
            mixed.exitCode, 3)
  var mixedDoc = parseDoc(mixed.stdoutText)
  t.checkEq("a mixed health and acquisition failure is incomplete",
            mixedDoc["completeness"]["status"].getStr, "partial")

  # A response whose mandatory telemetry is missing, despite a health-only
  # status: the health-only status never manufactures a completeness.
  var missingTelemetry = runBinary(@["device", "inspect", "--wwn",
                                     "5000c500a1b2c3e2", "--smart",
                                     "--allow-wake", "--json"], storageEnv())
  t.checkEq("a health-only status without the mandatory telemetry is not a CLI success",
            missingTelemetry.exitCode, 3)
  var missingDoc = parseDoc(missingTelemetry.stdoutText)
  t.checkEq("a health-only status without the mandatory telemetry is incomplete",
            missingDoc["completeness"]["status"].getStr, "partial")

  # ======================================================================
  # The protocol-specific unit serial discovery
  # ======================================================================
  #
  # The synthetic unit `sdz` is the synthetic equivalent of the live
  # counterexample of the operator: the generic udev identifier of the
  # unit carries the world-wide name of the unit, and the unit serial is
  # the serial of the unit. The witnesses below read the **inventory**
  # that the shipped binary produces, so they exercise the discovery of
  # the binary and not a device record that the test injected.
  r = runBinary(@["inventory", "list", "--json"], storageEnv())
  inventory = parseDoc(r.stdoutText)
  var unitSerial = ""
  var unitWwn = ""
  var unitClass = ""
  var unitWithoutSerial = 0
  for d in inventory["devices"]:
    if d["kernel_name"].getStr == "sdz":
      unitSerial = d["serial"].getStr
      unitWwn = d["wwn"].getStr
      unitClass = d["device_class"].getStr
    if d["kernel_name"].getStr == "sdx" or d["kernel_name"].getStr == "sdw":
      if not d.hasKey("serial"):
        inc unitWithoutSerial
  t.checkEq("the unit serial of the SAS unit is the unit serial",
            unitSerial, "SYNTH001")
  t.checkEq("the world-wide name of the SAS unit is preserved",
            unitWwn, "naa.5000c50000000001")
  t.checkEq("the SAS unit is a physical disk candidate", unitClass, "physical")
  t.checkEq("a unit without a genuine serial reports no serial",
            unitWithoutSerial, 2)

  # The inspection of the unit: the SMART response carries the unit
  # serial and the world-wide name of the unit, and the attribution
  # stays bound.
  witness = runBinary(@["device", "inspect", "--wwn", "5000c50000000001",
                         "--smart", "--allow-wake", "--json"], storageEnv())
  t.checkEq("the unit serial keeps the attribution bound", witness.exitCode, 0)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("the unit serial keeps the attribution bound",
            witnessDoc["attribution"]["status"].getStr, "bound")
  t.checkEq("the unit serial yields a complete acquisition",
            witnessDoc["completeness"]["status"].getStr, "complete")

  # An accepted identity is followed by the capacity command.
  mutableRoot = mutableFixture()
  let acceptedMarker = mutableRoot / "tools/capacity.marker"
  writeFile(mutableRoot / "tools/sg_readcap", capacityMarkerScript)
  setFilePermissions(mutableRoot / "tools/sg_readcap",
                     {fpUserRead, fpUserWrite, fpUserExec})
  witness = runBinary(@["device", "inspect", "--wwn", "5000c50000000001",
                         "--smart", "--capacity", "--allow-wake", "--json"],
                       mutableEnv(mutableRoot))
  t.check("the capacity command executes after an accepted identity",
          fileExists(acceptedMarker))

  # A unit whose two genuine serial sources disagree is never selected,
  # and no observation is taken of it.
  witness = runBinary(@["device", "inspect", "--wwn", "5000c50000000002",
                         "--smart", "--capacity", "--allow-wake", "--json"],
                       storageEnv())
  t.checkEq("a contradicted unit identity is not a CLI success",
            witness.exitCode, 3)
  t.checkContains("the contradicted identity is reported", witness.stdoutText,
                  "is ambiguous")
  t.checkNotContains("no observation is taken of a contradicted identity",
                     witness.stdoutText, "observations")

  # A unit that cannot be opened: the status of the **process** decides,
  # and the status that the documents claim does not override it.
  witness = runBinary(@["device", "inspect", "--wwn", "5000c50000000005",
                         "--smart", "--capacity", "--allow-wake", "--json"],
                       storageEnv())
  t.checkEq("a unit that cannot be opened is not a CLI success",
            witness.exitCode, 3)
  witnessDoc = parseDoc(witness.stdoutText)
  t.checkEq("the acquisition of a unit that cannot be opened is partial",
            witnessDoc["completeness"]["status"].getStr, "partial")
  t.checkContains("the status of the SMART process is authoritative",
                  witness.stdoutText, "exited with status 2")
  t.checkContains("the status of the capacity process is authoritative",
                  witness.stdoutText, "exited with status 56")
  t.checkContains("the claimed status does not override the process status",
                  witness.stdoutText, "contradicts the exit status of the process")

  # ---- the production build has no test seams ----------------------------
  # The marker executable records every execution. It is supplied to the
  # **production** binary through the very environment variable that the
  # test-enabled build honours. The marker must never run.
  let production = productionBinaryPath()
  t.check("the production binary exists (" & production & ")",
          fileExists(production))
  if fileExists(production):
    let prodMarkerDir = uniqueTempPath("ironkeeper-production-marker")
    copyTree(fixtureRoot() / "tools-marker", prodMarkerDir)
    let prodMarker = prodMarkerDir / "executed.marker"
    var prodEnv = initTable[string, string]()
    prodEnv["IRONKEEPER_TEST_TOOL_DIR"] = prodMarkerDir
    prodEnv["IRONKEEPER_SYSFS_ROOT"] = fixtureRoot() / "sys"
    prodEnv["IRONKEEPER_DEV_ROOT"] = fixtureRoot() / "dev"
    prodEnv["IRONKEEPER_UDEV_ROOT"] = fixtureRoot() / "run/udev/data"
    var prodResult = runBinary(@["device", "inspect", "--wwn",
                                "5000c500a1b2c3d4", "--smart", "--allow-wake",
                                "--json"], prodEnv, production)
    t.check("the production binary does not execute the marker",
            not fileExists(prodMarker))
    # The discriminator is the **path** of the synthetic discovery root.
    # A production binary that read the synthetic tree would report it in
    # the `sysfs_path` of the device. The assertion therefore does not
    # depend on the devices of the machine that runs the suite.
    t.check("the production binary does not read the synthetic tree",
            not prodResult.stdoutText.contains("tests/fixtures/storage/sys"))

    # The two binaries identify themselves. A test-enabled binary can
    # never be mistaken for a production one.
    # The positive control: the **test-enabled** binary honours the very
    # same environment variables, so the marker *is* created and the
    # synthetic device *is* found. Without this control the isolation
    # witness would pass on a binary that simply failed.
    let controlMarkerDir = uniqueTempPath("ironkeeper-control-marker")
    copyTree(fixtureRoot() / "tools-marker", controlMarkerDir)
    var controlEnv = prodEnv
    controlEnv["IRONKEEPER_TEST_TOOL_DIR"] = controlMarkerDir
    discard runBinary(@["device", "inspect", "--wwn", "5000c500a1b2c3d4",
                        "--smart", "--allow-wake", "--json"], controlEnv)
    t.check("the test-enabled binary does execute the marker",
            fileExists(controlMarkerDir / "executed.marker"))

    var prodVersion = runBinary(@["version", "--json"], prodEnv, production)
    t.checkContains("the production binary identifies its variant",
                    prodVersion.stdoutText, "\"build_variant\": \"production\"")
    var testVersion = runBinary(@["version", "--json"], storageEnv())
    t.checkContains("the test-enabled binary identifies its variant",
                    testVersion.stdoutText, "\"build_variant\": \"testing\"")

  t.finish()

when isMainModule:
  quit(runSuite())
