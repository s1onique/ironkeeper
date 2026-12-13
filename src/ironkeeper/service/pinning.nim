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

import std/[json, os, posix, strutils, times]

from ironkeeper/service/atomic import ensureDirectory, publishDurable,
  syncDirectory, syncFile, utcNow, readJsonDocument, textField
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

proc publishPinOnce(target, bytes, digest: string):
                    tuple[ok: bool, existed: bool, reason: string] =
  ## Publish the pinned bytes at `target` **once**, durably and atomically.
  ##
  ## ## Why a rename is the wrong publication here
  ##
  ## `rename(2)` **replaces** its destination. A pin that was published with a
  ## rename therefore had two defects: two publishers of one digest could
  ## overwrite each other, and an existing pin whose bytes no longer matched its
  ## name could be silently replaced by a fresh copy - which is exactly the
  ## repair a content-addressed pin must refuse.
  ##
  ## The content is written to an **exclusive temporary** in the destination
  ## directory with the mode it will be executed with, synchronised, **read back
  ## and digested**, and only then made visible under the destination name by
  ## `link(2)`, which creates the destination exclusively: it either fails with
  ## `EEXIST` (the caller then verifies the existing pin) or the destination
  ## names the complete, verified bytes.
  ##
  ## A failed file synchronisation, a failed digest verification or a failed
  ## directory synchronisation publishes nothing and is reported as an
  ## incomplete publication, never as a warning.
  let directory = parentDir(target)
  if directory.len == 0:
    return (false, false, "the pin " & target & " has no directory")
  var temporary = ""
  var temporaryFd: cint = -1
  for attempt in 0 .. 7:
    let candidate = target & ".tmp." & $getCurrentProcessId() & "." &
      $epochTime().int64 & "." & $getTime().nanosecond & "." & $attempt
    let fd = posix.open(candidate.cstring, O_WRONLY or O_CREAT or O_EXCL,
                        Mode(0o700))
    if fd >= 0:
      temporary = candidate
      temporaryFd = fd
      break
    if errno != EEXIST:
      return (false, false, "the pin " & target & " could not be created")
  if temporaryFd < 0:
    return (false, false, "the pin " & target & " could not be created")
  var written = 0
  while written < bytes.len:
    let chunk = posix.write(temporaryFd, unsafeAddr bytes[written],
                            bytes.len - written)
    if chunk <= 0:
      discard posix.close(temporaryFd)
      try: removeFile(temporary) except CatchableError, OSError: discard
      return (false, false, "the pin " & target & " could not be written")
    written += int(chunk)
  let synced = fsync(temporaryFd) == 0
  discard posix.close(temporaryFd)
  if not synced:
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, false, "the pin " & target &
      " could not be synchronised, so nothing is published")
  # ---- the copied bytes are verified, not assumed ---------------------------
  #
  # The digest that names the directory is the digest of the *source* file. A
  # copy that landed short, or that was truncated by the medium, would publish
  # an executable whose name lies about its content, so the temporary is read
  # back and digested before it can be seen under the destination name.
  let copied = digestOfFile(temporary)
  if not copied.ok:
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, false, copied.reason)
  if copied.digest != digest:
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, false, "the copied pin carries the digest " & copied.digest &
      " and not the digest " & digest & " it is named by")
  if posix.link(temporary.cstring, target.cstring) != 0:
    let alreadyExists = errno == EEXIST
    try: removeFile(temporary) except CatchableError, OSError: discard
    if alreadyExists or fileExists(target):
      return (false, true, "the pin " & target & " already exists")
    return (false, false, "the pin " & target & " could not be published")
  try: removeFile(temporary) except CatchableError, OSError: discard
  if not syncDirectory(directory):
    return (false, false, "the directory " & directory &
      " could not be synchronised, so the pin is not reported as complete")
  (true, false, "")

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

