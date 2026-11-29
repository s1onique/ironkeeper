## The filesystem-authority primitives of the evidence boundary.
##
## The evidence bundle must be written **inside the directory that the
## export owns**, and the ownership of that directory must be the
## **kernel's**, not a comparison of pathnames. A pathname can be
## replaced between two operations; a directory handle cannot.
##
## This module therefore exposes the three handle-bound operations that
## the evidence export needs:
##
##   * `openDirectory` - open a directory and obtain a **handle** to it;
##   * `mkdirAt` - create a directory **relative to a handle**;
##   * `openAt` - create or open a file **relative to a handle**;
##   * `renameAt` - publish a file **relative to a handle**.
##
## Every operation reports the errno of a failure, so that the caller can
## distinguish a **name collision** (`EEXIST`) from every other error.
## Only a collision is ever retried.
##
## The module is the only place that names the platform constants that
## the standard library of Nim does not export.
##
## ## The constants come from the target platform
##
## The numeric values of `O_DIRECTORY`, `O_NOFOLLOW` and `O_CLOEXEC` are
## **architecture specific**: on Linux `O_DIRECTORY` is `0x10000` on amd64
## and `0x4000` on arm64. A hardcoded table of those numbers is therefore
## wrong by construction on at least one supported architecture, and the
## predecessor shipped exactly such a table - with the value of `O_PATH`
## under the name of `O_DIRECTORY`, which accepts a regular file.
##
## The constants are therefore **obtained from the target platform's own
## headers** through a minimal C shim: the C compiler resolves the macros
## of the platform that it compiles for, so the value is correct on every
## architecture by construction.

import std/[os, posix, strutils]

{.emit: """
#include <fcntl.h>

/* The open flags of the target platform, taken from its own headers. */
static int irk_fs_flag_directory(void) { return O_DIRECTORY; }
static int irk_fs_flag_nofollow(void) { return O_NOFOLLOW; }
static int irk_fs_flag_cloexec(void) { return O_CLOEXEC; }
static int irk_fs_flag_exclusive(void) { return O_EXCL; }
""".}

proc c_flag_directory(): cint {.importc: "irk_fs_flag_directory", nodecl.}
proc c_flag_nofollow(): cint {.importc: "irk_fs_flag_nofollow", nodecl.}
proc c_flag_cloexec(): cint {.importc: "irk_fs_flag_cloexec", nodecl.}
proc c_flag_exclusive(): cint {.importc: "irk_fs_flag_exclusive", nodecl.}

proc OExclusive*(): cint =
  ## The flag that requests the exclusive claim on a block device.
  ##
  ## The value is the one of the **target platform**: `O_EXCL` of
  ## `<fcntl.h>`. It is never a hardcoded number.
  ##
  ## The flag is only used where an explicit guarded acquisition is
  ## authorised. It is never used to open a known blocked device merely to
  ## demonstrate that the exclusive acquisition fails.
  c_flag_exclusive()

proc ODirectory*(): cint =
  ## The flag that requires the opened object to be a directory.
  ##
  ## The value is the one of the **target platform**: `O_DIRECTORY` of
  ## `<fcntl.h>`. It is never a hardcoded number.
  c_flag_directory()

proc ONoFollow*(): cint =
  ## The flag that refuses to follow a symbolic link.
  ##
  ## The value is the one of the **target platform**: `O_NOFOLLOW` of
  ## `<fcntl.h>`.
  c_flag_nofollow()

proc OCloseOnExec*(): cint =
  ## The flag that closes the descriptor on `execve`.
  ##
  ## The value is the one of the **target platform**: `O_CLOEXEC` of
  ## `<fcntl.h>`.
  c_flag_cloexec()

proc c_openat(dirfd: cint, path: cstring, flags: cint, mode: Mode): cint
  {.importc: "openat", header: "<fcntl.h>".}
proc c_mkdirat(dirfd: cint, path: cstring, mode: Mode): cint
  {.importc: "mkdirat", header: "<sys/stat.h>".}
proc c_renameat(olddirfd: cint, oldpath: cstring, newdirfd: cint,
                newpath: cstring): cint
  {.importc: "renameat", header: "<stdio.h>".}
proc c_linkat(olddirfd: cint, oldpath: cstring, newdirfd: cint,
              newpath: cstring, flags: cint): cint
  {.importc: "linkat", header: "<unistd.h>".}
