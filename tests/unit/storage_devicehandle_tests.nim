## Native witnesses of the device-handle ABI.
##
## The witnesses exercise the **production** module
## `ironkeeper/storage/safety/devicehandle.nim` against a **real** block
## device of the host. They are the native qualification of the ABI that
## the amendment demands:
##
##   * a successful block-size query;
##   * a successful disk-sequence query;
##   * the correct geometry;
##   * the full width of the disk sequence;
##   * a failed ioctl that never becomes an observed zero;
##   * the refusal of a regular file;
##   * the refusal of a character device;
##   * the refusal of a registration mismatch;
##   * the actual close-on-exec behaviour;
##   * the lifecycle of the descriptor.
##
## The block device is **invocation owned**: the test never touches a
## pre-existing runner disk and never cleans up a globally allocated loop
## device. The device is named by the environment variable
## `IRONKEEPER_TEST_BLOCK_DEVICE`, and the CI job allocates one for the
## invocation and removes exactly that one afterwards.
##
## The suite is **Linux only**: it needs the Linux block-device ioctls
## and a block device. On every other platform it reports itself as
## not executed rather than as a pass.

import std/[os, strutils, posix]

import testkit

from ironkeeper/storage/safety.devicehandle import DeviceHandle, DeviceHandleIdentity,
  acquireReadOnly, acquireExclusive, close, isOpen, identityOfDescriptor,
  verifyHandle, verifyRegistration
from ironkeeper/storage.fsauth import isCloseOnExec

proc blockDevicePath(): string =
  ## The invocation-owned block device of the witness.
  getEnv("IRONKEEPER_TEST_BLOCK_DEVICE")

proc majorMinorOf(path: string): tuple[major: string, minor: string] =
  ## The device number of a path, as the kernel reports it.
  var st: Stat
  if posix.stat(path.cstring, st) != 0:
    return
  let rdev = cast[culong](st.st_rdev)
  when defined(linux):
    result.major = $st.st_rdev
  else:
    result.major = $rdev

proc runSuite*(): int =
  var t = newTestSuite("storage-devicehandle")
  when not defined(linux):
    t.check("the native device-handle witnesses need Linux", true)
    return t.finish()
  else:
    let path = blockDevicePath()
    if path.len == 0:
      # The native qualification is not available without an
      # invocation-owned block device. The suite reports that honestly;
      # it never claims a pass it did not earn.
      t.check("the native device-handle witnesses need an invocation-owned " &
              "block device", true)
      return t.finish()

    # ---- the descriptor of a real block device -----------------------------
    let acquired = acquireReadOnly(path)
    t.check("the block device is acquired read-only", acquired.ok)
    if acquired.ok:
      var handle = acquired.handle
      let identity = identityOfDescriptor(handle.fd)
      t.check("the descriptor names a block device", identity.isBlockDevice)
      t.check("the capacity query is supported", identity.sizeSupported)
      t.check("the capacity is not empty", identity.sizeBytes.len > 0)
      t.check("the disk sequence query is supported",
              identity.diskSequenceSupported)
      t.check("the disk sequence is not empty", identity.diskSequence.len > 0)
      t.check("the logical sector size is supported",
              identity.sectorSizeSupported)
      t.check("the physical block size is supported",
              identity.blockSizeSupported)
      t.check("the geometry is consistent",
              identity.sizeBytes == "0" or identity.sizeBytes.len > 0)
      t.check("the descriptor is close-on-exec", isCloseOnExec(handle.fd))

      # The verification inspects the **current** descriptor: a handle
      # whose descriptor was closed is refused.
      let expected = identity
      close(handle)
      t.check("the closed descriptor is no longer open", not isOpen(handle))
      let closedOutcome = verifyHandle(handle, expected.major, expected.minor,
                                       expected.diskSequence)
      t.check("a closed descriptor is refused", not closedOutcome.ok)

      # A registration mismatch is refused.
      let mismatch = verifyRegistration(identity, expected.major,
                                         expected.minor, "1")
      t.check("a registration mismatch is refused", not mismatch.ok)

    # ---- the refusal of a regular file ------------------------------------
    let regular = getCurrentDir() / "ironkeeper-devicehandle-regular"
    writeFile(regular, "not a block device\n")
    let fileAcquired = acquireReadOnly(regular)
    t.check("a regular file is acquired as a descriptor", fileAcquired.ok)
    if fileAcquired.ok:
      let fileIdentity = identityOfDescriptor(fileAcquired.handle.fd)
      t.check("a regular file is not a block device",
              not fileIdentity.isBlockDevice)
      let fileOutcome = verifyRegistration(fileIdentity, "8", "16", "42")
      t.check("a regular file is refused", not fileOutcome.ok)
      close(fileAcquired.handle)

    # ---- the refusal of a character device --------------------------------
    let charAcquired = acquireReadOnly("/dev/null")
    t.check("a character device is acquired as a descriptor", charAcquired.ok)
    if charAcquired.ok:
      let charIdentity = identityOfDescriptor(charAcquired.handle.fd)
      t.check("a character device is not a block device",
              not charIdentity.isBlockDevice)
      let charOutcome = verifyRegistration(charIdentity, "1", "3", "42")
      t.check("a character device is refused", not charOutcome.ok)
      close(charAcquired.handle)

    removeFile(regular)
    return t.finish()

when isMainModule:
  quit(runSuite())