proc completePinPublication(target, sourcePath, digest: string):
                            tuple[ok: bool, reason: string] =
  ## Verify an existing pin and complete **everything** a complete publication
  ## owes: the bytes, the naming record and the directory synchronisation.
  ##
  ## ## Why an existing file is not a finished pin
  ##
  ## The publication is several steps - the exclusive link, the naming record,
  ## the directory synchronisation - and a process can die between any two of
  ## them. A retry therefore finds a visible pin whose publication was never
  ## complete. Treating "the file exists and its bytes verify" as success would
  ## let that retry acknowledge a pin whose naming record a crash can still
  ## lose, and would bypass the durability contract the first attempt had not
  ## finished paying for.
  ##
  ## So the bytes are verified first, then the naming record is required to
  ## exist and to name this digest, then the directory is synchronised. A
  ## naming record that names a **different** digest is a mismatch and is
  ## never overwritten: the pin is not repaired into agreement.
  let directory = parentDir(target)
  if directory.len == 0:
    return (false, "the pin " & target & " has no directory")
  let verified = verifyPinned(target, digest)
  if not verified.ok:
    return (false, verified.reason)
  let recordPath = directory / PinRecordFileName
  if fileExists(recordPath):
    let read = readJsonDocument(recordPath, 64 * 1024)
    if not read.ok:
      return (false, "the naming record " & recordPath &
        " exists and could not be read: " & read.reason)
    let stated = textField(read.node, "digest")
    if stated != digest:
      return (false, "the naming record " & recordPath & " names the digest " &
        stated & " and the pin carries " & digest &
        "; a mismatched pin is never overwritten")
  else:
    var record = newJObject()
    record["schema_version"] = newJInt(1)
    record["digest"] = newJString(digest)
    record["source_path"] = newJString(sourcePath)
    record["pinned_at"] = newJString(utcNow())
    record["completed_by"] = newJString("retry")
    let recorded = publishDurable(recordPath, record.pretty(2) & "\n")
    if not recorded.ok:
      return (false, "the naming record of " & target &
        " could not be published durably: " & recorded.reason)
  if not syncDirectory(directory):
    return (false, "the directory " & directory &
      " could not be synchronised, so the pin is not reported as complete")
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
    # An existing pin is verified **and** its publication is completed: the
    # naming record and the directory synchronisation a first attempt may not
    # have reached are paid for here, before the pin is reported as complete.
    let completed = completePinPublication(target, sourcePath, source.digest)
    if not completed.ok:
      result.reason = completed.reason
      return
    result.ok = true
    result.path = target
    result.digest = source.digest
    return
  if not ensureDirectory(directory):
    result.reason = "the pinned directory " & directory & " could not be created"
    return
  var bytes = ""
  try:
    bytes = readFile(sourcePath)
  except CatchableError, OSError:
    result.reason = "the executable " & sourcePath & " could not be read"
    return
  # The publication is exclusive and verified: it never replaces an existing
  # pin, and it digests the copied bytes before they become visible.
  let published = publishPinOnce(target, bytes, source.digest)
  if not published.ok:
    if published.existed:
      # Two concurrent pins of one digest are the expected race, and the loser
      # **completes the winner's publication** instead of replacing it: it
      # verifies the bytes, ensures the naming record and synchronises the
      # directory, so the loser cannot acknowledge a publication the winner
      # had not finished.
      let completed = completePinPublication(target, sourcePath, source.digest)
      if not completed.ok:
        result.reason = completed.reason
        return
      result.ok = true
      result.path = target
      result.digest = source.digest
      return
    result.reason = published.reason
    return
  var record = newJObject()
  record["schema_version"] = newJInt(1)
  record["digest"] = newJString(source.digest)
  record["source_path"] = newJString(sourcePath)
  record["pinned_at"] = newJString(utcNow())
  # The naming record is part of the publication. An executable whose record
  # could not be made durable is not reported as a complete pin.
  let recorded = publishDurable(directory / PinRecordFileName,
                                record.pretty(2) & "\n")
  if not recorded.ok:
    result.reason = "the pin record of " & target &
      " could not be published durably: " & recorded.reason
    return
  result.ok = true
  result.path = target
  result.digest = source.digest
