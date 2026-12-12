## The durable evidence path of a multi-hour surface attestation.
##
## A surface attestation of a nine-hundred-gigabyte disk runs for hours.
## The evidence of such a run cannot live only in the terminal output of
## the process: the operator has to be able to observe the progress of a
## scan that is still running, and the terminal receipt has to survive
## the process that produced it.
##
## ## What this module publishes
##
## The evidence path is a **directory** below the directory the operator
## named with `--evidence-dir`. It carries:
##
##   * `progress.json` - the **current** progress snapshot. It is
##     rewritten atomically, so a reader never observes a partially
##     written snapshot;
##   * `terminal.json` - the terminal receipt of the run. It is written
##     once, at the end, and it is the document the CLI also publishes.
##
## ## The snapshot is bounded
##
## The snapshot is **rewritten**, not appended to. A progress file that
## grows without bound over a multi-hour scan is a file that eventually
## cannot be written, and a scan that cannot publish its progress cannot
## be supervised. The snapshot therefore always describes the **current**
## state and carries no history: the history of the scan is the log the
## supervisor keeps, not the evidence file.
##
## ## The publication is atomic
##
## Every snapshot is written under a temporary name and published by a
## rename inside the owned directory. A reader therefore observes either
## the previous snapshot or the next one, never a partial document.
##
## ## The path is owned
##
## The directory is created with restrictive permissions at creation and
## every file is created relative to a **directory handle**, so that a
## replacement of the parent directory cannot redirect a write.

import std/[json, os, strutils, posix]

from ironkeeper.storage.fsauth import openDirectoryComponents, renameAt,
  unlinkAt, openAt, OCloseOnExec
from ironkeeper.storage.documents import nowUtc
from ironkeeper.core.version import Version, ApplicationName, BuildVariant
from ironkeeper.storage.safety.policy import PolicyVersion

const
  ProgressName* = "progress.json"
    ## The name of the current progress snapshot.
  TerminalName* = "terminal.json"
    ## The name of the terminal receipt.
  SnapshotTemporaryName* = ".snapshot.partial"
    ## The name under which a snapshot is written before it is published.
  EvidenceDirectoryMode* = Mode(0x1c0)
    ## The mode of the evidence directory: 0700, at creation.
  EvidenceFileMode* = Mode(0x180)
    ## The mode of every published file: 0600, at creation.

type
  DurableEvidence* = object
    ## The durable evidence path of one attestation run.
    directory*: string
      ## The directory the evidence is published to.
    dirFd*: cint
      ## The handle of the directory. Every published file is created
      ## relative to this handle.
    published*: int
      ## How many progress snapshots were published.
    lastSnapshotAt*: string
      ## When the last snapshot was published.
    failure*: string
      ## Why the evidence path could not be established. Empty when it
      ## was established.

proc openEvidenceDirectory(parent: string, name: string): tuple[ok: bool,
                                                                fd: cint,
                                                                directory: string,
                                                                reason: string] =
  ## Create and open the evidence directory below the parent.
  ##
  ## The directory is created **exclusively**, so a name collision is
  ## resolved by the kernel and never by a check-then-create race.
  ##
  ## The **actual allocated** directory is returned. A collision makes the
  ## kernel allocate a suffixed name, and the suffix is part of the
  ## identity of the directory: the caller publishes the path the kernel
  ## allocated, never the name it asked for. A caller that reported the
  ## requested name would point an operator at a directory that belongs to
  ## a different invocation.
  var attempt = 0
  while attempt < 16:
    let candidate = if attempt == 0: name
                     else: name & "-" & $attempt
    if posix.mkdir((parent / candidate).cstring, EvidenceDirectoryMode) == 0:
      let opened = openDirectoryComponents(parent / candidate)
      if opened.ok:
        return (ok: true, fd: opened.fd, directory: parent / candidate,
                reason: "")
      return (ok: false, fd: -1, directory: "",
              reason: "the evidence directory could not be opened: " &
                parent / candidate)
    if osLastError() != OSErrorCode(EEXIST):
      return (ok: false, fd: -1, directory: "",
              reason: "the evidence directory could not be created below " &
                parent & ": " & osErrorMsg(osLastError()))
    inc attempt
  (ok: false, fd: -1, directory: "",
   reason: "the evidence directory could not be created below " & parent &
     " after sixteen name collisions")

proc publishFile(dirFd: cint, name: string, content: string): bool =
  ## Publish one file atomically inside the evidence directory.
  ##
  ## The content is written under a temporary name and published by a
  ## **rename**. The rename replaces the destination atomically, so a
  ## reader observes either the previous content or the new one.
  let temporary = SnapshotTemporaryName & "-" & $name
  let opened = openAt(dirFd, temporary,
                      O_WRONLY or O_CREAT or O_TRUNC or OCloseOnExec(),
                      EvidenceFileMode)
  if not opened.ok:
    return false
  let fd = opened.fd
  var written = 0
  while written < content.len:
    let n = posix.write(fd, content[written .. ^1].cstring,
                         content.len - written)
    if n <= 0:
      discard posix.close(fd)
      discard unlinkAt(dirFd, temporary)
      return false
    written += n
  discard posix.close(fd)
  let published = renameAt(dirFd, temporary, name)
  if not published.ok:
    discard unlinkAt(dirFd, temporary)
    return false
  true

