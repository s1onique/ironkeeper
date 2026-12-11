## The handle-bound device authority.
##
## A pathname is not an authority. Between the evaluation of a device and
## the execution of an operation on it, the pathname can name another
## device: the kernel name can be reused, the device numbers can be reused,
## and a symbolic link can be substituted. A **descriptor** is the only
## object that cannot be substituted behind the back of the caller.
##
## This module therefore owns:
##
##   * the **read-only** acquisition of a block-device descriptor;
##   * the **post-open verification** of that descriptor against the
##     inventory record that was evaluated;
##   * the **lifecycle** of the descriptor: it is owned by exactly one
##     scope, it is closed exactly once, and it is never serialised.
##
## ## The verification
##
## The opened descriptor is inspected through the native block-device ABI
## of `ironkeeper/storage/safety/devapi.nim`: `fstat`, the native
## major/minor extraction, `BLKGETSIZE64`, `BLKGETDISKSEQ`, `BLKSSZGET` and
## `BLKPBSZGET`. The descriptor must refer to the **same registration** as
## the selected inventory record: the same device number **and** the same
## disk sequence number. Major/minor equality alone is never sufficient,
## because the kernel reuses device numbers.
##
## ## The geometry is mandatory
##
## An operation that writes to or reshapes a device cannot be evaluated
## without knowing what it would write to. The capacity and the logical and
## physical sector sizes are therefore **mandatory** observations: an
## unobserved, invalid, contradictory or mismatched value refuses the
## operation. A mandatory quantity is never defaulted, narrowed or
## substituted by a sibling quantity.
##
## A disk sequence number identifies a **registration generation**, not a
## physical drive. The registration identity is therefore associated with
## the persistent identity of the corresponding sysfs record, and the
## association is revalidated. When the disk sequence number is not
## available, the handle is refused and the intrusive policy stays
## **indeterminate**.
##
## ## The platform
##
## The ioctl numbers, the output widths and the major/minor extraction are
## obtained from the **target platform's own headers** through the minimal
## C shim in `devapi.nim`, exactly as `ironkeeper/storage/fsauth.nim` does
## for the open flags. A hardcoded numeric ioctl constant would be wrong on
## at least one of the supported architectures.

import std/[posix, os, tables]

from ironkeeper/storage/fsauth import OCloseOnExec, ONoFollow, OExclusive
from ironkeeper/storage/safety/devapi import NativeAbiObservation,
  observeNativeAbi, isCanonicalDecimal, parseExactDecimal, isPowerOfTwoAtLeast

type
  DeviceHandleIdentity* = object
    ## What the kernel says about the object a descriptor names.
    ##
    ## Every observation carries its own **support flag** and its own
    ## **failure classification**. An observation that failed is never
    ## presented as a value: the value stays empty, and the failure keeps
    ## its own `errno` and its own field name.
    isBlockDevice*: bool
      ## True when the descriptor names a block device.
    major*: string
      ## The major device number, as an exact decimal string.
    minor*: string
      ## The minor device number, as an exact decimal string.
    diskSequence*: string
      ## The disk sequence number, as an exact decimal string.
      ## Empty when the kernel does not support it.
    sizeBytes*: string
      ## The capacity in bytes, as an exact decimal string.
    diskSequenceSupported*: bool
      ## True when the kernel answered the disk sequence query.
    sizeSupported*: bool
      ## True when the kernel answered the capacity query.
    logicalSectorSizeBytes*: string
      ## The logical sector size in bytes, as an exact decimal string.
      ## This is the value of `BLKSSZGET`.
    logicalSectorSizeSupported*: bool
      ## True when the kernel answered the logical sector size query with
      ## the native width the ABI requires.
    physicalSectorSizeBytes*: string
      ## The physical sector size in bytes, as an exact decimal string.
      ## This is the value of `BLKPBSZGET`. `BLKBSZGET` reports the optimal
      ## I/O size of the block layer and is **not** a physical sector size;
      ## no observation of this product is derived from it.
    physicalSectorSizeSupported*: bool
      ## True when the kernel answered the physical sector size query with
      ## the native width the ABI requires.
    sizeWidthBytes*: int
      ## The width, in bytes, of the native type the kernel wrote for the
      ## capacity. Zero when the query failed.
    diskSequenceWidthBytes*: int
      ## The width, in bytes, of the native type the kernel wrote for the
      ## disk sequence number.
    logicalSectorSizeWidthBytes*: int
      ## The width, in bytes, of the native type the kernel wrote for the
      ## logical sector size.
    physicalSectorSizeWidthBytes*: int
      ## The width, in bytes, of the native type the kernel wrote for the
      ## physical sector size.
    errorCode*: cint
      ## The `errno` of the first failed observation, or zero when every
      ## observation succeeded.
    errorField*: string
      ## The name of the observation that failed: `fstat`, `size`,
      ## `disk_sequence`, `logical_sector_size` or `physical_sector_size`.

  GeometryExpectation* = object
    ## The geometry an operation requires the subject to have.
    ##
    ## Every field is **mandatory**: an empty expectation is a refusal, not
    ## an absence of requirement. A caller that cannot state the geometry
    ## it is operating against does not get to run the operation.
    capacityBytes*: string
      ## The exact capacity in bytes.
    logicalSectorSizeBytes*: string
      ## The exact logical sector size in bytes.
    physicalSectorSizeBytes*: string
      ## The exact physical sector size in bytes.

  DeviceHandleState = object
    ## The state of one owned descriptor.
    fd*: cint
      ## The descriptor, or -1 when the handle owns none.
    identity*: DeviceHandleIdentity
      ## What the kernel said about the descriptor.
    path*: string
      ## The path the descriptor was acquired from. It is a label only.

  DeviceHandle* = ref DeviceHandleState
    ## An owned, verified, read-only block-device descriptor.
    ##
    ## The handle is a reference type, so a copy of it shares one
    ## descriptor: the descriptor is closed exactly once, by exactly one
    ## owner. The destructor closes it when the last owner goes out of
    ## scope.

