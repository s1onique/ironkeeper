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
## The opened descriptor is inspected with `fstat`, with the native
## major/minor extraction, with `BLKGETDISKSEQ` and with `BLKGETSIZE64`.
## The descriptor must refer to the **same registration** as the selected
## inventory record: the same device number **and** the same disk sequence
## number. Major/minor equality alone is never sufficient, because the
## kernel reuses device numbers.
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
## The ioctl numbers and the major/minor extraction are obtained from the
## **target platform's own headers** through a minimal C shim, exactly as
## `ironkeeper/storage/fsauth.nim` does for the open flags. A hardcoded
## numeric ioctl constant would be wrong on at least one of the supported
## architectures.

import std/[posix, os]

from ironkeeper/storage/fsauth import OCloseOnExec, ONoFollow, OExclusive

when defined(linux):
  {.emit: """
  #include <sys/ioctl.h>
  #include <sys/stat.h>
  #include <linux/fs.h>
  #include <sys/sysmacros.h>
  #include <errno.h>

  /* The ioctl numbers of the target platform, taken from its own headers.
   *
   * Every wrapper receives an **explicit output pointer** and returns the
   * `errno` of the failure. The errno is captured **inside** the C call,
   * at the boundary of the failure, so that no later library call can
   * change it before it is observed.
   *
   * A wrapper never writes its output when it fails. An initialised zero
   * is therefore never a kernel observation: it is the absence of one. */
  static int irk_blkgetsize64(int fd, unsigned long long *out) {
    unsigned long long value = 0;
    if (ioctl(fd, BLKGETSIZE64, &value) != 0) { return errno; }
    *out = value;
    return 0;
  }
  static int irk_blkgetdiskseq(int fd, unsigned long long *out) {
    unsigned long long value = 0;
    if (ioctl(fd, BLKGETDISKSEQ, &value) != 0) { return errno; }
    *out = value;
    return 0;
  }
  static int irk_blksszget(int fd, unsigned short *out) {
    unsigned short value = 0;
    if (ioctl(fd, BLKSSZGET, &value) != 0) { return errno; }
    *out = value;
    return 0;
  }
  static int irk_blkbszget(int fd, unsigned short *out) {
    unsigned short value = 0;
    if (ioctl(fd, BLKBSZGET, &value) != 0) { return errno; }
    *out = value;
    return 0;
  }
  static unsigned int irk_dev_major(unsigned long rdev) {
    return gnu_dev_major((dev_t)rdev);
  }
  static unsigned int irk_dev_minor(unsigned long rdev) {
    return gnu_dev_minor((dev_t)rdev);
  }
  """.}

  proc c_blkgetsize64(fd: cint, outPtr: ptr uint64): cint
    {.importc: "irk_blkgetsize64", nodecl.}
  proc c_blkgetdiskseq(fd: cint, outPtr: ptr uint64): cint
    {.importc: "irk_blkgetdiskseq", nodecl.}
  proc c_blksszget(fd: cint, outPtr: ptr uint16): cint
    {.importc: "irk_blksszget", nodecl.}
  proc c_blkbszget(fd: cint, outPtr: ptr uint16): cint
    {.importc: "irk_blkbszget", nodecl.}
  proc c_dev_major(rdev: culong): cuint {.importc: "irk_dev_major", nodecl.}
  proc c_dev_minor(rdev: culong): cuint {.importc: "irk_dev_minor", nodecl.}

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
    sectorSizeBytes*: string
      ## The logical sector size in bytes, as an exact decimal string.
    sectorSizeSupported*: bool
      ## True when the kernel answered the logical sector size query.
    blockSizeBytes*: string
      ## The physical block size in bytes, as an exact decimal string.
    blockSizeSupported*: bool
      ## True when the kernel answered the physical block size query.
    errorCode*: cint
      ## The `errno` of the first failed observation, or zero when every
      ## observation succeeded.
    errorField*: string
      ## The name of the observation that failed: `fstat`, `size`,
      ## `disk_sequence`, `sector_size` or `block_size`.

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

proc close*(handle: DeviceHandle) =
  ## Release the descriptor of a handle.
  ##
  ## The descriptor is closed exactly once: the handle records that it
  ## owns none afterwards, so that a second call does not close a
  ## descriptor that another owner has since acquired.
  if handle != nil and handle.fd >= 0:
    discard posix.close(handle.fd)
    handle.fd = -1

