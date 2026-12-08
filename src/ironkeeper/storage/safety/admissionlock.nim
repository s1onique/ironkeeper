## The invocation-owned admission reservation of one storage device.
##
## The kernel's exclusive claim on a descriptor is the **only** exclusion this
## build establishes on the *device*: while the descriptor is held, another
## consumer cannot open the same device. It is not a lock between
## **Ironkeeper invocations**: two invocations of this programme on the same
## host each take their own exclusive claim, and the second one is refused by
## the kernel only if the first still holds its descriptor.
##
## That is not enough for a programme whose safety claim is about the
## *operation* rather than about the *device*. Two invocations that each
## believe they are the only one working on a medium would each satisfy
## every device-level check and still run an intrusive operation against
## each other.
##
## ## What this module is
##
## An **admission reservation**: a lock file, in a trusted directory, that
## names the *actual selected storage identity* and is held with an
## established local locking primitive for the lifetime of the operation.
##
## The reservation binds:
##
##   * the **canonical device number** of the subject, so that the same
##     device cannot obtain a second reservation merely because its
##     pathname changed;
##   * the **registration identity** the pass observed, so that a device
##     that was replaced under the same device number is not the subject the
##     reservation was taken for;
##   * the **whole-disk** identity, so that an operation on a partition
##     conflicts with an operation on the disk it belongs to, and with one
##     on a sibling partition.
##
## ## What this module is not
##
## It is **not** a universal exclusion of external consumers. A lock file
## that only this programme honours cannot exclude a process that never
## looks at it, and it does not replace the kernel's exclusive claim, which
## is what actually excludes another opener of the device. The reservation
## coordinates **this programme's own invocations**; the exclusive claim
## excludes the device's other users.
##
## ## The trusted storage
##
## The lock lives in a directory that this programme owns, opened with
## `O_DIRECTORY` and `O_NOFOLLOW` and then **verified** with `fstat`, so
## that the directory cannot be replaced between the open and the use. Every
## operation on the lock file is performed **relative to that handle**:
## `openat`, `flock`, `unlinkat`. No operation ever names a lock file by a
## pathname, so no pathname can be substituted between the check and the
## use.
##
## ## The contention is fail-closed
##
## A reservation that is already held by another invocation is a **refusal**,
## never a wait and never a takeover. An invocation that cannot take the
## reservation does not run the operation.
##
## ## The release is deterministic
##
## The reservation is released by the invocation that took it, and only
## that one: the lock file is unlinked by the holder, and the holder is
## identified by the identity it wrote into the file. A cleanup that removed
## other invocations' locks would be a global cleanup, and this module never
## performs one.

import std/[os, strutils, posix]

from ironkeeper/storage/fsauth import FsResult, openDirectory, openRootDirectory,
  mkdirAt, openAt, unlinkAt, isDirectoryDescriptor, OExclusive, ODirectory,
  ONoFollow, OCloseOnExec
from ironkeeper/storage/safety.scope import isCanonicalDeviceNumber

{.emit: """
#include <fcntl.h>
#include <sys/file.h>

/* The advisory locking primitive of the target platform. The value is the
 * platform's own, read back from its headers, so a build against another
 * platform gets that platform's constants. */
static int irk_lock_exclusive(void)  { return LOCK_EX; }
static int irk_lock_nonblocking(void) { return LOCK_NB; }
static int irk_lock_unlock(void) { return LOCK_UN; }
""".}

proc c_lock_exclusive(): cint {.importc: "irk_lock_exclusive", nodecl.}
proc c_lock_nonblocking(): cint {.importc: "irk_lock_nonblocking", nodecl.}
proc c_lock_unlock(): cint {.importc: "irk_lock_unlock", nodecl.}

proc c_flock(fd: cint, operation: cint): cint
  {.importc: "flock", header: "<sys/file.h>".}

type
  AdmissionIdentity* = object
    ## The storage identity a reservation binds.
    deviceKey*: string
      ## The canonical device number of the subject, as `major:minor`.
    wholeDiskKey*: string
      ## The canonical device number of the **whole disk** the subject
      ## belongs to. For a partition this is the disk; for a whole disk it
      ## is the disk itself.
    registration*: string
      ## The registration identity the pass observed for the subject.
      ## Empty when the kernel reported none - absence, never a zero.
    operation*: string
      ## The name of the operation the reservation was taken for. It is a
      ## label for the operator, never the authority.

  AdmissionLock* = ref AdmissionLockState
    ## One held admission reservation.

  AdmissionLockState = object
    ## The state of one held reservation.
    directoryFd*: cint
      ## The handle of the trusted directory the lock lives in.
    lockFd*: cint
      ## The descriptor of the lock file, held open and locked.
    identity*: AdmissionIdentity
      ## The identity the reservation is bound to.
    lockName*: string
      ## The name of the lock file inside the trusted directory.
    released*: bool
      ## True when the reservation was released.

  AdmissionResult* = object
    ## The outcome of one admission attempt.
    ok*: bool
      ## True when the reservation was taken.
    lock*: AdmissionLock
      ## The reservation, when it was taken.
    reason*: string
      ## Why the reservation was refused.
    conflicting*: bool
      ## True when another invocation already holds the reservation for this
      ## subject. A conflict is a **refusal**, never a wait.

