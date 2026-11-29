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

  /* The ioctl numbers of the target platform, taken from its own headers. */
  static unsigned long irk_blkgetsize64(void) { return BLKGETSIZE64; }
  static unsigned long irk_blkgetdiskseq(void) { return BLKGETDISKSEQ; }
  static unsigned int irk_dev_major(unsigned long rdev) {
    return gnu_dev_major((dev_t)rdev);
  }
  static unsigned int irk_dev_minor(unsigned long rdev) {
    return gnu_dev_minor((dev_t)rdev);
  }
  """.}

  proc c_blkgetsize64(): culong {.importc: "irk_blkgetsize64", nodecl.}
  proc c_blkgetdiskseq(): culong {.importc: "irk_blkgetdiskseq", nodecl.}
  proc c_dev_major(rdev: culong): cuint {.importc: "irk_dev_major", nodecl.}
  proc c_dev_minor(rdev: culong): cuint {.importc: "irk_dev_minor", nodecl.}

  proc c_ioctl(fd: cint, request: culong): cint
    {.importc: "ioctl", header: "<sys/ioctl.h>".}

type
  DeviceHandleIdentity* = object
    ## What the kernel says about the object a descriptor names.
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
  result.isBlockDevice = false
  result.diskSequenceSupported = false
  var st: Stat
  if posix.fstat(fd, st) != 0:
    return
  if not posix.S_ISBLK(st.st_mode):
    return
  result.isBlockDevice = true
  when defined(linux):
    let rdev = cast[culong](st.st_rdev)
    result.major = $c_dev_major(rdev)
    result.minor = $c_dev_minor(rdev)
    var size: uint64 = 0
    if c_ioctl(fd, c_blkgetsize64()) == 0:
      var raw: uint64 = 0
      copyMem(addr raw, addr size, sizeof(raw))
      result.sizeBytes = $raw
    var seq: uint32 = 0
    if c_ioctl(fd, c_blkgetdiskseq()) == 0:
      result.diskSequenceSupported = true
      result.diskSequence = $seq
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
                        expectedDiskSequence: string): tuple[ok: bool,
                                                          reason: string] =
  ## Verify that an inspected descriptor names the expected registration.
  ##
  ## The verification refuses an object that is not a block device, an
  ## object whose device number differs, and an object whose disk sequence
  ## number differs or is unavailable.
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
  (ok: true, reason: "")

proc verifyHandle*(handle: DeviceHandle, expectedMajor: string,
                   expectedMinor: string,
                   expectedDiskSequence: string): tuple[ok: bool,
                                                         reason: string] =
  ## Verify that an opened descriptor names the expected registration.
  ##
  ## The verification refuses a descriptor that is not a block device, a
  ## descriptor whose device number differs, and a descriptor whose disk
  ## sequence number differs or is unavailable.
  if handle.fd < 0:
    return (ok: false, reason: "the handle owns no descriptor")
  verifyRegistration(handle.identity, expectedMajor, expectedMinor,
                     expectedDiskSequence)