proc c_unlinkat(dirfd: cint, path: cstring, flags: cint): cint
  {.importc: "unlinkat", header: "<unistd.h>".}
proc c_fstatat(dirfd: cint, path: cstring, info: ptr Stat,
               flags: cint): cint
  {.importc: "fstatat", header: "<sys/stat.h>".}
var c_at_symlink_nofollow {.importc: "AT_SYMLINK_NOFOLLOW",
                          header: "<fcntl.h>".}: cint

type
  FsResult* = object
    ## The outcome of one handle-bound filesystem operation.
    ok*: bool
    fd*: cint
      ## The descriptor of the operation, when it opened one.
    errorCode*: cint
      ## The errno of the failure, or zero when the operation succeeded.

proc isDirectoryDescriptor*(fd: cint): bool =
  ## True when the descriptor refers to a directory.
  ##
  ## The check is made with `fstat` on the **descriptor**, not on a
  ## pathname: the pathname could name another object by the time it is
  ## examined, the descriptor cannot.
  var st: Stat
  if posix.fstat(fd, st) != 0:
    return false
  posix.S_ISDIR(st.st_mode)

proc isCloseOnExec*(fd: cint): bool =
  ## True when the descriptor carries the close-on-exec flag.
  ##
  ## The flag is read back from the kernel with `fcntl(F_GETFD)`, so the
  ## answer is the state of the descriptor and not the state of an
  ## intention.
  let flags = posix.fcntl(fd, F_GETFD)
  if flags < 0:
    return false
  (flags and FD_CLOEXEC) == FD_CLOEXEC

proc openRootDirectory*(): FsResult =
  ## Open the root directory of the filesystem.
  ##
  ## The root is the anchor of the **component-wise** resolution of an
  ## absolute path: every component is opened relative to the handle of
  ## its parent, so no component can be replaced by a symbolic link
  ## between two operations.
  let fd = posix.open("/".cstring, O_RDONLY or ODirectory() or ONoFollow() or
                      OCloseOnExec())
  if fd < 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: fd, errorCode: 0)

proc openDirectory*(path: string): FsResult =
  ## Open a directory and obtain a **handle** to it.
  ##
  ## The directory is opened with `O_DIRECTORY`, so that a regular file
  ## is refused, and with `O_NOFOLLOW`, so that a symbolic link is
  ## refused as well. The flags are the ones of the **target platform**.
  ##
  ## The opened object is then **verified** with `fstat`: a descriptor
  ## that does not refer to a directory is closed and refused. The
  ## caller therefore holds the authority over the directory itself, and
  ## every later operation is relative to the handle.
  let fd = posix.open(path.cstring, O_RDONLY or ODirectory() or ONoFollow() or
                      OCloseOnExec())
  if fd < 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  if not isDirectoryDescriptor(fd):
    discard posix.close(fd)
    return FsResult(ok: false, fd: -1, errorCode: OSErrorCode(ENOTDIR).cint)
  FsResult(ok: true, fd: fd, errorCode: 0)

proc mkdirAt*(dirfd: cint, name: string, mode: Mode): FsResult =
  ## Create one directory relative to a directory handle.
  let rc = c_mkdirat(dirfd, name.cstring, mode)
  if rc != 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: -1, errorCode: 0)

proc openAt*(dirfd: cint, name: string, flags: cint, mode: Mode): FsResult =
  ## Open or create one file relative to a directory handle.
  let fd = c_openat(dirfd, name.cstring, flags, mode)
  if fd < 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: fd, errorCode: 0)

proc renameAt*(dirfd: cint, oldName: string, newName: string): FsResult =
  ## Rename one file relative to a directory handle.
  ##
  ## The rename is atomic: the target name either refers to the old
  ## file or to the new one, never to a partially written file.
  ##
  ## The rename **replaces** an existing destination. It is therefore
  ## not the primitive for a publication that must not overwrite; see
  ## `linkAt`.
  let rc = c_renameat(dirfd, oldName.cstring, dirfd, newName.cstring)
  if rc != 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: -1, errorCode: 0)

proc linkAt*(dirfd: cint, oldName: string, newName: string): FsResult =
  ## Publish one file under a new name, relative to a directory handle.
  ##
  ## The publication is a **hard link**, which the kernel creates only
  ## when the destination name does **not** exist. An existing
  ## destination is therefore never overwritten: the kernel reports
  ## `EEXIST` and the caller keeps the destination.
  ##
  ## The link is atomic: the published name refers to the complete
  ## file from the moment it exists. A reader therefore never observes
  ## a partially written manifest.
  let rc = c_linkat(dirfd, oldName.cstring, dirfd, newName.cstring, 0)
  if rc != 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: -1, errorCode: 0)

