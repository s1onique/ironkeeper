## The invocation-scoped evidence bundle.
##
## An evidence bundle is a **directory** that the operator asked for. It
## is not a database, and it is not written unless the operator asked for
## it explicitly.
##
## The bundle contains:
##
##   * `manifest.json` - the manifest of the bundle;
##   * `observation.json` - the normalised observation document;
##   * `smartctl.stdout`, `smartctl.stderr` - the preserved raw responses;
##   * `capacity.stdout`, `capacity.stderr` - the preserved raw responses.
##
## ## The rules
##
##   * The bundle lives in a **unique, invocation-owned** directory below
##     the directory the operator supplied. The directory is created with
##     **restrictive permissions at creation** and with an **exclusive**
##     creation, so that a name collision is resolved by the kernel and
##     never by a check-then-create race.
##   * The creation is retried **only** when the kernel reports a name
##     collision (`EEXIST`), and only a **bounded** number of times.
##     Every other filesystem error is propagated to the caller.
##   * The export holds a **verified directory handle** for the bundle,
##     and every artefact is created **relative to that handle**. The
##     pathname of the bundle is never used to open a file, so a
##     replacement of the parent directory or of the bundle directory
##     cannot redirect a write.
##   * Every artefact is created **exclusively**: an existing file is
##     never overwritten, and a symbolic link is never followed.
##   * The manifest is **validated** against its contract before it is
##     published, and it is published **atomically** by a rename inside
##     the owned directory. A bundle therefore never carries a manifest
##     that is incomplete or invalid.
##   * A SHA-256 digest is an integrity check over the preserved bytes. It
##     is not a proof of provenance or of authenticity.
##   * Malformed or incomplete tool output is preserved, and it is marked
##     as such in the manifest.
##
## ## What this module does not claim
##
## The bundle is **not** crash durable. The artefacts are written and
## closed, and the manifest is published atomically, but no `fsync` of the
## directory is performed. A power loss may leave a bundle without its
## manifest; the bundle then never masquerades as a complete one.

import std/[os, json, strutils, times, posix]

from ironkeeper/storage/types import DeviceRecord, Observation, ExecOutcome,
  confidenceName
from ironkeeper/storage/documents import nowUtc
from ironkeeper/storage/fsauth import FsResult, openDirectory, mkdirAt, openAt,
  renameAt, ONoFollow, ODirectory
from ironkeeper/contracts/validator import newValidator, validateAgainst
from ironkeeper/contracts/schemaregistry import schemaText
from ironkeeper/util/sha256 import sha256

const
  MaxDirectoryCollisions* = 32
    ## The bound on the number of name collisions that are retried.
    ##
    ## A collision is a name that already exists; the export then picks
    ## another name. A bound is required: an unbounded retry would spin
##    forever when the naming scheme cannot produce a free name.
  BundleDirectoryMode* = Mode(0x1c0)
    ## The mode of the bundle directory: 0700, at creation.
  ArtifactFileMode* = Mode(0x180)
    ## The mode of every artefact: 0600, at creation.
  ManifestTemporaryName* = ".manifest.json.partial"
    ## The name under which the manifest is written before it is
    ## published.
  ManifestName* = "manifest.json"
    ## The published name of the manifest.

type
  EvidenceArtifact* = object
    ## One preserved artefact.
    name*: string
    content*: string
    kind*: string
    tool*: string
    outcome*: string
    exitStatus*: int
    note*: string

  EvidenceBundle* = object
    ## The bundle that was written.
    directory*: string
    manifest*: JsonNode

proc sha256Hex*(data: string): string =
  ## The lowercase hex SHA-256 digest of the bytes.
  ##
  ## The digest is computed over the exact bytes that were written.
  result = sha256(data.toOpenArrayByte(0, data.len - 1))

proc uniqueDirectoryName*(): string =
  ## A unique name for an invocation-owned bundle directory.
  let stamp = now().utc.format("yyyyMMdd'T'HHmmss")
  result = "invocation-" & stamp & "-" & $getCurrentProcessId()

var directoryNameProvider*: proc(): string = nil
  ## The **controlled seam** of the bundle-directory naming.
  ##
  ## When the provider is set, it supplies the candidate names of the
  ## bundle directory. The seam exists so that the **boundedness** of the
  ## collision retry can be witnessed: a provider that always returns the
  ## same name produces an endless collision, and the export has to stop
  ## at the documented bound instead of retrying forever.
  ##
  ## The seam is **never** set by the production code paths.

