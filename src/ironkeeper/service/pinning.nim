## The pinned worker executable of one job.
##
## ## Why a job does not run `/usr/local/bin/ironkeeper`
##
## A job that is in flight, or recoverable, is bound to an **implementation**.
## `/usr/local/bin/ironkeeper` is a path an upgrade overwrites in place, so a
## job that named it would silently change implementation underneath itself -
## and a checkpoint written by one build would be read by another.
##
## The worker is therefore run from a **content-addressed** copy:
## `<state>/executables/<sha256>/ironkeeper`. The digest is the name, so a
## different build is a different directory and can never replace this one.
## The copy is published atomically and synchronised, and an existing pin is
## **verified** and never rewritten.
##
## The module owns files and their integrity. It runs nothing.

import std/[json, os, posix, strutils]

from ironkeeper/service/atomic import ensureDirectory, publishDurable,
  syncDirectory, syncFile, utcNow
from ironkeeper/storage/evidence import sha256Hex

const
  ExecutablesDirectoryName* = "executables"
    ## The directory of pinned worker executables.
  PinnedFileName* = "ironkeeper"
    ## The name of the pinned executable inside its digest directory.
  PinRecordFileName* = "pin.json"
    ## The record that names what was pinned, by which build.
  PinnedExecutableLimitBytes* = 512 * 1024 * 1024

type
  PinOutcome* = object
    ## What pinning one executable established.
    ok*: bool
    path*: string
      ## The pinned path the unit must execute.
    digest*: string
      ## The SHA-256 of the pinned bytes.
    reason*: string

func executablesDirectory*(stateDirectory: string): string =
  ## The directory of pinned executables of one state directory.
  stateDirectory / ExecutablesDirectoryName

func pinnedExecutablePath*(stateDirectory, digest: string): string =
  ## The pinned path of one executable digest.
  executablesDirectory(stateDirectory) / digest / PinnedFileName

proc digestOfFile*(path: string):
                   tuple[ok: bool, digest: string, reason: string] =
  ## The SHA-256 of one file, under a bounded size.
  if not fileExists(path):
    return (false, "", "the file " & path & " does not exist")
  try:
    if getFileSize(path) > PinnedExecutableLimitBytes.int64:
      return (false, "", "the file " & path & " exceeds the digest bound")
    (true, sha256Hex(readFile(path)), "")
  except CatchableError, OSError:
    (false, "", "the file " & path & " could not be read for its digest")

proc verifyPinned*(path, digest: string): tuple[ok: bool, reason: string] =
  ## Whether a pinned executable still has the digest it was pinned under.
  if digest.len != 64:
    return (false, "the recorded digest is not a SHA-256")
  if not fileExists(path):
    return (false, "the pinned executable " & path & " does not exist")
  let observed = digestOfFile(path)
  if not observed.ok:
    return (false, observed.reason)
  if observed.digest != digest:
    return (false, "the pinned executable " & path & " carries the digest " &
      observed.digest & " and not the recorded " & digest)
  (true, "")

proc pinExecutable*(stateDirectory, sourcePath: string): PinOutcome =
  ## Pin one executable under its own digest, once.
  ##
  ## A pin that already exists is **verified and reused**; it is never
  ## rewritten, so an upgrade of the source path cannot change the
  ## implementation an existing job is bound to. A pin whose content does not
  ## match its directory name is a failure, not a repair.
  result = PinOutcome(ok: false)
  let source = digestOfFile(sourcePath)
  if not source.ok:
    result.reason = source.reason
    return
  let target = pinnedExecutablePath(stateDirectory, source.digest)
  let directory = parentDir(target)
  if fileExists(target):
    let verified = verifyPinned(target, source.digest)
    if not verified.ok:
      result.reason = verified.reason
      return
    result.ok = true
    result.path = target
    result.digest = source.digest
    return
  if not ensureDirectory(directory):
    result.reason = "the pinned directory " & directory & " could not be created"
    return
  let temporary = target & ".tmp." & $getCurrentProcessId()
  var bytes = ""
  try:
    bytes = readFile(sourcePath)
  except CatchableError, OSError:
    result.reason = "the executable " & sourcePath & " could not be read"
    return
  var file: File
  if not open(file, temporary, fmWrite):
    result.reason = "the pin " & temporary & " could not be created"
    return
  var wrote = true
  try:
    file.write(bytes)
    file.flushFile()
  except CatchableError, OSError:
    wrote = false
  finally:
    file.close()
  if not wrote:
    try: removeFile(temporary) except CatchableError, OSError: discard
    result.reason = "the pin " & temporary & " could not be written"
    return
  # The mode is set before the rename, so the executable is never visible
  # without the mode it needs to be executed with.
  if chmod(temporary.cstring, Mode(0o700)) != 0:
    try: removeFile(temporary) except CatchableError, OSError: discard
    result.reason = "the pin " & temporary & " could not be made executable"
    return
  if not syncFile(temporary):
    try: removeFile(temporary) except CatchableError, OSError: discard
    result.reason = "the pin " & temporary & " could not be synchronised"
    return
  try:
    moveFile(temporary, target)
  except CatchableError, OSError:
    # Two concurrent pins of one digest are the expected race, and the loser
    # simply verifies the winner's file.
    let verified = verifyPinned(target, source.digest)
    if verified.ok:
      result.ok = true
      result.path = target
      result.digest = source.digest
      return
    try: removeFile(temporary) except CatchableError, OSError: discard
    result.reason = "the pin " & target & " could not be published"
    return
  if not syncDirectory(directory):
    result.reason = "the directory " & directory & " could not be " &
      "synchronised, so the pin is not reported as complete"
    return
  var record = newJObject()
  record["schema_version"] = newJInt(1)
  record["digest"] = newJString(source.digest)
  record["source_path"] = newJString(sourcePath)
  record["pinned_at"] = newJString(utcNow())
  discard publishDurable(directory / PinRecordFileName,
                         record.pretty(2) & "\n")
  result.ok = true
  result.path = target
  result.digest = source.digest