proc unlinkAt*(dirfd: cint, name: string): FsResult =
  ## Remove one name relative to a directory handle.
  let rc = c_unlinkat(dirfd, name.cstring, 0)
  if rc != 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: -1, errorCode: 0)

proc directoryIdentityAt*(dirfd: cint, name: string): tuple[ok: bool,
                                                          dev: int64,
                                                          ino: int64] =
  ## The identity of the directory that a name names inside a directory
  ## handle.
  ##
  ## The identity is the device number and the inode number. It is used
  ## to **compare** two observations of the same directory: a directory
  ## that was replaced between two operations has another identity.
  ##
  ## The name is examined with `AT_SYMLINK_NOFOLLOW`, so a symbolic link
  ## is never followed to the directory that it points at.
  var st: Stat
  if c_fstatat(dirfd, name.cstring, addr st, c_at_symlink_nofollow) != 0:
    return (ok: false, dev: 0, ino: 0)
  if not posix.S_ISDIR(st.st_mode):
    return (ok: false, dev: 0, ino: 0)
  (ok: true, dev: int64(st.st_dev), ino: int64(st.st_ino))

proc descriptorIdentity*(fd: cint): tuple[ok: bool, dev: int64, ino: int64] =
  ## The identity of the object that a descriptor names.
  var st: Stat
  if posix.fstat(fd, st) != 0:
    return (ok: false, dev: 0, ino: 0)
  (ok: true, dev: int64(st.st_dev), ino: int64(st.st_ino))

proc openComponent*(dirfd: cint, name: string): FsResult =
  ## Open one path component relative to a directory handle.
  ##
  ## The component is opened with `O_DIRECTORY` and `O_NOFOLLOW`, so a
  ## symbolic link in place of a directory component is refused.
  openAt(dirfd, name, O_RDONLY or ODirectory() or ONoFollow(), Mode(0))

proc openDirectoryComponents*(path: string): FsResult =
  ## Open a directory by resolving its path **component by component**.
  ##
  ## The resolution starts at the root and opens every component
  ## relative to the handle of its parent, with `O_NOFOLLOW`. A
  ## symbolic link in place of a directory component is therefore
  ## refused, and a component cannot be replaced between two
  ## operations: the authority is the handle of the parent, never a
  ## pathname.
  ##
  ## The returned descriptor is the **last** component; the descriptors
  ## of the intermediate components are closed again.
  if path.len == 0 or path[0] != '/':
    return FsResult(ok: false, fd: -1, errorCode: OSErrorCode(EINVAL).cint)
  # The path is **canonicalised** first, so that a symbolic link in the
  # path is resolved exactly once, by the kernel, and the component-wise
  # resolution below never has to cross a link.
  var buffer: array[4096, char]
  let resolved = posix.realpath(path.cstring, cast[cstring](addr buffer[0]))
  if resolved.isNil:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  let canonical = $resolved
  let root = openRootDirectory()
  if not root.ok:
    return root
  var current = root.fd
  var owned = false
  try:
    for part in canonical.split('/'):
      if part.len == 0:
        continue
      let next = openComponent(current, part)
      if not next.ok:
        # The descriptor that is open at this moment belongs to this
        # scope: it is the root descriptor on the first iteration and a
        # component descriptor afterwards. It is closed before the
        # failure is reported.
        discard posix.close(current)
        return FsResult(ok: false, fd: -1, errorCode: next.errorCode)
      # The descriptor of the previous component is released **before**
      # the new one takes its place. The root descriptor is released on
      # the first iteration: it is owned by this scope like every other
      # component descriptor, and it is never leaked.
      if owned:
        discard posix.close(current)
      else:
        discard posix.close(root.fd)
      current = next.fd
      owned = true
    if not isDirectoryDescriptor(current):
      discard posix.close(current)
      return FsResult(ok: false, fd: -1, errorCode: OSErrorCode(ENOTDIR).cint)
    FsResult(ok: true, fd: current, errorCode: 0)
  except:
    if owned:
      discard posix.close(current)
    else:
      discard posix.close(root.fd)
    raise