proc unstatedGeometryField*(expectation: GeometryExpectation): string =
  ## The name of the first geometry quantity the operation failed to state,
  ## or the empty text when the operation stated all of them.
  ##
  ## Stating no quantity is not the same as stating a quantity that happens
  ## to be empty: an empty expectation is refused, because the operation then
  ## has no idea what it is about to write to.
  if expectation.capacityBytes.len == 0:
    return "capacity"
  if expectation.logicalSectorSizeBytes.len == 0:
    return "logical sector size"
  if expectation.physicalSectorSizeBytes.len == 0:
    return "physical sector size"
  ""

const
  capacityWidth = sizeof(uint64).int
    ## The width of the native output type of `BLKGETSIZE64`.
  diskSequenceWidth = sizeof(uint64).int
    ## The width of the native output type of `BLKGETDISKSEQ`.
  logicalSectorWidth = sizeof(cint).int
    ## The width of the native output type of `BLKSSZGET`.
  physicalSectorWidth = sizeof(cuint).int
    ## The width of the native output type of `BLKPBSZGET`.

proc identityFromAbi*(observation: NativeAbiObservation): DeviceHandleIdentity =
  ## Project an ABI observation onto the handle identity.
  ##
  ## The projection keeps the **observed widths** so that the evidence and
  ## the qualification can distinguish "the kernel answered with the right
  ## width" from "the buffer was too narrow to hold the answer".
  result.isBlockDevice = observation.isBlockDevice
  result.major = observation.major
  result.minor = observation.minor
  result.sizeBytes = observation.capacity.value
  result.sizeSupported = observation.capacity.observed
  result.sizeWidthBytes = observation.capacity.widthBytes
  result.diskSequence = observation.diskSequence.value
  result.diskSequenceSupported = observation.diskSequence.observed
  result.diskSequenceWidthBytes = observation.diskSequence.widthBytes
  result.logicalSectorSizeBytes = observation.logicalSectorSize.value
  result.logicalSectorSizeSupported = observation.logicalSectorSize.observed
  result.logicalSectorSizeWidthBytes = observation.logicalSectorSize.widthBytes
  result.physicalSectorSizeBytes = observation.physicalSectorSize.value
  result.physicalSectorSizeSupported = observation.physicalSectorSize.observed
  result.physicalSectorSizeWidthBytes = observation.physicalSectorSize.widthBytes
  result.errorCode = observation.firstErrorCode
  result.errorField = observation.firstErrorField