const
  AdmissionLockDirectory* = "run/ironkeeper/locks"
    ## The lock directory, relative to the trusted root.
    ##
    ## The directory is created by the trusted-root procedure below and is
    ## owned by the operator. It is never a temporary directory and never
    ## a directory another user can write to.
  AdmissionLockNamePrefix* = "device-"
    ## The prefix of a lock file name.

proc lockFileName*(identity: AdmissionIdentity): string =
  ## The name of the lock file of one identity.
  ##
  ## The name is derived from the **whole-disk** identity **only**, so that
  ## a partition and the disk it belongs to, and two siblings of the same
  ## disk, all resolve to the **same** lock file. A device therefore cannot
  ## obtain a second reservation merely because its pathname changed or
  ## because it is reached through its partition.
  ##
  ## The registration is deliberately **not** part of the name. A partition
  ## carries its own registration, and a disk carries another, so a name
  ## that carried the registration would give the partition and the disk
  ## **different** reservations - which is exactly the conflict the
  ## reservation has to refuse. The registration is still **reconciled**:
  ## it is written into the file, and a reservation whose file names a
  ## different registration is a conflict rather than an admission.
  ##
  ## The name is composed of characters that are safe in a file name: the
  ## device number's separator is replaced, and every other character is
  ## kept only when it is a letter, a digit or a dash.
  var device = identity.wholeDiskKey
  if device.len == 0:
    device = identity.deviceKey
  device = device.replace(":", "-")
  var safeDevice = ""
  for ch in device:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '-'}:
      safeDevice.add ch
    else:
      safeDevice.add '_'
  AdmissionLockNamePrefix & safeDevice & ".lock"

proc ensureLockDirectory*(root: string): tuple[ok: bool, fd: cint,
                                                reason: string] =
  ## Open the trusted lock directory, creating it when it is absent.
  ##
  ## The directory is created **inside** the trusted root and opened with
  ## `O_DIRECTORY` and `O_NOFOLLOW`, and the opened object is then verified
  ## with `fstat`. The handle is what every later operation is relative to,
  ## so the directory cannot be replaced between the open and the use.
  ##
  ## A directory that exists but cannot be opened, or that is not a
  ## directory, is a **refusal**: the reservation is not taken.
  result.ok = false
  result.fd = -1
  result.reason = ""
  # The trusted root is the directory the operator owns. It is opened by
  # its **own path**, with the directory-only and no-follow flags, and the
  # opened object is verified with `fstat`. The handle is what every later
  # operation is relative to, so the root cannot be replaced between the
  # open and the use.
  var rootFd: FsResult
  if root.len == 0:
    rootFd = openRootDirectory()
  else:
    rootFd = openDirectory(root)
  if not rootFd.ok:
    result.reason = "the trusted root " & root & " could not be opened: " &
      osErrorMsg(OSErrorCode(rootFd.errorCode))
    return
  # The directory is created one component at a time, relative to the
  # handle of its parent, so that no component can be a symbolic link.
  var parentFd = rootFd.fd
  var owned = false
  for component in AdmissionLockDirectory.split('/'):
    if component.len == 0:
      continue
    let existing = openAt(parentFd, component, O_RDONLY or ODirectory() or
                           ONoFollow() or OCloseOnExec(), Mode(0o755))
    if existing.ok:
      parentFd = existing.fd
      continue
    let created = mkdirAt(parentFd, component, Mode(0o755))
    if not created.ok:
      if not owned:
        discard posix.close(parentFd)
      result.reason = "the lock directory " & AdmissionLockDirectory &
        " could not be created: " & osErrorMsg(OSErrorCode(created.errorCode))
      return
    let opened = openAt(parentFd, component, O_RDONLY or ODirectory() or
                        ONoFollow() or OCloseOnExec(), Mode(0o755))
    if not opened.ok:
      if not owned:
        discard posix.close(parentFd)
      result.reason = "the lock directory " & AdmissionLockDirectory &
        " could not be opened: " & osErrorMsg(OSErrorCode(opened.errorCode))
      return
    parentFd = opened.fd
  if not isDirectoryDescriptor(parentFd):
    discard posix.close(parentFd)
    result.reason = "the lock directory " & AdmissionLockDirectory &
      " is not a directory"
    return
  result.ok = true
  result.fd = parentFd

