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

import std/[os, json, times, posix]

from ironkeeper/storage/types import DeviceRecord, Observation, ExecOutcome,
  confidenceName
from ironkeeper/storage/documents import nowUtc
from ironkeeper/storage/fsauth import FsResult, openDirectory, openDirectoryComponents,
  mkdirAt, openAt, linkAt, unlinkAt, directoryIdentityAt, descriptorIdentity,
  ONoFollow, ODirectory, isDirectoryDescriptor, isCloseOnExec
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

when defined(ironkeeperTestSeams):
  var parentAcquiredHook*: proc() = nil
    ## The **controlled seam** of the acquisition of the parent.
    ##
    ## The hook is called **after** the export has acquired the handle of
    ## the parent directory and **before** it creates the bundle
    ## directory. A witness can therefore replace the pathname of the
    ## parent at exactly that boundary, and the export continues against
    ## the handle.
    ##
    ## The seam is **never** set by the production code paths.

  var invocationDirectoryCreatedHook*: proc() = nil
    ## The **controlled seam** of the creation of the invocation
    ## directory.
    ##
    ## The hook is called **after** the export has created the
    ## invocation directory and **before** it acquires the handle of that
    ## directory. A witness can therefore replace the invocation
    ## directory at exactly that boundary.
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
                      ONoFollow(), ArtifactFileMode)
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
  ## the export owns a directory and never a symbolic link. The flags
  ## are the ones of the target platform.
  openAt(parentFd, name, O_RDONLY or ODirectory() or ONoFollow(), Mode(0))

proc trustedParent*(fd: cint): tuple[ok: bool, reason: string] =
  ## Check the trust policy of the opened evidence parent directory.
  ##
  ## The policy of M1 is narrow and explicit: the parent directory must
  ## be a **real directory**, owned by the **effective user** of the
  ## export, and it must not be writable by the group or by the other
  ## users. Such a directory is a private directory of the operator, and
  ## only the operator can replace its entries.
  ##
  ## The check is made on the **descriptor**, not on the pathname: the
  ## pathname could name another directory by the time it is examined.
  var st: Stat
  if posix.fstat(fd, st) != 0:
    return (ok: false, reason: "the evidence parent directory could not be " &
            "examined")
  if not posix.S_ISDIR(st.st_mode):
    return (ok: false, reason: "the evidence parent is not a directory")
  if st.st_uid != posix.geteuid():
    return (ok: false, reason: "the evidence parent directory is not owned " &
            "by the user that runs the export")
  if (st.st_mode and (Mode(0o022))) != 0:
    return (ok: false, reason: "the evidence parent directory is writable by " &
            "the group or by the other users")
  (ok: true, reason: "")