# ---- the isolated answer of a fixture descriptor ---------------------------
#
# A witness of the **granted** guard path needs a descriptor that the kernel
# says is a block device with a particular device number, registration and
# geometry. A build host that owns no such device grants nothing, so the
# consumer-entry boundary of the guard would be unwitnessable and the custody
# of one descriptor over its whole lifetime unmeasurable. This seam supplies
# the **kernel's own ABI answer** for a registered fixture descriptor, and the
# answer is projected by the production projection `identityFromAbi`: what the
# guard verifies is an ordinary identity produced the ordinary way, against the
# ordinary expectations. The seam supplies no ownership conclusion, no report,
# no capability and no verdict. It is compiled only into a build with
# `-d:ironkeeperTestSeams`, and the fixture descriptor is an ordinary open
# file, so the acquisition, the closing and the destructor are real.
when defined(ironkeeperTestSeams):
  type
    SeamDescriptorFixture = object
      observation: NativeAbiObservation
      opens: int
        ## How many times a descriptor of the fixture was acquired.
      closes: int
        ## How many of those descriptors an owner released.
      live: int
        ## How many of them are open right now.
  var seamFixtures = initTable[string, SeamDescriptorFixture]()
  var seamFixturesByFd = initTable[cint, string]()

  proc installSeamDescriptor*(path: string,
                              observation: NativeAbiObservation) =
    ## Register the answer one fixture descriptor gives.
    ##
    ## The answer may be replaced while a descriptor of it is open, which is
    ## what lets a witness observe the **same** descriptor reporting another
    ## registration: the verification then refuses it, exactly as it refuses a
    ## real device that was swapped underneath the acquisition.
    if seamFixtures.hasKey(path):
      seamFixtures[path].observation = observation
    else:
      seamFixtures[path] = SeamDescriptorFixture(observation: observation,
                                                 opens: 0, closes: 0, live: 0)

  proc clearSeamDescriptors*() =
    ## Forget every fixture descriptor.
    seamFixtures.clear()
    seamFixturesByFd.clear()

  proc seamDescriptorOpens*(path: string): int =
    ## How many descriptors of the fixture were acquired, or `-1` when no
    ## fixture is registered for the path.
    if seamFixtures.hasKey(path): seamFixtures[path].opens else: -1

  proc seamDescriptorCloses*(path: string): int =
    ## How many descriptors of the fixture an owner released.
    if seamFixtures.hasKey(path): seamFixtures[path].closes else: -1

  proc seamDescriptorLive*(path: string): int =
    ## How many descriptors of the fixture are open right now. A leak is a
    ## positive number; a descriptor that was never acquired is zero.
    if seamFixtures.hasKey(path): seamFixtures[path].live else: -1

proc seamAnswerFor(fd: cint): tuple[found: bool,
                                    observation: NativeAbiObservation] {.raises: [].} =
  ## The registered answer of one open descriptor, or nothing at all.
  ##
  ## The lookup is total because it is reached from the release path of every
  ## descriptor, including the destructor of a handle: a witness instrument
  ## must never be the thing that raises while an owner is letting go of a
  ## device.
  when defined(ironkeeperTestSeams):
    var path = ""
    for key, value in seamFixturesByFd.pairs:
      if key == fd:
        path = value
        break
    var answer = (found: false, observation: NativeAbiObservation())
    withValue(seamFixtures, path, fixture):
      answer = (found: true, observation: fixture.observation)
    answer
  else:
    # A production build registers nothing, so a descriptor is always asked
    # the kernel itself. The absence of the seam is verified by the production
    # artifact scan, not claimed here.
    (found: false, observation: NativeAbiObservation())

proc seamNoteOpen(fd: cint, path: string) {.raises: [].} =
  ## Record that an acquisition of `path` owns `fd`, when `path` is a
  ## registered fixture descriptor and nothing otherwise.
  when defined(ironkeeperTestSeams):
    var registered = false
    withValue(seamFixtures, path, fixture):
      fixture.opens += 1
      fixture.live += 1
      registered = true
    if registered:
      seamFixturesByFd[fd] = path
  else:
    discard fd
    discard path

proc seamNoteClose(fd: cint) {.raises: [].} =
  ## Record that the owner of `fd` released it.
  when defined(ironkeeperTestSeams):
    var path = ""
    var found = false
    for key, value in seamFixturesByFd.pairs:
      if key == fd:
        path = value
        found = true
        break
    if found:
      seamFixturesByFd.del(fd)
      withValue(seamFixtures, path, fixture):
        fixture.closes += 1
        fixture.live -= 1
  else:
    discard fd


proc close*(handle: DeviceHandle) =
  ## Release the descriptor of a handle.
  ##
  ## The descriptor is closed exactly once: the handle records that it
  ## owns none afterwards, so that a second call does not close a
  ## descriptor that another owner has since acquired.
  if handle != nil and handle.fd >= 0:
    seamNoteClose(handle.fd)
    discard posix.close(handle.fd)
    handle.fd = -1