proc candidateDirectoryName(attempt: int): string =
  ## The candidate name of one bundle directory.
  if directoryNameProvider != nil:
    # The provider supplies the **whole** candidate name. A provider
    # that always returns the same name therefore produces an endless
    # collision, which is exactly what the bound has to stop.
    return directoryNameProvider()
  if attempt > 0:
    uniqueDirectoryName() & "-" & $attempt
  else:
    uniqueDirectoryName()

proc parentIdentity(path: string): tuple[ok: bool, dev: int64, ino: int64] =
  ## The identity of the parent directory.
  ##
  ## The identity is the device number and the inode number. It is used
  ## for **reporting** only: the authority over the directory is the
  ## handle, and never a comparison of two pathnames.
  var st: Stat
  if stat(path.cstring, st) != 0:
    return (ok: false, dev: 0, ino: 0)
  (ok: true, dev: int64(st.st_dev), ino: int64(st.st_ino))

proc contractIssue(document: JsonNode): string =
  ## The reason why the manifest does not satisfy its contract, or the
  ## empty string when it does.
  let validator = newValidator()
  let schema = parseJson(schemaText("evidence"))
  let outcome = validateAgainst(validator, document, schema)
  if outcome.ok:
    return ""
  if outcome.error != nil:
    return outcome.error.msg
  if outcome.issues.len > 0:
    return outcome.issues[0].message
  "the manifest does not satisfy the evidence contract"

proc writeAll(fd: cint, content: string): bool =
  ## Write every byte of the content to the descriptor.
  var bytes = newSeq[byte](content.len)
  if content.len > 0:
    copyMem(addr bytes[0], unsafeAddr content[0], content.len)
  var written = 0
  while written < bytes.len:
    let n = posix.write(fd, addr bytes[written], bytes.len - written)
    if n < 0:
      if osLastError() == OSErrorCode(EINTR):
        continue
      return false
    if n == 0:
      return false
    written += n
  true

proc writeExclusiveAt(dirfd: cint, name: string, content: string): bool =
  ## Write one file exclusively, relative to a directory handle.
  ##
  ## The file is created with `O_EXCL`, so an existing file is never
  ## overwritten and a symbolic link is never followed. The permissions
  ## are 0600 at creation. A failure of the write **or of the close** is
  ## reported: a file whose close failed is not a complete file.
  let opened = openAt(dirfd, name, O_WRONLY or O_CREAT or O_EXCL or
                      ONoFollow, ArtifactFileMode)
  if not opened.ok:
    return false
  let fd = opened.fd
  if not writeAll(fd, content):
    discard posix.close(fd)
    return false
  if posix.close(fd) != 0:
    return false
  true

proc createBundleDirectory(parentFd: cint, name: string): FsResult =
  ## Create one invocation-owned directory, relative to the parent handle.
  ##
  ## The directory is created with mode 0700 at creation, so that it is
  ## never observable with wider permissions.
  mkdirAt(parentFd, name, BundleDirectoryMode)

proc openBundleDirectory(parentFd: cint, name: string): FsResult =
  ## Open the created directory and obtain the **handle** that owns it.
  ##
  ## The handle is opened with `O_DIRECTORY` and `O_NOFOLLOW`, so that
  ## the export owns a directory and never a symbolic link.
  openAt(parentFd, name, O_RDONLY or ODirectory or ONoFollow, Mode(0))

