## The witnesses of the device-handle ABI and of the guard authority.
##
## The suite has two halves, and they are honest about which half ran.
##
## ## The platform-independent half
##
## The **width contract** of the native ABI and the **mandatoriness** of the
## geometry are witnessed here, on every platform, against the production
## recording path:
##
##   * a 64-bit answer of the wrong width is refused, and a full-width
##     answer survives;
##   * a 32-bit answer of the wrong width is refused;
##   * a failed query never becomes an observed zero;
##   * a mandatory quantity the operation cannot state is a refusal;
##   * a mismatched, contradictory or unobserved geometry is a refusal.
##
## The synthetic values go through the **production** recording function, so
## a test that reverses the width of the binding or of the C shim fails here
## instead of quietly agreeing with itself.
##
## ## The native half
##
## The rest needs a real Linux block device and runs only there. The device
## is **invocation owned**: the witness never touches a pre-existing runner
## disk and never detaches an allocation it did not make. The fixture is
## named by `IRONKEEPER_TEST_BLOCK_DEVICE`; its expected facts are named by
## `IRONKEEPER_TEST_BLOCK_EXPECTATIONS`, a strict-JSON file that the CI job
## writes from an **independent** observation of the fixture (the kernel's
## own sysfs attributes and uevent), and it names the backing file, the
## device number and the current registration of the fixture.
##
## When `IRONKEEPER_KERNEL_QUALIFICATION` is `mandatory`, a missing fixture
## **fails** the suite: mandatory qualification never produces a success
## receipt from an unrun witness. Otherwise the suite reports the native half
## as not executed.

import std/[os, strutils, posix, json]

import testkit

from ironkeeper/storage/safety.devicehandle import DeviceHandle, DeviceHandleIdentity,
  acquireReadOnly, acquireExclusive, close, isOpen, identityOfDescriptor,
  verifyHandle, verifyRegistration, GeometryExpectation, widthContractOk,
  geometryConsistent, unstatedGeometryField
when defined(linux) and defined(ironkeeperTestSeams):
  from ironkeeper/storage/safety/devapi import probeNativeSlot
from ironkeeper/storage/safety/devapi import observeNativeAbi, recordUnsigned64,
  recordSigned32, recordUnsigned32, parseExactDecimal, validateGeometry
from ironkeeper/json/strictjson import parseStrict
from ironkeeper/storage.fsauth import isCloseOnExec
from ironkeeper/storage.safety.admissionlock import AdmissionIdentity,
  acquireAdmissionLock, releaseAdmissionLock
import ironkeeper/storage/safety.admissionlock as admissionlock
from ironkeeper/storage/safety.guard import GuardContext, GuardResult,
  acquireGuard, runGuarded, revoke, isAuthorized, heldReservation
from ironkeeper/storage/safety.policy import OperationIntent, OperationType,
  opSurfaceRead, PolicyVersion
from ironkeeper/storage/safety.scope import DeploymentSource
from ironkeeper/storage/safety.maintenance import MaintenanceSource
from ironkeeper/storage/ownership.collect import CollectionRequest
from ironkeeper/storage/ownership.metadataprobe import ProbeRequest
from ironkeeper/storage/ownership.providers import requiredProviders

const expectedCapacityBytes = 67108864'u64
  ## The exact capacity of the 64 MiB fixture the qualification creates.

proc blockDevicePath(): string =
  ## The invocation-owned block device of the witness.
  getEnv("IRONKEEPER_TEST_BLOCK_DEVICE")

proc mandatoryQualification(): bool =
  ## True when the caller demands that the native qualification actually ran.
  getEnv("IRONKEEPER_KERNEL_QUALIFICATION").toLowerAscii() == "mandatory"