proc `=destroy`(state: var DeviceHandleState) =
  ## Close the descriptor when the last owner of the handle goes out of scope.
  if state.fd >= 0:
    seamNoteClose(state.fd)
    discard posix.close(state.fd)
    state.fd = -1

proc isOpen*(handle: DeviceHandle): bool =
  ## True when the handle owns an open descriptor.
  ##
  ## A handle that was **transferred** to another owner is set to `nil` by the
  ## owner that gave it up, and a nil handle owns nothing. Answering `false`
  ## for it is the fact about it, not a missing answer.
  handle != nil and handle.fd >= 0

proc identityOfDescriptor*(fd: cint): DeviceHandleIdentity =
  ## Inspect an open descriptor.
  ##
  ## The inspection is made on the **descriptor**, never on a pathname: the
  ## pathname could name another object by the time it is examined.
  ##
  ## Every observation is **independent**: one failed observation never
  ## suppresses another, and a failed observation never yields a value. The
  ## `errno` of the first failure is preserved together with the name of
  ## the field that failed.
  let seam = seamAnswerFor(fd)
  if seam.found:
    # The registered answer of a fixture descriptor in an isolated build. It
    # goes through the same projection as a kernel answer, so the guard sees
    # an identity of the same shape and verifies it the same way.
    return identityFromAbi(seam.observation)
  identityFromAbi(observeNativeAbi(fd))

proc observeHandle*(handle: DeviceHandle): tuple[ok: bool,
                                                identity: DeviceHandleIdentity,
                                                reason: string] =
  ## Inspect the descriptor an open handle currently owns.
  ##
  ## The observation is of the **current** descriptor. A closed handle has
  ## no subject to inspect and is refused rather than reported as an empty
  ## identity.
  if handle == nil or handle.fd < 0:
    return (ok: false, identity: DeviceHandleIdentity(isBlockDevice: false),
            reason: "the handle owns no descriptor")
  let current = identityOfDescriptor(handle.fd)
  if not current.isBlockDevice:
    return (ok: false, identity: current,
            reason: "the opened descriptor is not a block device")
  (ok: true, identity: current, reason: "")

proc acquireReadOnly*(path: string): tuple[ok: bool, handle: DeviceHandle,
                                           reason: string] =
  ## Acquire a read-only descriptor of a block device.
  ##
  ## The descriptor is acquired with `O_RDONLY`, `O_CLOEXEC` and
  ## `O_NOFOLLOW`. `O_EXCL` is **not** used: the exclusive acquisition of a
  ## block device is a separate, explicitly authorised operation, and the
  ## guard never opens a known blocked device merely to observe the
  ## refusal.
  result.handle = DeviceHandle(fd: -1)
  if path.len == 0:
    result.reason = "no device path was given"
    return
  let fd = posix.open(path.cstring, O_RDONLY or OCloseOnExec() or ONoFollow())
  if fd < 0:
    result.reason = "the device " & path & " could not be opened: " &
      osErrorMsg(osLastError())
    return
  result.handle = DeviceHandle(fd: fd, path: path)
  seamNoteOpen(fd, path)
  (ok: true, handle: result.handle, reason: "")

proc acquireExclusive*(path: string): tuple[ok: bool, handle: DeviceHandle,
                                             reason: string,
                                             conflicting: bool] =
  ## Acquire an **exclusive** read-only descriptor of a block device.
  ##
  ## The exclusive acquisition asks the kernel for the exclusive claim on
  ## the device. The kernel refuses it when another holder exists, and the
  ## refusal is **positive conflicting-claim evidence**: it is reported as
  ## `conflicting`.
  ##
  ## Every other failure is classified by its actual meaning and never as
  ## a conflict: a permission failure is an **indeterminate** condition,
  ## not a proof that somebody else owns the device.
  ##
  ## The exclusive acquisition is **not** a universal lock. It does not
  ## establish that every existing nonexclusive user has disappeared, it
  ## does not establish that future nonexclusive or remote activity is
  ## impossible, and it does not replace maintenance coordination.
  result.handle = DeviceHandle(fd: -1)
  result.conflicting = false
  if path.len == 0:
    result.reason = "no device path was given"
    return
  let fd = posix.open(path.cstring, O_RDONLY or OCloseOnExec() or ONoFollow() or
                      OExclusive())
  if fd < 0:
    let code = osLastError()
    result.reason = "the exclusive acquisition of " & path & " failed: " &
      osErrorMsg(code)
    when defined(linux):
      if code == OSErrorCode(EBUSY):
        result.conflicting = true
        result.reason = "the kernel reports a conflicting exclusive claim on " &
          path
    return
  result.handle = DeviceHandle(fd: fd, path: path)
  seamNoteOpen(fd, path)
  (ok: true, handle: result.handle, reason: "", conflicting: false)

