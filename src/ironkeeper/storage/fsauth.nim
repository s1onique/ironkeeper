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

import std/[os, posix]

const
  AtFdcwd* = -2
    ## The descriptor that means "the current working directory".
  ONoFollow* =
    when defined(macos): 0x100
    else: 0x20000
      ## The flag that refuses to follow a symbolic link.
  ODirectory* =
    when defined(macos): 0x100000
    else: 0x200000
      ## The flag that requires the opened object to be a directory.
  OCloseOnExec* =
    when defined(macos): 0x1000000
    else: 0x80000
      ## The flag that closes the descriptor on `execve`.

proc c_openat(dirfd: cint, path: cstring, flags: cint, mode: Mode): cint
  {.importc: "openat", header: "<fcntl.h>".}
proc c_mkdirat(dirfd: cint, path: cstring, mode: Mode): cint
  {.importc: "mkdirat", header: "<sys/stat.h>".}
proc c_renameat(olddirfd: cint, oldpath: cstring, newdirfd: cint,
                newpath: cstring): cint
  {.importc: "renameat", header: "<stdio.h>".}

type
  FsResult* = object
    ## The outcome of one handle-bound filesystem operation.
    ok*: bool
    fd*: cint
      ## The descriptor of the operation, when it opened one.
    errorCode*: cint
      ## The errno of the failure, or zero when the operation succeeded.

proc openDirectory*(path: string): FsResult =
  ## Open a directory and obtain a **handle** to it.
  ##
  ## The directory is opened with `O_DIRECTORY`, so that a regular file
  ## is refused, and with `O_NOFOLLOW`, so that a symbolic link is
  ## refused as well. The caller therefore holds the authority over the
  ## directory itself, and every later operation is relative to the
  ## handle.
  let fd = posix.open(path.cstring, O_RDONLY or ODirectory or ONoFollow or
                      OCloseOnExec)
  if fd < 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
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
  let rc = c_renameat(dirfd, oldName.cstring, dirfd, newName.cstring)
  if rc != 0:
    return FsResult(ok: false, fd: -1, errorCode: osLastError().cint)
  FsResult(ok: true, fd: -1, errorCode: 0)