proc syntheticWidthWitnesses(t: var TestSuite) =
  ## The width contract of the native ABI, witnessed without a device.
  t.checkEq("a full-width 64-bit value survives",
            recordUnsigned64(18446744073709551615'u64, 8, true, 0).value,
            "18446744073709551615")
  t.check("a full-width 64-bit value is observed",
          recordUnsigned64(18446744073709551615'u64, 8, true, 0).observed)
  t.checkEq("a full-width 64-bit value parses back exactly",
            $parseExactDecimal(recordUnsigned64(18446744073709551615'u64, 8,
                                                true, 0).value).value,
            "18446744073709551615")
  # A 64-bit quantity that arrived in a 4-byte buffer is not a value: it is a
  # truncated one, and the recording refuses it.
  let truncated = recordUnsigned64(4294967296'u64, 4, true, 0)
  t.check("a 64-bit answer of 4-byte width is refused", not truncated.observed)
  t.check("the refusal explains the width", truncated.reason.contains("4 byte"))
  let shortSector = recordSigned32(4096, 2, true, 0)
  t.check("a sector answer of 2-byte width is refused", not shortSector.observed)
  t.checkEq("a sector answer of native width survives",
            recordSigned32(4096, 4, true, 0).value, "4096")
  t.checkEq("an unsigned sector answer of native width survives",
            recordUnsigned32(4096.cuint, 4, true, 0).value, "4096")
  t.check("an unsigned sector answer of 1-byte width is refused",
          not recordUnsigned32(4096.cuint, 1, true, 0).observed)
  # A failed query writes nothing: the initialised zero of the buffer is not
  # an observation, whatever the buffer held.
  let failed = recordUnsigned64(0, 0, false, 25)
  t.check("a failed query is not observed", not failed.observed)
  t.checkEq("a failed query carries no value", failed.value, "")
  t.checkEq("a failed query preserves its errno", int(failed.errorCode), 25)
  t.check("a negative sector size is refused",
          not recordSigned32(-1, 4, true, 0).observed)
  let probe = observeNativeAbi(0)
  t.check("standard input is not a block device", not probe.isBlockDevice)
  t.check("no geometry is claimed for a non-block descriptor",
          not probe.capacity.observed and not probe.diskSequence.observed and
          not probe.logicalSectorSize.observed and
          not probe.physicalSectorSize.observed)

proc mandatoryGeometryWitnesses(t: var TestSuite) =
  ## The geometry is mandatory: an operation that cannot state it, or whose
  ## subject contradicts it, is refused.
  let observed = DeviceHandleIdentity(isBlockDevice: true, major: "8", minor: "16",
    diskSequence: "42", diskSequenceSupported: true,
    diskSequenceWidthBytes: 8,
    sizeBytes: "67108864", sizeSupported: true, sizeWidthBytes: 8,
    logicalSectorSizeBytes: "512", logicalSectorSizeSupported: true,
    logicalSectorSizeWidthBytes: 4,
    physicalSectorSizeBytes: "512", physicalSectorSizeSupported: true,
    physicalSectorSizeWidthBytes: 4)
  let good = GeometryExpectation(capacityBytes: "67108864",
                                 logicalSectorSizeBytes: "512",
                                 physicalSectorSizeBytes: "512")
  t.check("the matching geometry is accepted",
          verifyRegistration(observed, "8", "16", "42", good).ok)
  # An unstated mandatory quantity is a refusal, never an absence of a
  # requirement.
  let unstated = GeometryExpectation(capacityBytes: "",
                                     logicalSectorSizeBytes: "512",
                                     physicalSectorSizeBytes: "512")
  let unstatedOutcome = verifyRegistration(observed, "8", "16", "42", unstated)
  t.check("an unstated capacity is refused", not unstatedOutcome.ok)
  t.check("the refusal says which quantity is missing",
          unstatedOutcome.reason.contains("capacity"))
  t.checkEq("the unstated quantity is reported",
            unstatedGeometryField(unstated), "capacity")
  # A mismatched quantity is refused, including one that is arithmetically
  # the same value written differently.
  let mismatched = GeometryExpectation(capacityBytes: "67108863",
                                       logicalSectorSizeBytes: "512",
                                       physicalSectorSizeBytes: "512")
  let mismatchOutcome = verifyRegistration(observed, "8", "16", "42", mismatched)
  t.check("a mismatched capacity is refused", not mismatchOutcome.ok)
  let sectorMismatch = GeometryExpectation(capacityBytes: "67108864",
                                           logicalSectorSizeBytes: "4096",
                                           physicalSectorSizeBytes: "512")
  t.check("a mismatched logical sector size is refused",
          not verifyRegistration(observed, "8", "16", "42", sectorMismatch).ok)
  # An unobserved mandatory quantity is refused even when the expectation is
  # stated: the absence of evidence is not evidence of the expected value.
  var unobserved = observed
  unobserved.physicalSectorSizeSupported = false
  unobserved.physicalSectorSizeBytes = ""
  unobserved.physicalSectorSizeWidthBytes = 0
  let unobservedOutcome = verifyRegistration(unobserved, "8", "16", "42", good)
  t.check("an unobserved physical sector size is refused",
          not unobservedOutcome.ok)
  # A contradictory geometry is refused even when every quantity is observed.
  var contradictory = observed
  contradictory.logicalSectorSizeBytes = "4096"
  contradictory.physicalSectorSizeBytes = "512"
  let contradictoryGeometry = GeometryExpectation(capacityBytes: "67108864",
                                                  logicalSectorSizeBytes: "4096",
                                                  physicalSectorSizeBytes: "512")
  let contradictoryOutcome = verifyRegistration(contradictory, "8", "16", "42",
                                                contradictoryGeometry)
  t.check("a physical sector size below the logical one is refused",
          not contradictoryOutcome.ok)
  t.check("the consistency check is what refuses it",
          not geometryConsistent(contradictory).ok)
  var misaligned = observed
  misaligned.sizeBytes = "67108863"
  t.check("a capacity that is not a whole number of sectors is refused",
          not geometryConsistent(misaligned).ok)
  # A narrow observation of the ABI is refused before any value is compared.
  var narrow = observed
  narrow.logicalSectorSizeWidthBytes = 2
  let narrowOutcome = verifyRegistration(narrow, "8", "16", "42", good)
  t.check("a 2-byte observation of an int query is refused", not narrowOutcome.ok)
  t.check("the refusal names the width", narrowOutcome.reason.contains("byte"))
  t.check("the width contract refuses it", not widthContractOk(narrow).ok)
  var narrowSequence = observed
  narrowSequence.diskSequenceWidthBytes = 4
  t.check("a 4-byte observation of a 64-bit query is refused",
          not verifyRegistration(narrowSequence, "8", "16", "42", good).ok)

type
  Fixture = object
    ## The independent statement of what the invocation-owned fixture is.
    path*: string
    backingFile*: string
    backingInode*: string
    major*: string
    minor*: string
    diskSequence*: string
    capacityBytes*: string
    logicalSectorSize*: string
    physicalSectorSize*: string

proc loadFixture(): tuple[ok: bool, fixture: Fixture, reason: string] =
  ## Load the expectations of the fixture from an **independent** source.
  ##
  ## The CI job writes this file from the kernel's own sysfs attributes and
  ## uevent, not from what Ironkeeper observed. Comparing Ironkeeper's
  ## observations against it is therefore a comparison against the kernel
  ## and not against a copy of Ironkeeper's own answer.
  let path = blockDevicePath()
  if path.len == 0:
    return (ok: false, fixture: Fixture(), reason: "no invocation-owned block device was named")
  let declarations = getEnv("IRONKEEPER_TEST_BLOCK_EXPECTATIONS")
  if declarations.len == 0:
    return (ok: false, fixture: Fixture(), reason: "the fixture declares no expectations")
  var text = ""
  try:
    text = readFile(declarations)
  except IOError, OSError:
    return (ok: false, fixture: Fixture(), reason: "the fixture expectations could not be read")
  let parsed = parseStrict(text)
  if not parsed.ok or parsed.node.kind != JObject:
    return (ok: false, fixture: Fixture(), reason: "the fixture expectations are not strict JSON")
  var fixture = Fixture(path: path)
  template required(name: string, field: untyped): untyped =
    let declared = parsed.node.getOrDefault(name)
    if declared.isNil or declared.kind != JString or declared.str.len == 0:
      return (ok: false, fixture: Fixture(),
              reason: "the fixture expectations omit " & name)
    field = declared.str
  required("backing_file", fixture.backingFile)
  required("backing_inode", fixture.backingInode)
  required("disk_sequence", fixture.diskSequence)
  required("capacity_bytes", fixture.capacityBytes)
  required("logical_sector_size", fixture.logicalSectorSize)
  required("physical_sector_size", fixture.physicalSectorSize)
  let number = parsed.node.getOrDefault("device_number")
  if number.isNil or number.kind != JString:
    return (ok: false, fixture: Fixture(), reason: "the fixture expectations omit device_number")
  let parts = number.str.split(':')
  if parts.len != 2:
    return (ok: false, fixture: Fixture(), reason: "the fixture names a non-canonical device number")
  fixture.major = parts[0]
  fixture.minor = parts[1]
  (ok: true, fixture: fixture, reason: "")

proc sysfsOracle(t: var TestSuite, fixture: Fixture,
                 identity: DeviceHandleIdentity) =
  ## Compare the observations with the kernel's own statements.
  let name = getEnv("IRONKEEPER_TEST_BLOCK_NAME")
  if name.len == 0:
    t.check("the native witness names the fixture block device", false)
    return
  let sysRoot = getEnv("IRONKEEPER_TEST_SYSFS_ROOT")
  let blockDir = (if sysRoot.len > 0: sysRoot else: "/sys/class/block") / name
  let devAttr = blockDir / "dev"
  let uevent = blockDir / "uevent"
  var devText = ""
  var ueventText = ""
  try:
    devText = readFile(devAttr).strip()
    ueventText = readFile(uevent)
  except IOError, OSError:
    t.check("the kernel statements of the fixture are readable", false)
    return
  t.checkEq("the device number equals the sysfs device number",
            identity.major & ":" & identity.minor, devText)
  var diskSeqFromKernel = ""
  for line in ueventText.splitLines:
    if line.startsWith("DISKSEQ="):
      diskSeqFromKernel = line[8 .. ^1]
  t.checkEq("the disk sequence equals the kernel DISKSEQ",
            identity.diskSequence, diskSeqFromKernel)
  let logicalPath = blockDir / "queue/logical_block_size"
  let physicalPath = blockDir / "queue/physical_block_size"
  var logicalText = ""
  var physicalText = ""
  try:
    logicalText = readFile(logicalPath).strip()
    physicalText = readFile(physicalPath).strip()
  except IOError, OSError:
    t.check("the queue attributes of the fixture are readable", false)
    return
  t.checkEq("the logical sector size equals the sysfs attribute",
            identity.logicalSectorSizeBytes, logicalText)
  t.checkEq("the physical sector size equals the sysfs attribute",
            identity.physicalSectorSizeBytes, physicalText)

proc nativeWitnesses(t: var TestSuite) =
  ## The witnesses that need a real block device of the running kernel.
  let loaded = loadFixture()
  if not loaded.ok:
    if mandatoryQualification():
      t.check("mandatory qualification requires an invocation-owned fixture: " &
              loaded.reason, false)
    else:
      t.check("the native device-handle witnesses were not executed", true)
    return
  let fixture = loaded.fixture

  # ---- the identity of the fixture itself ----------------------------------
  var statResult: Stat
  let backedOk = posix.stat(fixture.backingFile.cstring, statResult) == 0
  t.check("the backing file of the fixture exists", backedOk)
  if backedOk:
    t.checkEq("the backing file of the fixture is the declared one",
              $statResult.st_ino, fixture.backingInode)
  var nodeStat: Stat
  t.check("the fixture node exists",
          posix.stat(fixture.path.cstring, nodeStat) == 0 and
          posix.S_ISBLK(nodeStat.st_mode))
  # The device number of the node is compared with the kernel's own
  # statement of it below; extracting it here with arithmetic would be a
  # reimplementation of the ABI the witness is meant to qualify.
  t.check("the fixture node names an allocated device",
          nodeStat.st_rdev != 0)

  # ---- the observations of the descriptor ----------------------------------
  let acquired = acquireReadOnly(fixture.path)
  t.check("the fixture is acquired read-only", acquired.ok)
  if not acquired.ok:
    if mandatoryQualification():
      t.check("mandatory qualification could not acquire the fixture: " &
              acquired.reason, false)
    return
  var handle = acquired.handle
  let identity = identityOfDescriptor(handle.fd)
  t.check("the descriptor names a block device", identity.isBlockDevice)
  t.checkEq("the capacity equals the declared capacity exactly",
            identity.sizeBytes, fixture.capacityBytes)
  t.checkEq("the capacity of the 64 MiB fixture is exact",
            identity.sizeBytes, $expectedCapacityBytes)
  t.checkEq("the disk sequence equals the declared registration",
            identity.diskSequence, fixture.diskSequence)
  t.checkEq("the logical sector size equals the declared one",
            identity.logicalSectorSizeBytes, fixture.logicalSectorSize)
  t.checkEq("the physical sector size equals the declared one",
            identity.physicalSectorSizeBytes, fixture.physicalSectorSize)
  # The widths are part of the observation: a value that arrived in a
  # narrower buffer than the ABI writes is refused by the recording itself.
  t.checkEq("the capacity arrived in an 8-byte slot", identity.sizeWidthBytes, 8)
  t.checkEq("the disk sequence arrived in an 8-byte slot",
            identity.diskSequenceWidthBytes, 8)
  t.checkEq("the logical sector size arrived in a 4-byte slot",
            identity.logicalSectorSizeWidthBytes, 4)
  t.checkEq("the physical sector size arrived in a 4-byte slot",
            identity.physicalSectorSizeWidthBytes, 4)
  t.check("the width contract of the native ABI holds", widthContractOk(identity).ok)
  t.check("the observed geometry is consistent", geometryConsistent(identity).ok)
  sysfsOracle(t, fixture, identity)
  # ---- the actual C memory boundary ----------------------------------------
  #
  # The width contract above compares a declaration with a declaration. This
  # witness qualifies the boundary itself: the production C shim is called
  # with its output pointer inside a guarded buffer, on the real fixture
  # descriptor, and the guards must survive the kernel's write.
  when defined(linux) and defined(ironkeeperTestSeams):
    for field in ["capacity", "disk_sequence", "logical_sector_size",
                  "physical_sector_size"]:
      let probeResult = probeNativeSlot(handle.fd, field)
      t.check("the " & field & " shim writes exactly its slot width on the " &
              "fixture", probeResult.writtenBytes == probeResult.slotBytes)
      t.check("the guards around the " & field & " slot survive the write",
              probeResult.guardsIntact)
      t.check("the " & field & " slot received a value from the kernel",
              probeResult.valueText.len > 0 and probeResult.errnoValue == 0)
    let boundaryFile = getCurrentDir() / "ironkeeper-devicehandle-boundary"
    writeFile(boundaryFile, "not a block device\n")
    let regularAcquired = acquireReadOnly(boundaryFile)
    if regularAcquired.ok:
      let failedProbe = probeNativeSlot(regularAcquired.handle.fd, "capacity")
      t.check("a failed query writes no bytes into the slot",
              failedProbe.writtenBytes == 0)
      t.check("a failed query preserves an errno", failedProbe.errnoValue != 0)
      t.check("a failed query leaves the guards untouched",
              failedProbe.guardsIntact)
      close(regularAcquired.handle)
    removeFile(boundaryFile)


  # ---- the verification against the declared subject ------------------------
  let expectation = GeometryExpectation(capacityBytes: fixture.capacityBytes,
                                        logicalSectorSizeBytes: fixture.logicalSectorSize,
                                        physicalSectorSizeBytes: fixture.physicalSectorSize)
  t.check("the fixture verifies against its own declaration",
          verifyHandle(handle, fixture.major, fixture.minor,
                       fixture.diskSequence, expectation).ok)
  let offByOne = GeometryExpectation(capacityBytes: $((parseExactDecimal(
    fixture.capacityBytes).value) - 1'u64),
    logicalSectorSizeBytes: fixture.logicalSectorSize,
    physicalSectorSizeBytes: fixture.physicalSectorSize)
  let offByOneOutcome = verifyHandle(handle, fixture.major, fixture.minor,
                                     fixture.diskSequence, offByOne)
  t.check("a capacity off by one byte is refused", not offByOneOutcome.ok)
  t.check("the refusal states both capacities",
          offByOneOutcome.reason.contains(fixture.capacityBytes))
  let otherRegistration = verifyHandle(handle, fixture.major, fixture.minor,
    fixture.diskSequence & "7", expectation)
  t.check("another registration is refused", not otherRegistration.ok)
  let otherNumber = verifyHandle(handle, fixture.major,
    $(parseInt(fixture.minor) + 1), fixture.diskSequence, expectation)
  t.check("another device number is refused", not otherNumber.ok)

  # ---- the exclusive acquisition and the conflict ---------------------------
  let exclusive = acquireExclusive(fixture.path)
  t.check("the exclusive acquisition of the fixture succeeds", exclusive.ok)
  if exclusive.ok:
    t.check("the exclusively acquired descriptor is close-on-exec",
            isCloseOnExec(exclusive.handle.fd))
    let conflicting = acquireExclusive(fixture.path)
    t.check("a second exclusive acquisition is refused", not conflicting.ok)
    t.check("the kernel conflict is positive conflicting-claim evidence",
            conflicting.conflicting)
    close(conflicting.handle)
    close(exclusive.handle)
    t.check("the exclusive descriptor is released", not isOpen(exclusive.handle))
  let afterClose = verifyHandle(handle, fixture.major, fixture.minor,
                                fixture.diskSequence, expectation)
  t.check("the read-only descriptor still verifies before it is closed",
          afterClose.ok)
  close(handle)
  t.check("the read-only descriptor is released", not isOpen(handle))
  let closedOutcome = verifyHandle(handle, fixture.major, fixture.minor,
                                   fixture.diskSequence, expectation)
  t.check("a closed descriptor is refused", not closedOutcome.ok)

  # ---- the refusal of non-block objects ------------------------------------
  let regular = getCurrentDir() / "ironkeeper-devicehandle-regular"
  writeFile(regular, "not a block device\n")
  let fileAcquired = acquireReadOnly(regular)
  t.check("a regular file is acquired as a descriptor", fileAcquired.ok)
  if fileAcquired.ok:
    let fileIdentity = identityOfDescriptor(fileAcquired.handle.fd)
    t.check("a regular file is not a block device", not fileIdentity.isBlockDevice)
    t.check("a regular file is refused",
            not verifyRegistration(fileIdentity, fixture.major, fixture.minor,
                                   fixture.diskSequence, expectation).ok)
    close(fileAcquired.handle)
  let charAcquired = acquireReadOnly("/dev/null")
  if charAcquired.ok:
    let charIdentity = identityOfDescriptor(charAcquired.handle.fd)
    t.check("a character device is not a block device",
            not charIdentity.isBlockDevice)
    t.check("a character device is refused",
            not verifyRegistration(charIdentity, "1", "3", "42", expectation).ok)
    close(charAcquired.handle)
  removeFile(regular)

  # ---- the actual permissions of the native witness ------------------------
  #
  # The permission witnesses below are only meaningful when the permissions
  # of the fixture are **known**. The witness therefore asks the kernel for
  # the mode, owner and group of the fixture node and records them. A
  # permission conclusion drawn without that observation would be an
  # assumption about the runner, and an assumption is not a witness.
  var nodeInfo = Stat()
  let statRan = posix.stat(fixture.path, nodeInfo) == 0
  let nodeMode = nodeInfo.st_mode and 0o777
  t.check("the permission witness states the mode of the fixture",
          statRan and nodeMode > 0)
  echo "fixture permissions: mode=" & $nodeMode & " uid=" & $nodeInfo.st_uid &
       " gid=" & $nodeInfo.st_gid & " euid=" & $posix.geteuid() &
       " egid=" & $posix.getegid()
  t.check("the fixture is a block device at the node level",
          statRan and ((cast[uint](nodeInfo.st_mode) and cast[uint](S_IFMT)) ==
            cast[uint](S_IFBLK)))

  # ---- the permission refusal ----------------------------------------------
  #
  # A permission failure is **not** a conflicting claim. Under an unprivileged
  # runner the allocated loop node is owned by root and readable only by its
  # group, so the acquisition of the fixture must actually be refused. The
  # witness requires the refusal: a witness that tolerated success would
  # qualify nothing, and under a privileged runner the witness says so
  # instead of pretending it ran.
  if statRan and posix.geteuid() != 0 and (nodeInfo.st_uid != posix.geteuid() or
      (nodeMode and 0o400) == 0):
    let denied = acquireExclusive(fixture.path)
    t.check("the permission witness observes an actual refusal", not denied.ok)
    t.check("the permission refusal is a real permission denial",
            denied.reason.contains("denied"))
    t.check("a permission refusal is not reported as a conflict",
            not denied.conflicting)
    let readOnlyDenied = acquireReadOnly(fixture.path)
    t.check("the read-only acquisition is refused on the same ground",
            not readOnlyDenied.ok and not denied.conflicting)
  else:
    t.check("the permission refusal witness needs an unprivileged runner", true)

  # ---- descriptor inheritance across exec ----------------------------------
  #
  # The close-on-exec flag is asserted, and then the claim is tested the way
  # the kernel enforces it: the process execs a child that reports whether the
  # descriptor of the fixture is still open in it. A descriptor that survived
  # the exec would leak the claim of the guard into every tool the invocation
  # runs.
  let probe = acquireReadOnly(fixture.path)
  if probe.ok:
    let probeFd = probe.handle.fd
    t.check("the probe descriptor is close-on-exec before the exec",
            isCloseOnExec(probeFd))
    let child = fork()
    if child == 0:
      let target = "/proc/self/fd/" & $probeFd
      let argv = allocCStringArray(["test", "-e", target, ""])
      discard execv("/bin/test", argv)
      quit(127)
    var status = 0.cint
    let waited = waitpid(child, status, 0)
    t.check("the exec of the child completed", waited == child)
    let terminated = (cast[int](status) and 0x7f) == 0
    let exitStatus = (cast[int](status) shr 8) and 0xff
    t.check("the descriptor of the device was closed across the exec",
            terminated and exitStatus == 1)
    close(probe.handle)

proc blockStat(path: string): Stat =
  ## The stat of one path, for the witness that the fixture is a block device.
  var info: Stat
  discard posix.stat(path.cstring, info)
  info

proc nativeGuardRequest(fixture: Fixture): CollectionRequest =
  ## The collection request the native guard lifecycle runs.
  ##
  ## The request names the subject and the registration the **kernel** stated
  ## for the fixture. It carries no evidence, no provider outcome and no
  ## collection identity: the pass reads the real roots of the host and
  ## produces its own.
  var request = CollectionRequest(subjectKey: fixture.major & ":" & fixture.minor,
    kernelName: "loop" & fixture.minor,
    registration: fixture.diskSequence, identityConfidence: "authoritative")
  request.expectedRegistration = fixture.diskSequence
  request.expectedIdentityKind = "serial"
  request.expectedIdentityValue = "invocation-owned-fixture"
  request.undertaken = requiredProviders(true)
  request.probe = ProbeRequest(requested: true, wakeAuthorized: true)
  request

proc nativeGuardLifecycleWitnesses(t: var TestSuite) =
  ## The witnesses of the **guarded capability lifecycle over a real block
  ## device**.
  ##
  ## The kernel device-handle ABI qualification that the native half of this
  ## suite performs is **not** the guarded lifecycle qualification. The ABI
  ## witnesses that the descriptor names the device the kernel says it names.
  ## The lifecycle witnesses something else: that the real guard boundary
  ## grants a capability over a **verified** descriptor, that one authorised
  ## consumer runs under it, and that the capability and everything it owns
  ## are released afterwards - on the normal path, on a failing consumer, and
  ## on a consumer that raises.
  ##
  ## The device is the **invocation-owned** fixture of the qualification: a
  ## loop device this invocation allocated, never a pre-existing runner disk.
  ## The guard reads the **real** roots of the host, so the pass observes the
  ## fixture in the host's own sysfs, procfs and udev data - there is no
  ## seam observation here, and no seam can fabricate a grant.
  ##
  ## What the fixture cannot supply is the **persistent identity** the guard
  ## requires: a loop device has no world-wide name, so the identity
  ## confidence of the subject is not authoritative and the guard refuses
  ## the acquisition. That refusal is **witnessed**, not worked around: an
  ## unsuccessful acquisition is not a substitute for a successful capability
  ## lifecycle qualification, and the suite says so when the lifecycle could
  ## not be established.
  let loaded = loadFixture()
  if not loaded.ok:
    if mandatoryQualification():
      t.check("mandatory qualification requires an invocation-owned fixture: " &
              loaded.reason, false)
    else:
      t.check("the native guarded-lifecycle witnesses were not executed", true)
    return
  let fixture = loaded.fixture

  t.check("the fixture of the invocation is a real block device",
          posix.S_ISBLK((blockStat(fixture.path)).st_mode))

  # The lifecycle is established through the **real** guard boundary. The
  # context names the fixture the invocation allocated and the registration
  # the kernel stated for it, so nothing about the subject is asserted by
  # the witness.
  let intent = OperationIntent(operation: opSurfaceRead,
    target: fixture.major & ":" & fixture.minor, scope: "qualification",
    policyVersion: PolicyVersion, authorized: true, allowedSideEffects: @[])
  let geometry = GeometryExpectation(capacityBytes: fixture.capacityBytes,
    logicalSectorSizeBytes: fixture.logicalSectorSize,
    physicalSectorSizeBytes: fixture.physicalSectorSize)
  let context = GuardContext(intent: intent, major: fixture.major,
    minor: fixture.minor, registration: fixture.diskSequence,
    path: fixture.path, subject: fixture.major & ":" & fixture.minor,
    request: nativeGuardRequest(fixture), geometry: geometry,
    deploymentSource: DeploymentSource(root: "/"),
    maintenanceSource: MaintenanceSource(root: "/"))
  let outcome = acquireGuard(context)
  # The grant or the refusal is **recorded**, whichever it is. A refusal here
  # is a fact about the fixture - a loop device has no persistent identity
  # and therefore no authoritative identity confidence - and it is not
  # evidence that the guarded lifecycle works.
  if not outcome.granted:
    t.check("the guarded lifecycle over the fixture was refused: " &
            outcome.reasons.join("; "), false)
    if mandatoryQualification():
      t.check("mandatory guarded-lifecycle qualification needs a subject with " &
              "an authoritative persistent identity", false)
    return
  t.check("the guard grants a capability over the verified fixture descriptor",
          isAuthorized(outcome.capability))

  # The admission reservation is taken with the capability.
  t.check("the granted capability holds the admission reservation",
          heldReservation(outcome))

  # One authorised no-op consumer runs under the capability, and the
  # descriptor it receives names the device the kernel says it names.
  var consumerEntries = 0
  proc noOpConsumer(handle: DeviceHandle): bool =
    consumerEntries += 1
    let observed = identityOfDescriptor(handle.fd)
    observed.isBlockDevice and
      observed.sizeBytes == fixture.capacityBytes and
      observed.diskSequence == fixture.diskSequence
  var consumerOutcome = outcome
  t.check("one authorised no-op consumer runs under the capability",
          runGuarded(consumerOutcome, opSurfaceRead,
            fixture.major & ":" & fixture.minor, noOpConsumer))
  t.checkEq("the consumer ran exactly once", consumerEntries, 1)

  # The revocation on the normal path: the capability is not reusable and
  # its descriptor is released.
  t.check("a capability that has been entered is not reusable",
          not runGuarded(consumerOutcome, opSurfaceRead,
            fixture.major & ":" & fixture.minor, noOpConsumer))
  t.checkEq("the refused second entry ran no consumer", consumerEntries, 1)
  t.check("the capability is revoked after the consumer ran",
          not isAuthorized(outcome.capability))
  t.check("the admission reservation is released with the capability",
          not heldReservation(outcome))

  # The revocation on the failing consumer and on the raising consumer. The
  # revocation is in the boundary and not in the consumer, so a consumer that
  # fails leaves no descriptor behind either.
  var failingEntry = acquireGuard(context)
  if failingEntry.granted:
    var failingEntries = 0
    proc failingConsumer(handle: DeviceHandle): bool =
      failingEntries += 1
      false
    t.check("a consumer that fails does not make the entry succeed",
            not runGuarded(failingEntry, opSurfaceRead,
              fixture.major & ":" & fixture.minor, failingConsumer))
    t.checkEq("the failing consumer ran exactly once", failingEntries, 1)
    t.check("the capability of a failed consumer is revoked",
            not isAuthorized(failingEntry.capability))
    t.check("the reservation of a failed consumer is released",
            not heldReservation(failingEntry))
  var raisingEntry = acquireGuard(context)
  if raisingEntry.granted:
    proc raisingConsumer(handle: DeviceHandle): bool =
      raise newException(IOError,
        "the consumer failed after it claimed the device")
    var caught = false
    try:
      discard runGuarded(raisingEntry, opSurfaceRead,
        fixture.major & ":" & fixture.minor, raisingConsumer)
    except IOError:
      caught = true
    t.check("the exception of the consumer reaches its caller", caught)
    t.check("the capability of a raising consumer is revoked",
            not isAuthorized(raisingEntry.capability))
    t.check("the reservation of a raising consumer is released",
            not heldReservation(raisingEntry))

proc admissionLockWitnesses(t: TestSuite) =
  ## The witnesses of the invocation-owned admission reservation.
  ##
  ## The reservation coordinates **this programme's own invocations**: it is
  ## a lock file in a trusted directory, held with the platform's advisory
  ## lock. It is not a universal exclusion of external consumers - the
  ## exclusion of the device's other users is the kernel's exclusive claim,
  ## and the two are not the same thing.
  ##
  ## The witnesses use an **invocation-owned** trusted root: a directory this
  ## suite creates, which is removed again when the suite is done.
  let root = uniqueTempDir("irk-admission-root")
  let subject = AdmissionIdentity(deviceKey: "8:16", wholeDiskKey: "8:16",
                                  registration: "reg-16", operation: "surface-read")
  let partition = AdmissionIdentity(deviceKey: "8:17", wholeDiskKey: "8:16",
                                    registration: "reg-17",
                                    operation: "surface-read")
  let sibling = AdmissionIdentity(deviceKey: "8:18", wholeDiskKey: "8:16",
                                  registration: "reg-18",
                                  operation: "surface-read")
  let unrelated = AdmissionIdentity(deviceKey: "8:32", wholeDiskKey: "8:32",
                                    registration: "reg-32",
                                    operation: "surface-read")

  # (1) A reservation is taken, and it binds the identity it was taken for.
  let first = acquireAdmissionLock(root, subject)
  t.check("the admission reservation of a subject is obtained", first.ok)
  t.check("the refusal of a taken reservation states no reason",
          first.reason.len == 0)
  if first.ok:
    t.check("the reservation is held", admissionlock.isHeld(first.lock))
    t.check("the reservation names the subject it was taken for",
            first.lock.identity.deviceKey == "8:16")

    # (2) A **second independent invocation** contending for the same subject
    #     is refused. The contention is fail-closed: never a wait, never a
    #     takeover.
    let contending = acquireAdmissionLock(root, subject)
    t.check("a second invocation contending for the same subject is refused",
            not contending.ok)
    t.check("the contention is reported as a conflict",
            contending.conflicting)
    t.check("the refusal names the subject",
            contending.reason.contains("8:16"))

    # (3) An **alias** identifies the same subject. The reservation is bound
    #     to the whole-disk identity and the registration, so reaching the
    #     same device by another path cannot obtain a second reservation.
    let alias = AdmissionIdentity(deviceKey: "8:16", wholeDiskKey: "8:16",
                                  registration: "reg-16",
                                  operation: "short-self-test")
    let aliased = acquireAdmissionLock(root, alias)
    t.check("an alias of the subject cannot obtain a second reservation",
            not aliased.ok and aliased.conflicting)

    # (4) A **parent and partition** operation conflict. The reservation
    #     binds the whole disk, so the partition of the reserved disk
    #     resolves to the same reservation.
    let partitionAttempt = acquireAdmissionLock(root, partition)
    t.check("an operation on a partition of a reserved disk is refused",
            not partitionAttempt.ok and partitionAttempt.conflicting)

    # (5) A **sibling** partition of the same disk conflicts as well.
    let siblingAttempt = acquireAdmissionLock(root, sibling)
    t.check("an operation on a sibling partition of a reserved disk is refused",
            not siblingAttempt.ok and siblingAttempt.conflicting)

    # (6) An **unrelated subject** proceeds independently.
    let other = acquireAdmissionLock(root, unrelated)
    t.check("an unrelated subject is admitted independently", other.ok)
    if other.ok:
      discard releaseAdmissionLock(other.lock)

    # (7) **Normal completion** releases the reservation, and the released
    #     reservation is not held any more.
    let releaseReason = releaseAdmissionLock(first.lock)
    t.check("the release of a reservation reports no failure",
            releaseReason.len == 0)
    t.check("the released reservation is not held",
            not admissionlock.isHeld(first.lock))
    # The reservation is released, so the subject is admissible again.
    let afterRelease = acquireAdmissionLock(root, subject)
    t.check("the subject is admissible after the reservation was released",
            afterRelease.ok)
    if afterRelease.ok:
      discard releaseAdmissionLock(afterRelease.lock)

  # (8) A **refused** acquisition leaves nothing behind: it took no
  #     reservation and it holds no descriptor.
  let refused = acquireAdmissionLock(root, subject)
  if refused.ok:
    # The reservation was free, so it was taken and not refused.
    discard releaseAdmissionLock(refused.lock)
  else:
    t.check("a refused acquisition holds no reservation", refused.lock == nil)

  # (9) The reservation is **bound to the storage identity**, not to a
  #     pathname: an identity whose device number is not canonical is
  #     refused before anything is created.
  let unnamed = AdmissionIdentity(deviceKey: "", wholeDiskKey: "",
                                  registration: "reg-1", operation: "surface-read")
  let unnamedResult = acquireAdmissionLock(root, unnamed)
  t.check("a reservation without a device number is refused",
          not unnamedResult.ok)
  t.check("the refusal of an unnamed subject states why",
          unnamedResult.reason.contains("no device number"))

  # (10) No **global cleanup** of other invocations' locks: releasing one
  #      reservation does not remove another.
  let held = acquireAdmissionLock(root, unrelated)
  if held.ok:
    let otherHeld = acquireAdmissionLock(root, subject)
    if otherHeld.ok:
      discard releaseAdmissionLock(otherHeld.lock)
    # The reservation of `unrelated` is still held after the other one was
    # released.
    t.check("releasing one reservation leaves the other one held",
            admissionlock.isHeld(held.lock))
    discard releaseAdmissionLock(held.lock)

  removeDir(root)

proc admissionLockCorrectionWitnesses(t: TestSuite) =
  ## The witnesses of the corrected admission-lock authority and lifecycle.
  ##
  ## Each witness pins one correction, and each of them fails if the
  ## correction is reversed.
  let root = uniqueTempDir("irk-admission-fix-root")
  let identity = AdmissionIdentity(deviceKey: "8:16", wholeDiskKey: "8:16",
                                   registration: "reg-16",
                                   operation: "surface-read")
  let lockDir = root / AdmissionLockDirectory

  # (1) The reservation file is **persistent**: a normal release keeps it, so
  #     every invocation locks the same inode.
  let first = acquireAdmissionLock(root, identity)
  t.check("the reservation of the subject is obtained", first.ok)
  if first.ok:
    t.check("the reservation file exists while the reservation is held",
            admissionlock.lockFilePresent(root, identity))
    let reason = releaseAdmissionLock(first.lock)
    t.check("the release of the reservation reports no failure", reason.len == 0)
    t.check("the reservation file persists after a normal release",
            admissionlock.lockFilePresent(root, identity))
    t.check("the released reservation is not held",
            not admissionlock.isHeld(first.lock))

  # (2) Release and **immediate reacquisition** preserve mutual exclusion: a
  #     second holder cannot slip in between them, and the reacquired
  #     reservation excludes a further contender.
  let reacquired = acquireAdmissionLock(root, identity)
  t.check("the reservation is reacquired after a release", reacquired.ok)
  if reacquired.ok:
    let contender = acquireAdmissionLock(root, identity)
    t.check("a contender is refused while the reacquired reservation is held",
            not contender.ok and contender.conflicting)
    discard releaseAdmissionLock(reacquired.lock)

  # (3) **Independent processes** cannot hold conflicting reservations. The
  #     child opens its own descriptor and takes its own advisory lock.
  let held = acquireAdmissionLock(root, identity)
  if held.ok:
    let pid = posix.fork()
    if pid == 0:
      let attempt = acquireAdmissionLock(root, identity)
      if attempt.ok:
        discard releaseAdmissionLock(attempt.lock)
        quit(3)
      quit(0)
    var status: cint = 0
    discard posix.waitpid(pid, status, 0)
    t.checkEq("an independent process is refused the same reservation",
              int(WIFEXITED(status) and WEXITSTATUS(status) == 0), 1)
    discard releaseAdmissionLock(held.lock)

  # (4) A **missing lock configuration** cannot bypass admission: the root is
  #     derived from the trusted environment, and an environment that names no
  #     usable directory is a refusal rather than a silent admission.
  #
  #     The namespace is resolved **once per invocation**, so each of these
  #     two configurations is exercised as a fresh invocation: the resolution
  #     is forgotten between them. That is the same procedure a new production
  #     process performs, and it is the point of the correction - one
  #     invocation cannot be moved to a second namespace after it resolved its
  #     first.
  let previousEnv = getEnv(admissionlock.StateRootEnv)
  let envRoot = uniqueTempDir("irk-admission-env-root")
  admissionlock.resetProductionLockRootForTest()
  putEnv(admissionlock.StateRootEnv, envRoot)
  let viaEnvironment = acquireAdmissionLock(identity)
  t.check("the lock location is derived from the trusted environment",
          viaEnvironment.ok)
  if viaEnvironment.ok:
    t.check("the derived reservation lives in the trusted environment root",
            admissionlock.lockFilePresent(envRoot, identity))
    discard releaseAdmissionLock(viaEnvironment.lock)
  let notADirectory = envRoot / "not-a-directory"
  writeFile(notADirectory, "x")
  admissionlock.resetProductionLockRootForTest()
  putEnv(admissionlock.StateRootEnv, notADirectory)
  let unusable = acquireAdmissionLock(identity)
  t.check("an unusable trusted lock location is a refusal",
          not unusable.ok and not unusable.conflicting)
  t.check("the refusal of an unusable lock location states why",
          unusable.reason.len > 0)
  admissionlock.resetProductionLockRootForTest()
  if previousEnv.len > 0:
    putEnv(admissionlock.StateRootEnv, previousEnv)
  else:
    delEnv(admissionlock.StateRootEnv)
  removeDir(envRoot)

  # (5) **Substituted lock objects** are refused. A directory placed where the
  #     lock file belongs, and a symbolic link placed there, are both refused:
  #     the reservation is never taken on an object nobody verified.
  #
  #     The lock file of this identity persists from the witnesses above, so
  #     the substitution replaces it explicitly. That is the point: the
  #     witness has to place the substituted object at the **lock file path**,
  #     not merely create the containing directory.
  createDir(lockDir)
  let lockPath = lockDir / admissionlock.lockFileName(identity)
  if fileExists(lockPath) or symlinkExists(lockPath):
    removeFile(lockPath)
  createDir(lockPath)
  t.check("the substituted directory occupies the lock file path",
          dirExists(lockPath))
  let directoryObject = acquireAdmissionLock(root, identity)
  t.check("a directory substituted for the lock file is refused",
          not directoryObject.ok)
  removeDir(lockPath)
  let elsewhere = root / "elsewhere.lock"
  writeFile(elsewhere, "not a lock\n")
  createSymlink(elsewhere, lockDir / admissionlock.lockFileName(identity))
  let linkedObject = acquireAdmissionLock(root, identity)
  t.check("a symbolic link substituted for the lock file is refused",
          not linkedObject.ok)
  t.check("the refusal of a substituted lock object is not a contention",
          not linkedObject.conflicting)
  removeFile(lockDir / admissionlock.lockFileName(identity))
  removeFile(elsewhere)

  # (6) Repeated acquisition and release do not leak descriptors. The
  #     descriptor count of the process is measured before and after many
  #     cycles, and a leak of even one descriptor per cycle would show.
  proc openDescriptorCount(): int =
    result = 0
    try:
      for _ in walkDir("/dev/fd"):
        inc result
    except OSError:
      result = -1
  let descriptorBefore = openDescriptorCount()
  for _ in 1 .. 64:
    let cycle = acquireAdmissionLock(root, identity)
    if cycle.ok:
      discard releaseAdmissionLock(cycle.lock)
  let descriptorAfter = openDescriptorCount()
  if descriptorBefore >= 0 and descriptorAfter >= 0:
    t.checkEq("repeated acquisition and release leak no descriptor",
              descriptorAfter, descriptorBefore)
  else:
    t.check("the descriptor count of the process could be observed", false)

  # (7) Every **post-lock failure path** released what it owned: the subject
  #     is acquirable again after the substituted objects and the unusable
  #     location were refused, so no lock and no descriptor was left behind.
  let afterFailures = acquireAdmissionLock(root, identity)
  t.check("a subject is acquirable after the failed paths released their " &
          "resources", afterFailures.ok)
  if afterFailures.ok:
    discard releaseAdmissionLock(afterFailures.lock)

  # (8) A reservation without a **registration** is refused: it cannot be
  #     bound to the device generation it was taken for.
  let unbound = AdmissionIdentity(deviceKey: "8:16", wholeDiskKey: "8:16",
                                  registration: "", operation: "surface-read")
  let unboundResult = acquireAdmissionLock(root, unbound)
  t.check("a reservation without a registration is refused", not unboundResult.ok)
  t.check("the refusal of an unbound reservation states why",
          unboundResult.reason.contains("registration"))

  removeDir(root)

proc admissionAuthorityWitnesses(t: TestSuite) =
  ## The witnesses of the **production boundary** of the reservation.
  ##
  ## Every witness here enters through the production entry point, which takes
  ## no location at all: the namespace is the deployment's, resolved once per
  ## invocation from the trusted environment. The witnesses therefore point
  ## `IRONKEEPER_STATE_ROOT` at an invocation-owned directory and then call
  ## the same procedure a production process calls.
  let root = uniqueTempDir("irk-admission-prod-root")
  let previousEnv = getEnv(admissionlock.StateRootEnv)
  admissionlock.resetProductionLockRootForTest()
  putEnv(admissionlock.StateRootEnv, root)

  let wholeDisk = AdmissionIdentity(deviceKey: "8:16", wholeDiskKey: "8:16",
                                    registration: "reg-16",
                                    operation: "surface-read")
  let partition = AdmissionIdentity(deviceKey: "8:17", wholeDiskKey: "8:16",
                                    registration: "reg-17",
                                    operation: "surface-read")
  let sibling = AdmissionIdentity(deviceKey: "8:18", wholeDiskKey: "8:16",
                                  registration: "reg-18",
                                  operation: "surface-read")

  # (1) The production entry point acquires a reservation with no location
  #     argument, and it lands in the deployment's namespace.
  let held = acquireAdmissionLock(wholeDisk)
  t.check("the production entry point acquires a reservation", held.ok)
  if held.ok:
    t.check("the production reservation lives in the deployment namespace",
            admissionlock.lockFilePresent(root, wholeDisk))

    # (2) The whole disk is bound, so a **partition of that disk** is refused
    #     by the production boundary, as is a sibling partition.
    let partitionAttempt = acquireAdmissionLock(partition)
    t.check("a partition of a reserved whole disk is refused", 
            not partitionAttempt.ok and partitionAttempt.conflicting)
    let siblingAttempt = acquireAdmissionLock(sibling)
    t.check("a sibling partition of a reserved whole disk is refused",
            not siblingAttempt.ok and siblingAttempt.conflicting)

    # (3) The published record is **exact**: the file's whole content is the
    #     record this module produces, with no tail of a longer record.
    t.check("the lock record under the held lock is exact",
            admissionlock.lockRecordPresent(root, wholeDisk,
                                            admissionlock.lockRecordBody(wholeDisk)))
    discard releaseAdmissionLock(held.lock)

  # (4) **Truncation**: a reservation taken for a longer record, released, and
  #     then taken for a shorter one must leave exactly the shorter record. The
  #     file keeps its inode, so only truncation removes the previous tail.
  var longForm = wholeDisk
  longForm.operation = "surface-read-with-a-deliberately-long-operation-label"
  let longHeld = acquireAdmissionLock(longForm)
  t.check("the long-record reservation is obtained", longHeld.ok)
  if longHeld.ok:
    discard releaseAdmissionLock(longHeld.lock)
    let shortHeld = acquireAdmissionLock(wholeDisk)
    t.check("the short-record reservation is obtained", shortHeld.ok)
    if shortHeld.ok:
      t.check("a shorter record replaces the longer one exactly",
              admissionlock.lockRecordPresent(
                root, wholeDisk, admissionlock.lockRecordBody(wholeDisk)))
      discard releaseAdmissionLock(shortHeld.lock)

  # (5) The namespace of an invocation is **not overridable**: after it has
  #     been resolved, pointing the environment at another directory does not
  #     move a later reservation of the same invocation.
  let otherRoot = uniqueTempDir("irk-admission-other-root")
  putEnv(admissionlock.StateRootEnv, otherRoot)
  let unrelated = AdmissionIdentity(deviceKey: "8:32", wholeDiskKey: "8:32",
                                    registration: "reg-32",
                                    operation: "surface-read")
  let afterMove = acquireAdmissionLock(unrelated)
  t.check("a reservation is still taken after the environment moved",
          afterMove.ok)
  if afterMove.ok:
    t.check("the reservation stayed in the resolved namespace",
            admissionlock.lockFilePresent(root, unrelated))
    t.check("the reservation did not move to the later environment root",
            not admissionlock.lockFilePresent(otherRoot, unrelated))
    discard releaseAdmissionLock(afterMove.lock)

  admissionlock.resetProductionLockRootForTest()
  if previousEnv.len > 0:
    putEnv(admissionlock.StateRootEnv, previousEnv)
  else:
    delEnv(admissionlock.StateRootEnv)
  removeDir(root)
  removeDir(otherRoot)

proc runSuite*(): int =
  var t = newTestSuite("storage-devicehandle")
  syntheticWidthWitnesses(t)
  mandatoryGeometryWitnesses(t)
  admissionLockWitnesses(t)
  admissionLockCorrectionWitnesses(t)
  admissionAuthorityWitnesses(t)
  when not defined(linux):
    if mandatoryQualification():
      t.check("mandatory kernel qualification needs a Linux runner", false)
    else:
      t.check("the native device-handle witnesses need Linux", true)
  else:
    nativeWitnesses(t)
    nativeGuardLifecycleWitnesses(t)
  return t.finish()

when isMainModule:
  quit(runSuite())