proc widthContractOk*(identity: DeviceHandleIdentity): tuple[ok: bool,
                                                            reason: string] =
  ## Check that every observed quantity arrived with the native width the
  ## ABI of the target platform writes.
  ##
  ## A narrower buffer is not a cosmetic defect: the kernel writes past it,
  ## and the high half of the value is lost. The width is therefore part of
  ## the validity of the observation itself, and it is checked before any
  ## comparison of values.
  if identity.sizeSupported and identity.sizeWidthBytes != capacityWidth:
    return (ok: false, reason: "the capacity observation is " &
      $identity.sizeWidthBytes & " byte(s) wide, but the ABI writes " &
      $capacityWidth & " byte(s)")
  if identity.diskSequenceSupported and
      identity.diskSequenceWidthBytes != diskSequenceWidth:
    return (ok: false, reason: "the disk sequence observation is " &
      $identity.diskSequenceWidthBytes & " byte(s) wide, but the ABI writes " &
      $diskSequenceWidth & " byte(s)")
  if identity.logicalSectorSizeSupported and
      identity.logicalSectorSizeWidthBytes != logicalSectorWidth:
    return (ok: false, reason: "the logical sector size observation is " &
      $identity.logicalSectorSizeWidthBytes & " byte(s) wide, but the ABI " &
      "writes " & $logicalSectorWidth & " byte(s)")
  if identity.physicalSectorSizeSupported and
      identity.physicalSectorSizeWidthBytes != physicalSectorWidth:
    return (ok: false, reason: "the physical sector size observation is " &
      $identity.physicalSectorSizeWidthBytes & " byte(s) wide, but the ABI " &
      "writes " & $physicalSectorWidth & " byte(s)")
  (ok: true, reason: "")

proc mandatoryMatch(observed: bool, observedText: string, expected: string,
                    name: string): tuple[ok: bool, reason: string] =
  ## Compare one **mandatory** observation with what the operation requires.
  ##
  ## An expectation the caller cannot state is a refusal: the absence of a
  ## requirement is never inferred from the absence of a value. A failed
  ## acquisition is never compared, because the text it carries is the
  ## absence of an observation and not a zero value.
  if expected.len == 0 or not isCanonicalDecimal(expected):
    return (ok: false, reason: "the operation states no canonical " & name &
      ", so the subject of the operation cannot be verified")
  if not observed:
    return (ok: false, reason: "the kernel did not report the " & name &
      " of the opened descriptor, so the operation is refused")
  if observedText != expected:
    return (ok: false, reason: "the opened descriptor reports the " & name &
      " " & observedText & " and not the expected " & expected)
  (ok: true, reason: "")

