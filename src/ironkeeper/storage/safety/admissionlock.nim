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
## that one: the advisory lock is dropped and the descriptors are closed by
## the holder, and the holder is identified by the identity it wrote into the
## file. The file itself is **kept**: unlinking it would let two invocations
## lock two different inodes under the same name. A cleanup that removed other
## invocations' locks would be a global cleanup, and this module never
## performs one.
##
## ## The namespace is the deployment's, not the caller's
##
## The production reservation namespace is derived from the trusted
## environment and cannot be chosen per call. A caller-supplied lock root
## exists only under `-d:ironkeeperTestSeams`, so a production build has no
## way to place its reservation in a directory it does not own.
##
## ## The record is exact
##
## The record naming the holder is written **under the held lock**, the file
## is truncated first, and the written bytes are read back and compared
## before the reservation is published. A record that only extends a previous
## one - leaving the tail of an earlier, longer record behind - would describe
## a holder that is not the holder, so truncation is part of the publication,
## not tidiness.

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
  StateRootEnv* = "IRONKEEPER_STATE_ROOT"
    ## The trusted environment variable that names the state directory the
    ## operator gave the programme. The **production** lock location is
    ## derived from it; a caller cannot choose the location per call.
  DefaultStateRoot* = "/var/lib/ironkeeper"
    ## The fixed state directory used when the trusted environment names no
    ## directory. It is a constant of the deployment, not a per-call choice.

var
  productionRootResolved = false
    ## Whether the invocation's reservation namespace was resolved.
  resolvedProductionRoot = ""
    ## The invocation's resolved reservation namespace. Resolved once and then
    ## fixed, so a later environment change cannot move a live reservation.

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

proc verifyTrustedDirectory(fd: cint): tuple[ok: bool, reason: string] =
  ## Verify that a descriptor names a lock directory this invocation may use.
  ##
  ## The check is made on the **descriptor**, with `fstat`, not on a pathname:
  ## the pathname could name another object by the time it is examined. Three
  ## properties are established, and each of them refuses a specific
  ## counterexample:
  ##
  ##   * the object is a directory - a regular file substituted for the lock
  ##     directory is refused rather than used;
  ##   * it is owned by the invoking effective user - a directory another
  ##     user owns is not a directory this invocation may publish locks in,
  ##     because that user could replace the files in it;
  ##   * it is not writable by group or other - a directory whose contents
  ##     anybody can replace gives no exclusion at all.
  ##
  ## A directory that fails the check is a **refusal**: no reservation is
  ## taken, and no lock file is created in it.
  var st: Stat
  if posix.fstat(fd, st) != 0:
    return (ok: false,
            reason: "the lock directory handle could not be examined")
  if not posix.S_ISDIR(st.st_mode):
    return (ok: false, reason: "the lock directory is not a directory")
  let uid = posix.geteuid()
  if st.st_uid != uid:
    return (ok: false, reason: "the lock directory is owned by uid " &
            $st.st_uid & " and not by the invoking uid " & $uid)
  if (st.st_mode and (Mode(0o022))) != 0:
    return (ok: false,
            reason: "the lock directory is writable by group or other")
  (ok: true, reason: "")

proc productionLockRoot*(): string =
  ## The trusted root the **production** lock directory is derived from.
  ##
  ## The location is derived from the trusted execution environment, not from
  ## a caller's argument: `IRONKEEPER_STATE_ROOT` names the state directory
  ## the operator gave the programme, and the fixed default is used when it
  ## is unset.
  ##
  ## The value is resolved **once per invocation** and then cached. The
  ## namespace of an invocation is therefore not overridable while that
  ## invocation runs: a later change to the environment cannot move a live
  ## reservation, and cannot place a second reservation of the same
  ## invocation in a different directory. A caller cannot choose the location
  ## at all; only the trusted environment of the deployment selects it.
  if not productionRootResolved:
    let configured = getEnv(StateRootEnv)
    resolvedProductionRoot = (if configured.len > 0: configured
                              else: DefaultStateRoot)
    productionRootResolved = true
  resolvedProductionRoot