proc openDurableEvidence*(parent: string, name: string): DurableEvidence =
  ## Establish the durable evidence path of one run.
  ##
  ## The path is established **before** the scan starts, so that a scan
  ## that cannot publish its progress is refused before it reads a
  ## sector rather than after it read half of the surface.
  result.directory = ""
  result.dirFd = -1
  result.published = 0
  result.lastSnapshotAt = ""
  result.failure = ""
  if parent.len == 0:
    result.failure = "no evidence parent directory was named"
    return
  if not dirExists(parent):
    result.failure = "the evidence parent directory does not exist: " & parent
    return
  let opened = openEvidenceDirectory(parent, name)
  if not opened.ok:
    result.failure = opened.reason
    return
  result.dirFd = opened.fd
  # The **actual allocated** directory is published, including the
  # collision suffix the kernel appended. The requested name is not the
  # identity of the directory that was allocated, and an operator who
  # follows the published path has to arrive at the directory that
  # actually holds this run's evidence.
  result.directory = opened.directory

proc closeDurableEvidence*(evidence: var DurableEvidence) =
  ## Release the handle of the evidence directory.
  if evidence.dirFd >= 0:
    discard posix.close(evidence.dirFd)
    evidence.dirFd = -1

proc progressDocument*(subject: string, registration: string,
                       campaign: string, profile: string,
                       stage: string, bytesRead: uint64,
                       capacityBytes: uint64, transfers: uint64,
                       elapsedMs: int, bytesPerSecond: uint64,
                       directIo: bool, accessMode: string,
                       manifestDigest: string, maintenanceAuthority: string,
                       failureReason: string, failingOffset: uint64,
                       failureCategory: string, errnoCode: int): JsonNode =
  ## The document of one progress snapshot.
  ##
  ## The snapshot states what is **known now**: the identity of the
  ## subject, the coverage that was actually achieved, the measured
  ## throughput, and the failure when one occurred. It carries no
  ## history: the snapshot is rewritten, not appended to.
  var node = newJObject()
  node["schema_version"] = newJInt(1)
  node["kind"] = newJString("attestation_progress")
  node["updated_at"] = newJString(nowUtc())
  var source = newJObject()
  source["application"] = newJString(ApplicationName)
  source["version"] = newJString(Version)
  source["build_variant"] = newJString(BuildVariant)
  source["policy_version"] = newJString(PolicyVersion)
  node["source"] = source
  node["campaign_id"] = newJString(campaign)
  node["profile"] = newJString(profile)
  node["subject"] = newJString(subject)
  node["registration"] = newJString(registration)
  node["stage"] = newJString(stage)
  var progress = newJObject()
  progress["bytes_read"] = newJInt(int64(bytesRead))
  progress["capacity_bytes"] = newJInt(int64(capacityBytes))
  progress["transfers"] = newJInt(int64(transfers))
  if capacityBytes == 0:
    progress["percent_complete"] = newJInt(0)
  else:
    progress["percent_complete"] = newJInt(int64((bytesRead * 100'u64) div
                                                  capacityBytes))
  progress["elapsed_ms"] = newJInt(elapsedMs)
  progress["bytes_per_second"] = newJInt(int64(bytesPerSecond))
  progress["direct_io"] = newJBool(directIo)
  progress["access_mode"] = newJString(accessMode)
  node["progress"] = progress
  if manifestDigest.len > 0:
    var frozen = newJObject()
    frozen["manifest_sha256"] = newJString(manifestDigest)
    node["frozen_manifest"] = frozen
  if maintenanceAuthority.len > 0:
    node["maintenance_authority"] = newJString(maintenanceAuthority)
  if failureReason.len > 0:
    var failure = newJObject()
    failure["offset_bytes"] = newJInt(int64(failingOffset))
    failure["category"] = newJString(failureCategory)
    failure["errno"] = newJInt(errnoCode)
    failure["reason"] = newJString(failureReason)
    node["failure"] = failure
  node

proc publishProgress*(evidence: var DurableEvidence, document: JsonNode): bool =
  ## Publish one progress snapshot.
  ##
  ## The snapshot is **rewritten**: it describes the current state and
  ## carries no history, so the file stays bounded over a multi-hour
  ## scan. The publication is atomic, so a reader never observes a
  ## partially written snapshot.
  if evidence.dirFd < 0:
    return false
  let published = publishFile(evidence.dirFd, ProgressName,
                              document.pretty(2) & "\n")
  if not published:
    return false
  inc evidence.published
  evidence.lastSnapshotAt = nowUtc()
  true

proc publishTerminal*(evidence: var DurableEvidence, document: JsonNode): bool =
  ## Publish the terminal receipt of the run.
  ##
  ## The receipt is written once, at the end of the run. It is published
  ## atomically, so a reader never observes a partial receipt.
  if evidence.dirFd < 0:
    return false
  publishFile(evidence.dirFd, TerminalName, document.pretty(2) & "\n")