proc `=destroy`(state: var DeviceHandleState) =
  ## Close the descriptor when the last owner of the handle goes out of scope.
  if state.fd >= 0:
    discard posix.close(state.fd)
    state.fd = -1

proc isOpen*(handle: DeviceHandle): bool =
  ## True when the handle owns an open descriptor.
  handle.fd >= 0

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
  result.isBlockDevice = false
  result.diskSequenceSupported = false
  result.sizeSupported = false
  result.sectorSizeSupported = false
  result.blockSizeSupported = false
  result.errorCode = 0
  result.errorField = ""
  var st: Stat
  if posix.fstat(fd, st) != 0:
    result.errorCode = osLastError().cint
    result.errorField = "fstat"
    return
  if not posix.S_ISBLK(st.st_mode):
    return
  result.isBlockDevice = true
  when defined(linux):
    let rdev = cast[culong](st.st_rdev)
    result.major = $c_dev_major(rdev)
    result.minor = $c_dev_minor(rdev)
    var size: uint64 = 0
    let sizeErr = c_blkgetsize64(fd, addr size)
    if sizeErr == 0:
      result.sizeSupported = true
      result.sizeBytes = $size
    elif result.errorCode == 0:
      result.errorCode = sizeErr
      result.errorField = "size"
    var seq: uint64 = 0
    let seqErr = c_blkgetdiskseq(fd, addr seq)
    if seqErr == 0:
      result.diskSequenceSupported = true
      result.diskSequence = $seq
    elif result.errorCode == 0:
      result.errorCode = seqErr
      result.errorField = "disk_sequence"
    var sector: uint16 = 0
    let sectorErr = c_blksszget(fd, addr sector)
    if sectorErr == 0:
      result.sectorSizeSupported = true
      result.sectorSizeBytes = $sector
    elif result.errorCode == 0:
      result.errorCode = sectorErr
      result.errorField = "sector_size"
    var physBlock: uint16 = 0
    let blockErr = c_blkbszget(fd, addr physBlock)
    if blockErr == 0:
      result.blockSizeSupported = true
      result.blockSizeBytes = $physBlock
    elif result.errorCode == 0:
      result.errorCode = blockErr
      result.errorField = "block_size"
  else:
    result.major = $st.st_rdev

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
  (ok: true, handle: result.handle, reason: "", conflicting: false)

proc verifyRegistration*(identity: DeviceHandleIdentity, expectedMajor: string,
                        expectedMinor: string,
                        expectedDiskSequence: string,
                        expectedSizeBytes: string = ""): tuple[ok: bool,
                                                              reason: string] =
  ## Verify that an inspected descriptor names the expected registration.
  ##
  ## The verification refuses an object that is not a block device, an
  ## object whose device number differs, and an object whose disk sequence
  ## number differs or is unavailable.
  ##
  ## A value whose acquisition **failed** is never compared: the
  ## observation carries its own support flag, and an unsupported
  ## observation is a refusal, not a match.
  if not identity.isBlockDevice:
    return (ok: false, reason: "the opened descriptor is not a block device")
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
  if expectedSizeBytes.len > 0:
    if not identity.sizeSupported:
      return (ok: false, reason: "the kernel did not report the capacity of " &
        "the opened descriptor, so its geometry cannot be verified")
    if identity.sizeBytes != expectedSizeBytes:
      return (ok: false, reason: "the opened descriptor reports the capacity " &
        identity.sizeBytes & " and not the expected " & expectedSizeBytes)
  (ok: true, reason: "")

proc verifyHandle*(handle: DeviceHandle, expectedMajor: string,
                   expectedMinor: string,
                   expectedDiskSequence: string,
                   expectedSizeBytes: string = ""): tuple[ok: bool,
                                                         reason: string] =
  ## Verify that an open descriptor names the expected registration.
  ##
  ## The verification inspects the **current descriptor**: it never trusts
  ## the identity that the handle cached when it was acquired. A
  ## descriptor that was closed, replaced or invalidated since the
  ## acquisition is therefore refused here.
  if handle.fd < 0:
    return (ok: false, reason: "the handle owns no descriptor")
  let current = identityOfDescriptor(handle.fd)
  verifyRegistration(current, expectedMajor, expectedMinor,
                     expectedDiskSequence, expectedSizeBytes)