proc safeArtifactName*(name: string): bool =
  ## True when the artefact name is one safe path component.
  ##
  ## The name must not be empty, must not contain a path separator,
  ## must not be a relative-directory element, and must not be one of
  ## the reserved names of the bundle. A name that carries a path is
  ## refused: an artefact of the bundle is always a member of the
  ## bundle directory and never a member of a directory outside it.
  if name.len == 0 or name.len > 255:
    return false
  if name == "." or name == "..":
    return false
  if name.contains('/') or name.contains('\\'):
    return false
  if name.contains('\0'):
    return false
  if name == ManifestName or name == ManifestTemporaryName:
    return false
  true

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
  # The handle is the authority over the directory. The path is
  # resolved **component by component**, with `O_NOFOLLOW`, so a
  # symbolic link in place of a directory component is refused and a
  # component cannot be swapped between two operations.
  let parentFd = openDirectoryComponents(parent)
  if not parentFd.ok:
    raise newException(IOError, "the evidence parent directory could not be " &
      "opened as a directory: " & parent & " (" &
      osErrorMsg(OSErrorCode(parentFd.errorCode)) & ")")

  # The trust policy of the parent is checked on the **descriptor**. A
  # parent that is not a private directory of the operator is refused:
  # the export then has no authority over its own bundle.
  let trust = trustedParent(parentFd.fd)
  if not trust.ok:
    raise newException(IOError, "the evidence parent directory is not " &
      "trusted: " & trust.reason & " (" & parent & ")")

  # The controlled seam of the acquisition of the parent: a witness can
  # replace the pathname of the parent here, at the boundary between the
  # acquisition of the handle and the creation of the bundle.
  when defined(ironkeeperTestSeams):
    if parentAcquiredHook != nil:
      parentAcquiredHook()

  # Every artefact name is checked **before** anything is written: a name
  # that is not one safe path component, a reserved name of the bundle or
  # a duplicate of another artefact is refused. The check precedes the
  # creation of the bundle directory, so a refused export leaves nothing
  # behind at all.
  var seenNames: seq[string] = @[]
  for a in artifacts:
    if not safeArtifactName(a.name):
      raise newException(IOError, "the evidence artefact name is not a " &
        "safe path component: '" & a.name & "'")
    if a.name in seenNames:
      raise newException(IOError, "the evidence artefact name is used " &
        "more than once: '" & a.name & "'")
    seenNames.add a.name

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
    # The controlled seam of the creation of the invocation directory: a
    # witness can replace the invocation directory here, at the boundary
    # between its creation and the acquisition of its handle.
    when defined(ironkeeperTestSeams):
      if invocationDirectoryCreatedHook != nil:
        invocationDirectoryCreatedHook()

    let opened = openBundleDirectory(parentFd.fd, directoryName)
    if not opened.ok:
      raise newException(IOError, "the evidence bundle directory could not be " &
        "opened: " & parent & "/" & directoryName & " (" &
        osErrorMsg(OSErrorCode(opened.errorCode)) & ")")
    bundleFd = opened.fd
    # The acquired directory is compared with the directory that the
    # export created: the identity of the name inside the parent and the
    # identity of the descriptor have to be the same. A directory that
    # was replaced between its creation and its acquisition has another
    # identity, and the export refuses it instead of writing into it.
    let created = directoryIdentityAt(parentFd.fd, directoryName)
    let acquired = descriptorIdentity(bundleFd)
    if not created.ok or not acquired.ok or created.dev != acquired.dev or
       created.ino != acquired.ino:
      raise newException(IOError, "the evidence bundle directory was " &
        "replaced between its creation and its acquisition: " & parent & "/" &
        directoryName)
    # The acquired directory is **verified**: it is a directory, it is
    # owned by the user that runs the export, and it grants no access to
    # the group or to the other users. A directory that was replaced
    # between its creation and its acquisition - by a symbolic link or by
    # a directory of another owner - is therefore refused instead of
    # being written into.
    var bundleStat: Stat
    if posix.fstat(bundleFd, bundleStat) != 0:
      raise newException(IOError, "the evidence bundle directory could not " &
        "be examined: " & parent & "/" & directoryName)
    if not posix.S_ISDIR(bundleStat.st_mode):
      raise newException(IOError, "the evidence bundle directory is not a " &
        "directory: " & parent & "/" & directoryName)
    if bundleStat.st_uid != posix.geteuid():
      raise newException(IOError, "the evidence bundle directory is not " &
        "owned by the user that runs the export: " & parent & "/" &
        directoryName)
    if (bundleStat.st_mode and (Mode(0o022))) != 0:
      raise newException(IOError, "the evidence bundle directory grants " &
        "access to the group or to the other users: " & parent & "/" &
        directoryName)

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
    # atomic **link**. The kernel creates the published name only when it
    # does not exist yet, so an existing manifest is never overwritten,
    # and the published name never refers to a partially written
    # manifest.
    if not writeExclusiveAt(bundleFd, ManifestTemporaryName,
                             manifest.pretty(2) & "\n"):
      raise newException(IOError, "the evidence manifest could not be " &
        "written: " & ManifestTemporaryName)
    let published = linkAt(bundleFd, ManifestTemporaryName, ManifestName)
    if not published.ok:
      raise newException(IOError, "the evidence manifest could not be " &
        "published: " & ManifestName & " (" &
        osErrorMsg(OSErrorCode(published.errorCode)) & ")")
    # The temporary name is removed again: the bundle carries exactly one
    # name for the manifest.
    discard unlinkAt(bundleFd, ManifestTemporaryName)

    EvidenceBundle(directory: parent / directoryName, manifest: manifest)
  finally:
    if bundleFd >= 0:
      discard posix.close(bundleFd)
    discard posix.close(parentFd.fd)