proc sectorSizeValue*(identity: DeviceHandleIdentity, field: string): uint64 =
  ## The numeric value of one observed sector size, or zero when the
  ## observation is not a usable sector size.
  let text = (if field == "logical": identity.logicalSectorSizeBytes
              else: identity.physicalSectorSizeBytes)
  let observed = (if field == "logical": identity.logicalSectorSizeSupported
                  else: identity.physicalSectorSizeSupported)
  if not observed:
    return 0
  let parsed = parseExactDecimal(text)
  if not parsed.ok or not isPowerOfTwoAtLeast(parsed.value, 512'u64):
    return 0
  parsed.value

proc geometryConsistent*(identity: DeviceHandleIdentity): tuple[ok: bool,
                                                               reason: string] =
  ## Check that the observed geometry is internally consistent.
  ##
  ## Two contradictory observations of one descriptor mean that the
  ## registration changed underneath the acquisition or that a quantity was
  ## acquired through the wrong ABI. Neither case may be resolved by
  ## choosing one of the values.
  let capacity = parseExactDecimal(identity.sizeBytes)
  if not capacity.ok or capacity.value == 0:
    return (ok: false, reason: "the observed capacity " & identity.sizeBytes &
      " is not a positive byte count")
  let logical = sectorSizeValue(identity, "logical")
  let physical = sectorSizeValue(identity, "physical")
  if logical == 0:
    return (ok: false, reason: "the observed logical sector size " &
      identity.logicalSectorSizeBytes & " is not a power of two of at least " &
      "512 bytes")
  if physical == 0:
    return (ok: false, reason: "the observed physical sector size " &
      identity.physicalSectorSizeBytes & " is not a power of two of at least " &
      "512 bytes")
  if physical < logical:
    return (ok: false, reason: "the observed physical sector size " &
      $physical & " is below the observed logical sector size " & $logical)
  if capacity.value mod logical != 0:
    return (ok: false, reason: "the observed capacity " & $capacity.value &
      " is not a whole number of logical sectors of " & $logical & " byte(s)")
  (ok: true, reason: "")

proc verifyRegistration*(identity: DeviceHandleIdentity, expectedMajor: string,
                        expectedMinor: string, expectedDiskSequence: string,
                        expectedGeometry: GeometryExpectation): tuple[
                        ok: bool, reason: string] =
  ## Verify that an inspected descriptor names the expected registration and
  ## carries the geometry the operation requires.
  ##
  ## The verification refuses an object that is not a block device, an
  ## object whose device number differs, an object whose disk sequence
  ## number differs or is unavailable, and an object whose capacity or
  ## sector sizes differ from, or are not the canonical observations of,
  ## what the operation requires.
  ##
  ## A value whose acquisition **failed** is never compared: the observation
  ## carries its own support flag, and an unsupported observation is a
  ## refusal, not a match.
  if not identity.isBlockDevice:
    return (ok: false, reason: "the opened descriptor is not a block device")
  let widths = widthContractOk(identity)
  if not widths.ok:
    return (ok: false, reason: widths.reason)
  if identity.major.len == 0 or identity.minor.len == 0 or
      not isCanonicalDecimal(identity.major) or
      not isCanonicalDecimal(identity.minor):
    return (ok: false, reason: "the opened descriptor reports no canonical " &
      "device number")
  if identity.major != expectedMajor or identity.minor != expectedMinor:
    return (ok: false, reason: "the opened descriptor names the device " &
      identity.major & ":" & identity.minor &
      " and not the expected " & expectedMajor & ":" & expectedMinor)
  if expectedDiskSequence.len == 0:
    return (ok: false, reason: "the selected device has no disk sequence " &
      "number, so its registration cannot be verified")
  if not identity.diskSequenceSupported:
    return (ok: false, reason: "the kernel does not report a disk sequence " &
      "number, so the registration cannot be verified")
  if identity.diskSequence != expectedDiskSequence:
    return (ok: false, reason: "the opened descriptor names the registration " &
      identity.diskSequence & " and not the expected " & expectedDiskSequence)
  let capacity = mandatoryMatch(identity.sizeSupported, identity.sizeBytes,
                                expectedGeometry.capacityBytes, "capacity")
  if not capacity.ok:
    return (ok: false, reason: capacity.reason)
  let logical = mandatoryMatch(identity.logicalSectorSizeSupported,
                               identity.logicalSectorSizeBytes,
                               expectedGeometry.logicalSectorSizeBytes,
                               "logical sector size")
  if not logical.ok:
    return (ok: false, reason: logical.reason)
  let physical = mandatoryMatch(identity.physicalSectorSizeSupported,
                                identity.physicalSectorSizeBytes,
                                expectedGeometry.physicalSectorSizeBytes,
                                "physical sector size")
  if not physical.ok:
    return (ok: false, reason: physical.reason)
  ## The observed quantities must also be consistent with each other: a
  ## geometry that contradicts itself cannot belong to the registration
  ## that the capacity suggests.
  let geometry = geometryConsistent(identity)
  if not geometry.ok:
    return (ok: false, reason: geometry.reason)
  (ok: true, reason: "")

proc verifyHandle*(handle: DeviceHandle, expectedMajor: string,
                   expectedMinor: string, expectedDiskSequence: string,
                   expectedGeometry: GeometryExpectation): tuple[ok: bool,
                                                                reason: string] =
  ## Verify that an open descriptor names the expected registration.
  ##
  ## The verification inspects the **current descriptor**: it never trusts
  ## the identity that the handle cached when it was acquired. A
  ## descriptor that was closed, replaced or invalidated since the
  ## acquisition is therefore refused here.
  if handle == nil or handle.fd < 0:
    return (ok: false, reason: "the handle owns no descriptor")
  let current = identityOfDescriptor(handle.fd)
  verifyRegistration(current, expectedMajor, expectedMinor,
                     expectedDiskSequence, expectedGeometry)