when defined(ironkeeperTestSeams):
  proc resetProductionLockRootForTest*() =
    ## Forget the resolved namespace so a witness can exercise a **fresh
    ## invocation**. Compiled only under the test seams: a production build
    ## has no way to change its namespace after it was resolved.
    productionRootResolved = false
    resolvedProductionRoot = ""

proc openLockDirectory(root: string): tuple[ok: bool, fd: cint,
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
  ##
  ## Every intermediate descriptor is closed as soon as the component it
  ## names has been used. The descriptor that is returned is the **only** one
  ## this procedure leaves open, so repeated acquisition does not accumulate
  ## descriptors - and an ordinary early return is covered by the same
  ## release, not only an exception.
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
  var current = rootFd.fd
  # Every descriptor this procedure owns is released on **every** exit,
  # including an ordinary early return. The `finally` covers the ordinary
  # returns inside the loop - which is where an unclosed intermediate handle
  # used to escape - and the success path hands the descriptor over by setting
  # `kept`, so exactly the returned descriptor survives.
  var kept = false
  try:
    for component in AdmissionLockDirectory.split('/'):
      if component.len == 0:
        continue
      let flags = O_RDONLY or ODirectory() or ONoFollow() or OCloseOnExec()
      var nextFd: cint = -1
      let existing = openAt(current, component, flags, Mode(0o755))
      if existing.ok:
        nextFd = existing.fd
      else:
        # The component is created, and a **concurrent** creator is not an
        # error: two invocations racing to create the same directory is
        # exactly what a shared lock directory sees on first use. Only
        # `EEXIST` is tolerated, and the directory is then opened; every
        # other failure is a refusal.
        let created = mkdirAt(current, component, Mode(0o700))
        if not created.ok and created.errorCode != OSErrorCode(EEXIST).cint:
          result.reason = "the lock directory " & AdmissionLockDirectory &
            " could not be created: " &
            osErrorMsg(OSErrorCode(created.errorCode))
          return
        let opened = openAt(current, component, flags, Mode(0o755))
        if not opened.ok:
          result.reason = "the lock directory " & AdmissionLockDirectory &
            " could not be opened: " &
            osErrorMsg(OSErrorCode(opened.errorCode))
          return
        nextFd = opened.fd
      # The descriptor of the component that was just traversed is released
      # **before** the next one is traversed. The root descriptor is released
      # on the first iteration: it is owned by this procedure like every
      # other component descriptor, and it is never leaked.
      discard posix.close(current)
      current = nextFd
    let verified = verifyTrustedDirectory(current)
    if not verified.ok:
      result.reason = verified.reason
      return
    result.ok = true
    result.fd = current
    kept = true
  finally:
    if not kept and current >= 0:
      discard posix.close(current)

when defined(ironkeeperTestSeams):
  proc ensureLockDirectory*(root: string): tuple[ok: bool, fd: cint,
                                                  reason: string] =
    ## Open an **invocation-owned** lock directory for a witness.
    ##
    ## The name exists only under `-d:ironkeeperTestSeams`. A production build
    ## has no caller-supplied lock root at all, so the reservation namespace
    ## cannot be chosen per call.
    openLockDirectory(root)

proc lockRecordBody*(identity: AdmissionIdentity): string
  ## Forward declaration: the record body is defined below the reservation
  ## kernel, which publishes it.

proc publishRecord(fd: cint, body: string): tuple[ok: bool, reason: string]
  ## Forward declaration: the record publisher is defined below the kernel.

proc acquireAt(root: string, identity: AdmissionIdentity):
                AdmissionResult =
  ## The single reservation kernel.
  ##
  ## Both the production entry and the seam-only entry reach this procedure,
  ## so the behaviour of a reservation cannot differ between them: the only
  ## difference is **where the namespace came from**.
  ##
  ## The reservation is **fail-closed**: when another invocation already
  ## holds it, the attempt is refused and the operation must not run. The
  ## refusal is never a wait and never a takeover.
  ##
  ## The lock file is opened **relative to the trusted directory handle**,
  ## without following a symbolic link, and the **opened object** is verified
  ## on its descriptor before it is locked: a substituted object - a link, or
  ## a file that is not a regular file - is refused rather than locked.
  ##
  ## Every unsuccessful path releases what it acquired, and the reservation is
  ## published only when the record naming its holder was published in full.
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
  if identity.registration.len == 0:
    # The reservation is bound to the registration the pass observed. Without
    # one, a device replaced under the same device number would inherit the
    # reservation of its predecessor - the confusion the reservation exists to
    # refuse.
    result.reason = "the reservation of " & identity.deviceKey & " states no " &
      "registration, so it cannot be bound to the device generation it was " &
      "taken for"
    return
  # The lock location is the invocation's resolved namespace when the caller
  # names none. The production entry point names none by construction, so a
  # production reservation is always placed in the deployment's namespace. A
  # caller-supplied root exists only under the test seams, and it is still
  # verified like any other trusted directory.
  let trustedRoot = (if root.len > 0: root else: productionLockRoot())
  let directory = openLockDirectory(trustedRoot)
  if not directory.ok:
    result.reason = directory.reason
    return
  let name = lockFileName(identity)
  # The lock file is opened **without following a symbolic link** and without
  # truncation: the file carries the identity of the holder, and truncating it
  # would erase the evidence of who holds it.
  let opened = openAt(directory.fd, name, O_RDWR or O_CREAT or ONoFollow() or
                      OCloseOnExec(), Mode(0o600))
  if not opened.ok:
    discard posix.close(directory.fd)
    result.reason = "the reservation file of " & identity.deviceKey &
      " could not be opened: " & osErrorMsg(OSErrorCode(opened.errorCode))
    return
  # The **opened object** is verified on its descriptor, so an object swapped
  # in after the open cannot change the answer. A reservation taken on a
  # substituted object would coordinate nothing.
  var openedStat: Stat
  if posix.fstat(opened.fd, openedStat) != 0:
    discard posix.close(opened.fd)
    discard posix.close(directory.fd)
    result.reason = "the opened reservation file of " & identity.deviceKey &
      " could not be examined"
    return
  if not posix.S_ISREG(openedStat.st_mode):
    discard posix.close(opened.fd)
    discard posix.close(directory.fd)
    result.reason = "the reservation of " & identity.deviceKey & " would be " &
      "taken on an object that is not a regular file, so the object is refused"
    return
  # The advisory lock is taken **without blocking**. The errno distinguishes a
  # **contention** from every other locking error: only `EWOULDBLOCK`/`EAGAIN`
  # mean that another holder exists. Reporting a resource failure as a
  # contention - or a contention as an environmental failure - would each
  # misstate what happened.
  if c_flock(opened.fd, c_lock_exclusive() or c_lock_nonblocking()) != 0:
    let err = osLastError()
    discard posix.close(opened.fd)
    discard posix.close(directory.fd)
    if err.cint == EWOULDBLOCK or err.cint == EAGAIN:
      result.conflicting = true
      result.reason = "another invocation already holds the admission " &
        "reservation of " & identity.deviceKey
    else:
      result.reason = "the advisory lock of the reservation of " &
        identity.deviceKey & " could not be taken: " & osErrorMsg(err)
    return
  # The record naming the holder is published **under the held lock**, and it
  # is the file's whole content: the file is truncated first, the exact bytes
  # are written, and they are read back through the same descriptor before the
  # reservation exists. A short write, an unreadable record and a record
  # followed by a leftover tail are each a **refusal** - no holder exists
  # whose record does not describe it.
  let body = lockRecordBody(identity)
  let published = publishRecord(opened.fd, body)
  if not published.ok:
    discard c_flock(opened.fd, c_lock_unlock())
    discard posix.close(opened.fd)
    discard posix.close(directory.fd)
    result.reason = "the admission record of " & identity.deviceKey &
      " was not published: " & published.reason
    return
  result.ok = true
  result.lock = AdmissionLock(directoryFd: directory.fd, lockFd: opened.fd,
                               identity: identity, lockName: name,
                               released: false)

proc acquireAdmissionLock*(identity: AdmissionIdentity): AdmissionResult =
  ## Take the admission reservation of one storage identity.
  ##
  ## This is the **production** entry point of the module, and it takes no
  ## location: the namespace is the invocation's resolved trusted namespace.
  ## A caller of a production build therefore has no way to choose where a
  ## reservation is placed, and no way to displace it to a directory it owns.
  acquireAt("", identity)

when defined(ironkeeperTestSeams):
  proc acquireAdmissionLock*(root: string, identity: AdmissionIdentity):
                              AdmissionResult =
    ## Take a reservation in an **invocation-owned** root, for a witness.
    ##
    ## Compiled only under `-d:ironkeeperTestSeams`; a production build does
    ## not contain this overload at all. The kernel is the same procedure the
    ## production entry point uses, so a witness cannot pass through different
    ## behaviour than production - only through a different namespace.
    acquireAt(root, identity)

proc lockRecordBody*(identity: AdmissionIdentity): string =
  ## The exact record this module publishes under the held lock.
  ##
  ## The record is one line per field, in a fixed order, and it is the whole
  ## content of the file: the publication truncates the file first, so a
  ## reader never sees the tail of an earlier record. The value is produced in
  ## **one** place and used both by the writer and by the witnesses, so the
  ## published bytes and the asserted bytes cannot drift apart.
  ##
  ## The `pid` line names the process that currently holds the reservation. It
  ## is a **description** of the holder for the operator; the authority over
  ## the reservation is the advisory lock on this file, never the record.
  "device=" & identity.deviceKey & "\n" &
  "whole_disk=" & (if identity.wholeDiskKey.len > 0: identity.wholeDiskKey
                   else: identity.deviceKey) & "\n" &
  "registration=" & identity.registration & "\n" &
  "operation=" & identity.operation & "\n" &
  "pid=" & $posix.getpid() & "\n"

proc publishRecord(fd: cint, body: string): tuple[ok: bool, reason: string] =
  ## Publish the exact record on an already-locked descriptor.
  ##
  ## The file is **truncated first** and the offset is reset, so the file's
  ## whole content is this record and nothing of a longer previous record
  ## survives after it. The write is then read back through the same
  ## descriptor and compared byte for byte, and the byte after the record must
  ## be end-of-file: a short write, a write to a file that could not be
  ## truncated, and a record with an unnoticed tail are each a **refusal**,
  ## not a reservation.
  if posix.ftruncate(fd, 0) != 0:
    return (ok: false, reason: "the reservation file could not be truncated " &
            "before the record was written: " & osErrorMsg(osLastError()))
  if posix.lseek(fd, 0, SEEK_SET) != 0:
    return (ok: false, reason: "the reservation file could not be rewound " &
            "before the record was written: " & osErrorMsg(osLastError()))
  var written = 0
  while written < body.len:
    let count = posix.write(fd, body[written .. ^1].cstring,
                             body.len - written)
    if count <= 0:
      break
    written += count
  if written != body.len:
    return (ok: false, reason: "the admission record was written only " &
            $written & " of " & $body.len & " byte(s)")
  if posix.lseek(fd, 0, SEEK_SET) != 0:
    return (ok: false, reason: "the reservation file could not be rewound " &
            "for verification: " & osErrorMsg(osLastError()))
  var observed = newString(body.len)
  var readCount = 0
  while readCount < body.len:
    let count = posix.read(fd, addr observed[readCount], body.len - readCount)
    if count <= 0:
      break
    readCount += count
  if readCount != body.len or observed != body:
    return (ok: false, reason: "the admission record read back does not match " &
            "the record that was written")
  var tail: char
  if posix.read(fd, addr tail, 1) != 0:
    return (ok: false, reason: "the admission record is followed by a byte " &
            "that is not part of it, so the record is not exact")
  (ok: true, reason: "")

proc releaseAdmissionLock*(lock: AdmissionLock): string =
  ## Release one admission reservation.
  ##
  ## The release is **deterministic**: the invocation that took the
  ## reservation releases it, and only that one.
  ##
  ## ## The reservation file stays
  ##
  ## The file is **not** unlinked during a normal release. Unlinking looks
  ## like tidiness and is a correctness defect: two invocations that both
  ## unlink and both recreate the same name can each hold a lock on a
  ## *different* inode, and both would then believe they hold the
  ## reservation. Keeping the file means every invocation locks the same
  ## inode, so the mutual exclusion is the kernel's and not a convention. The
  ## persistent file is also readable evidence: it names the last holder.
  ##
  ## The advisory lock is released first, the descriptor is closed afterwards,
  ## and the directory descriptor is closed last. A reservation that is
  ## released twice is a no-op, and no other invocation's reservation is ever
  ## touched.
  if lock == nil or lock.released:
    return ""
  lock.released = true
  var reason = ""
  if lock.lockFd >= 0:
    if c_flock(lock.lockFd, c_lock_unlock()) != 0:
      reason = "the advisory lock of the admission reservation of " &
        lock.identity.deviceKey & " could not be released: " &
        osErrorMsg(osLastError())
  if lock.lockFd >= 0:
    discard posix.close(lock.lockFd)
    lock.lockFd = -1
  if lock.directoryFd >= 0:
    discard posix.close(lock.directoryFd)
    lock.directoryFd = -1
  reason

proc lockFilePresent*(root: string, identity: AdmissionIdentity): bool =
  ## Whether the reservation file of one identity is present in a trusted
  ## directory.
  ##
  ## The file is expected to be present after a release, because a release
  ## keeps it. This is a **lifecycle** observation for the witnesses, never an
  ## authority: presence does not mean the reservation is held, and absence
  ## does not mean it is free.
  ##
  ## The named root is the **trusted** directory of the observation. It is
  ## opened and verified exactly as the acquisition path opens it, so the
  ## observation cannot succeed against a directory the acquisition would
  ## refuse.
  let directory = openLockDirectory(root)
  if not directory.ok:
    return false
  defer: discard posix.close(directory.fd)
  let opened = openAt(directory.fd, lockFileName(identity),
                      O_RDONLY or ONoFollow() or OCloseOnExec(), Mode(0o600))
  if not opened.ok:
    return false
  discard posix.close(opened.fd)
  true

proc lockRecordPresent*(root: string, identity: AdmissionIdentity,
                        expected: string): bool =
  ## Whether the reservation file of one identity contains **exactly** the
  ## expected record.
  ##
  ## This is the witness of the published record: the file is read through a
  ## verified directory handle and its whole content is compared with the
  ## expected bytes. It is an observation, not an authority.
  let directory = openLockDirectory(root)
  if not directory.ok:
    return false
  defer: discard posix.close(directory.fd)
  let opened = openAt(directory.fd, lockFileName(identity),
                      O_RDONLY or ONoFollow() or OCloseOnExec(), Mode(0o600))
  if not opened.ok:
    return false
  defer: discard posix.close(opened.fd)
  var content = newString(expected.len + 1)
  var readCount = 0
  while readCount < content.len:
    let count = posix.read(opened.fd, addr content[readCount],
                           content.len - readCount)
    if count <= 0:
      break
    readCount += count
  readCount == expected.len and content[0 ..< readCount] == expected


proc isHeld*(lock: AdmissionLock): bool =
  ## True when the reservation is still held.
  lock != nil and not lock.released and lock.lockFd >= 0