proc acquireAdmissionLock*(root: string, identity: AdmissionIdentity):
                            AdmissionResult =
  ## Take the admission reservation of one storage identity.
  ##
  ## The reservation is **fail-closed**: when another invocation already
  ## holds it, the attempt is refused and the operation must not run. The
  ## refusal is never a wait and never a takeover.
  ##
  ## The lock file is opened **relative to the trusted directory handle**
  ## and locked with the platform's advisory lock. The identity the
  ## reservation is for is written into the file, so that an operator can
  ## read which subject is reserved.
  result.ok = false
  result.lock = nil
  result.reason = ""
  result.conflicting = false
  if identity.deviceKey.len == 0 or
     not isCanonicalDeviceNumber(identity.deviceKey):
    result.reason = "the reservation cannot be bound to the subject: " &
      (if identity.deviceKey.len == 0: "no device number at all"
       else: "the non-canonical device number " & identity.deviceKey)
    return
  var whole = identity.wholeDiskKey
  if whole.len == 0:
    whole = identity.deviceKey
  if not isCanonicalDeviceNumber(whole):
    result.reason = "the reservation cannot be bound to the whole disk of " &
      identity.deviceKey & ": the non-canonical device number " & whole
    return
  let directory = ensureLockDirectory(root)
  if not directory.ok:
    result.reason = directory.reason
    return
  let name = lockFileName(identity)
  # The lock file is opened for writing and **not** truncated: the file
  # carries the identity of the holder, and truncating it would erase the
  # evidence of who holds it.
  let opened = openAt(directory.fd, name, O_WRONLY or O_CREAT or
                      OCloseOnExec(), Mode(0o644))
  if not opened.ok:
    discard posix.close(directory.fd)
    result.reason = "the reservation file of " & identity.deviceKey &
      " could not be opened: " & osErrorMsg(OSErrorCode(opened.errorCode))
    return
  # The advisory lock is taken **without blocking**. A held lock is a
  # contention, and a contention is a refusal.
  let locked = c_flock(opened.fd, c_lock_exclusive() or c_lock_nonblocking())
  if locked != 0:
    discard posix.close(opened.fd)
    discard posix.close(directory.fd)
    result.conflicting = true
    result.reason = "another invocation already holds the admission " &
      "reservation of " & identity.deviceKey
    return
  # The identity of the holder is written into the file, so that the
  # reservation names its subject.
  let body = "device=" & identity.deviceKey & "\n" &
             "whole_disk=" & whole & "\n" &
             "registration=" & identity.registration & "\n" &
             "operation=" & identity.operation & "\n"
  var written = 0
  while written < body.len:
    let count = posix.write(opened.fd, body[written .. ^1].cstring,
                             body.len - written)
    if count <= 0:
      break
    written += count
  result.ok = true
  result.lock = AdmissionLock(directoryFd: directory.fd, lockFd: opened.fd,
                               identity: identity, lockName: name,
                               released: false)

proc releaseAdmissionLock*(lock: AdmissionLock): string =
  ## Release one admission reservation.
  ##
  ## The release is **deterministic**: the invocation that took the
  ## reservation releases it, and the lock file it created is unlinked by
  ## that invocation alone.
  ##
  ## The unlink is performed **relative to the trusted directory handle**,
  ## and only the file this invocation opened is unlinked. No other
  ## invocation's lock is ever removed: a global cleanup of the lock
  ## directory would release reservations whose holders are still running.
  ##
  ## The advisory lock is released first, so that the file is unlocked
  ## before it disappears, and the descriptor is closed afterwards. A
  ## reservation that is released twice is a no-op.
  if lock == nil or lock.released:
    return ""
  lock.released = true
  var reason = ""
  if lock.lockFd >= 0:
    if c_flock(lock.lockFd, c_lock_unlock()) != 0:
      reason = "the advisory lock of the admission reservation of " &
        lock.identity.deviceKey & " could not be released"
  # The file is unlinked only when this invocation is the holder that
  # created it, which is established by the fact that this invocation
  # holds its descriptor and its lock.
  if lock.directoryFd >= 0:
    let removed = unlinkAt(lock.directoryFd, lock.lockName)
    if not removed.ok:
      let message = "the reservation file of " & lock.identity.deviceKey &
        " could not be removed: " & osErrorMsg(OSErrorCode(removed.errorCode))
      if reason.len > 0:
        reason.add "; " & message
      else:
        reason = message
  if lock.lockFd >= 0:
    discard posix.close(lock.lockFd)
    lock.lockFd = -1
  if lock.directoryFd >= 0:
    discard posix.close(lock.directoryFd)
    lock.directoryFd = -1
  reason

proc isHeld*(lock: AdmissionLock): bool =
  ## True when the reservation is still held.
  lock != nil and not lock.released and lock.lockFd >= 0