proc writeBundle*(parent: string, bundleId: string, device: DeviceRecord,
                  artifacts: seq[EvidenceArtifact],
                  observationDocument: JsonNode,
                  attributionBound: bool, attributionReason: string,
                  completeness: string, completenessReason = ""): EvidenceBundle =
  ## Write one evidence bundle below `parent`.
  ##
  ## The parent is opened once, and every operation of the export is
  ## relative to a directory handle. The manifest is validated before it
  ## is published, and it is published by an atomic rename.
  if parent.len == 0:
    raise newException(IOError, "the evidence parent directory is not named")
  if not dirExists(parent):
    raise newException(IOError, "the evidence parent directory does not exist: " &
      parent)

  # ---- the parent handle --------------------------------------------------
  # The handle is the authority over the directory. A symbolic link in
  # place of the parent is refused: the export does not follow a link
  # that it did not verify.
  let parentFd = openDirectory(parent)
  if not parentFd.ok:
    raise newException(IOError, "the evidence parent directory could not be " &
      "opened as a directory: " & parent & " (" &
      osErrorMsg(OSErrorCode(parentFd.errorCode)) & ")")

  var directoryName = ""
  var bundleFd = -1.cint
  try:
    # ---- the invocation-owned directory ------------------------------------
    var attempt = 0
    while directoryName.len == 0:
      let candidate = candidateDirectoryName(attempt)
      inc attempt
      let created = createBundleDirectory(parentFd.fd, candidate)
      if created.ok:
        directoryName = candidate
        break
      if created.errorCode != OSErrorCode(EEXIST).cint:
        # Every other error is propagated: a permission problem or a
        # full filesystem is not a name collision, and it must not be
        # retried forever.
        raise newException(IOError, "the evidence bundle directory could not " &
          "be created: " & parent & "/" & candidate & " (" &
          osErrorMsg(OSErrorCode(created.errorCode)) & ")")
      if attempt > MaxDirectoryCollisions:
        raise newException(IOError, "the evidence bundle directory could not " &
          "be created after " & $MaxDirectoryCollisions & " name collisions in " &
          parent)
    let opened = openBundleDirectory(parentFd.fd, directoryName)
    if not opened.ok:
      raise newException(IOError, "the evidence bundle directory could not be " &
        "opened: " & parent & "/" & directoryName & " (" &
        osErrorMsg(OSErrorCode(opened.errorCode)) & ")")
    bundleFd = opened.fd

    # ---- the artefacts -----------------------------------------------------
    var manifestArtifacts = newJArray()
    for a in artifacts:
      if not writeExclusiveAt(bundleFd, a.name, a.content):
        raise newException(IOError, "the evidence artefact could not be " &
          "created exclusively: " & a.name)
      var entry = newJObject()
      entry["name"] = newJString(a.name)
      entry["byte_length"] = newJInt(a.content.len)
      entry["sha256"] = newJString(sha256Hex(a.content))
      entry["kind"] = newJString(a.kind)
      if a.tool.len > 0:
        entry["tool"] = newJString(a.tool)
      if a.outcome.len > 0:
        entry["outcome"] = newJString(a.outcome)
      entry["exit_status"] = newJInt(a.exitStatus)
      if a.note.len > 0:
        entry["note"] = newJString(a.note)
      manifestArtifacts.add entry

    var manifest = newJObject()
    manifest["schema_version"] = newJInt(1)
    manifest["bundle_id"] = newJString(bundleId)
    manifest["created_at"] = newJString(nowUtc())
    var target = newJObject()
    target["kernel_name"] = newJString(device.kernelName)
    var paths = newJArray()
    for p in device.paths:
      paths.add newJString(p)
    target["paths"] = paths
    target["identity_confidence"] = newJString(confidenceName(device.identity.confidence))
    manifest["target"] = target
    var attribution = newJObject()
    attribution["status"] = newJString(if attributionBound: "bound" else: "refused")
    if attributionReason.len > 0:
      attribution["reason"] = newJString(attributionReason)
    manifest["attribution"] = attribution
    var complete = newJObject()
    complete["status"] = newJString(completeness)
    if completenessReason.len > 0:
      complete["reason"] = newJString(completenessReason)
    manifest["completeness"] = complete
    manifest["artifacts"] = manifestArtifacts

    # The manifest is **validated** before it is published. A manifest
    # that does not satisfy its contract is never written.
    let issue = contractIssue(manifest)
    if issue.len > 0:
      raise newException(IOError, "the evidence manifest does not satisfy " &
        "its contract: " & issue)

    # The manifest is written under a temporary name and published by an
    # atomic rename. The published name therefore never refers to a
    # partially written manifest.
    if not writeExclusiveAt(bundleFd, ManifestTemporaryName,
                             manifest.pretty(2) & "\n"):
      raise newException(IOError, "the evidence manifest could not be " &
        "written: " & ManifestTemporaryName)
    let published = renameAt(bundleFd, ManifestTemporaryName, ManifestName)
    if not published.ok:
      raise newException(IOError, "the evidence manifest could not be " &
        "published: " & ManifestName & " (" &
        osErrorMsg(OSErrorCode(published.errorCode)) & ")")

    EvidenceBundle(directory: parent / directoryName, manifest: manifest)
  finally:
    if bundleFd >= 0:
      discard posix.close(bundleFd)
    discard posix.close(parentFd.fd)
