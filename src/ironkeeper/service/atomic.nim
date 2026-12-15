## The small, shared filesystem primitives of the Ironkeeper service.
##
## Every durable artefact of the service is published **atomically**: the
## content is written to a temporary file in the destination directory,
## flushed to the medium and renamed over the destination. A reader
## therefore either sees the previous complete artefact or the new
## complete artefact, and never a half-written document.
##
## The module owns no policy and no device: it only moves bytes and
## creates directories. It contains no assessment logic, so it can be
## used by the daemon, by a worker and by a test alike.

import std/[os, json, posix, strutils, times]

from ironkeeper/json/strictjson import parseStrict
from ironkeeper/json/boundedread import openDocument, closeDocument, readDocument,
  verifyUnchanged, ObjectIdentity, ofCouldNotOpen, ofNotRegularFile, rfTooLarge
from ironkeeper/util/sha256 import sha256

const
  ProgressLimitBytes* = 64 * 1024
    ## The largest progress snapshot the service publishes or reads.
    ##
    ## A progress snapshot is a bounded record, not a log: an unbounded
    ## document would let the publication cost grow with the duration of
    ## the scan.

proc ensureDirectory*(path: string): bool =
  ## Create `path` and its parents when they do not exist.
  ##
  ## A failure is reported rather than raised: the caller decides whether
  ## an uncreatable directory is fatal for the operation it is starting.
  try:
    if dirExists(path):
      return true
    createDir(path)
    result = dirExists(path)
  except CatchableError, OSError:
    result = false

proc publishAtomic*(path, content: string): bool =
  ## Publish `content` at `path` atomically.
  ##
  ## The temporary name carries the process identity and a monotonic
  ## counter, so that two publishers in the same directory cannot collide
  ## on the temporary file and destroy each other's content.
  let directory = parentDir(path)
  if directory.len > 0 and not ensureDirectory(directory):
    return false
  let temporary = path & ".tmp." & $getCurrentProcessId() & "." &
    $epochTime().int64 & "." & $getTime().nanosecond
  var file: File
  if not open(file, temporary, fmWrite):
    return false
  try:
    file.write(content)
    file.flushFile()
  finally:
    file.close()
  result = true
  try:
    moveFile(temporary, path)
  except CatchableError, OSError:
    result = false
    try:
      removeFile(temporary)
    except CatchableError, OSError:
      discard
  if not result:
    return false
  result = fileExists(path)

proc readBounded*(path: string, limit: int): tuple[ok: bool, text: string, reason: string] =
  ## Read at most `limit` bytes of a regular file.
  ##
  ## A file larger than the limit is refused rather than truncated: a
  ## truncated JSON document is not a shorter document, it is a broken
  ## one, and silently reading part of it would report an artefact that
  ## was never published.
  ##
  ## ## The bound is on the bytes consumed, not on a size read beforehand
  ##
  ## A check of `stat` followed by a read of the pathname is not a bound. Two
  ## separate operations on a name can address two different objects, and a file
  ## can grow between them, so such a pair either reads an unbounded amount or
  ## reads an object nobody inspected. This procedure therefore delegates to the
  ## descriptor-based reader: the path is opened **once**, the opened descriptor
  ## is verified to be a regular file with `fstat`, and at most `limit + 1` bytes
  ## are consumed from *that* descriptor.
  let opened = openDocument(path)
  if not opened.ok:
    if opened.failure == ofCouldNotOpen and opened.failureErrno == cint(ENOENT):
      return (false, "", "the file " & path & " does not exist")
    if opened.failure == ofNotRegularFile:
      return (false, "", "the path " & path & " is not a regular file, so it is " &
        "not an artefact this service published")
    return (false, "", "the file " & path & " could not be read")
  defer: closeDocument(opened.descriptor)
  let read = readDocument(opened.descriptor, limit)
  if read.failure == rfTooLarge:
    return (false, "", "the file " & path & " exceeds the bound of " &
      $limit & " bytes")
  if not read.ok:
    return (false, "", "the file " & path & " could not be read")
  # The bytes consumed must be exactly the object the descriptor declared, and
  # the object's own metadata must still describe the version that was
  # inspected. The length comparison detects growth and truncation; the
  # descriptor-bound metadata comparison detects a rewrite that kept the length
  # identical, which the length alone cannot see. Either disagreement means what
  # was read is not a version of anything, so it is refused rather than returned.
  if int64(read.text.len) != opened.size:
    return (false, "", "the file " & path & " changed while it was being read")
  let consistency = verifyUnchanged(opened.descriptor, opened.identity)
  if not consistency.unchanged:
    return (false, "", "the file " & path & " is not a consistent observation: " &
      consistency.reason)
  (true, read.text, "")

proc readJsonDocument*(path: string, limit: int):
                      tuple[ok: bool, node: JsonNode, reason: string] =
  ## Read one bounded JSON document through the strict reader.
  ##
  ## Nothing that has not been validated is accepted: the text goes
  ## through the same strict reader the CLI uses, so a document with a
  ## duplicate key, trailing content or invalid UTF-8 is refused here as
  ## well.
  let read = readBounded(path, limit)
  if not read.ok:
    return (false, newJNull(), read.reason)
  let parsed = parseStrict(read.text)
  if not parsed.ok:
    return (false, newJNull(), "the document " & path &
      " was rejected by the strict reader: " & parsed.error.message)
  (true, parsed.node, "")

type
  FileObservationKind* = enum
    ## What one observation of a path established.
    fokAbsent
      ## `open` reported `ENOENT`: the path **does not exist**. This is the
      ## only kind that may support a conclusion about an artefact that was
      ## never published.
    fokPresent
      ## The path exists, is a regular file, and its bytes were read.
    fokTooLarge
      ## The path exists and is a regular file, but it holds more bytes than
      ## the caller's bound. This is **its own state**: an oversized document is
      ## neither absent nor unreadable, and it is certainly not invalid JSON -
      ## nothing about its content was established at all.
    fokUnobservable
      ## The path could not be observed, or it exists but is not a regular
      ## file, or its bytes could not be read, or it changed while it was being
      ## read. This is **not** absence: a permission denied, an I/O error and a
      ## directory in the place of a document all land here.

  FileObservation* = object
    ## The typed result of observing one path.
    ##
    ## The distinction this type carries is the whole point of it: `fileExists`
    ## answers a boolean, and a boolean cannot separate "the document was never
    ## published" from "the document cannot be seen", from "the object at that
    ## path is not a document" or from "the document is larger than I will
    ## read". A decision that may consume an operator's authorisation needs the
    ## distinction, so it is made here once.
    kind*: FileObservationKind
    text*: string
      ## The bytes that were read. Valid only for `fokPresent`.
    reason*: string
      ## Why the observation is what it is, when it is not `fokPresent`.
    acceptedBytes*: int
      ## How many bytes were accepted. Zero unless `kind == fokPresent`.
    digest*: string
      ## The SHA-256 digest of exactly the accepted bytes, or the empty string.
      ##
      ## A digest is an integrity check over the bytes that were accepted, and
      ## it is computed from those bytes rather than from a second read of the
      ## path: re-reading the name could yield a different object, and then the
      ## digest would describe something nobody observed.
    identity*: ObjectIdentity
      ## The descriptor-bound identity of the object whose bytes were accepted.
      ##
      ## A consumer that records what it retained must record **this**, not a
      ## separate look at the pathname. The two are different observations: the
      ## name can name a different object by the time it is inspected again, and a
      ## record built from the name would then describe one object's metadata
      ## beside another object's bytes. Valid only for `fokPresent`.

when defined(ironkeeperTestSeams):
  type PreReadObserver* = proc (path: string) {.closure.}
    ## An observer invoked after a descriptor has been opened and inspected and
    ## before its first byte is consumed.
    ##
    ## The write-then-observe sequence is the deterministic reproduction of an
    ## in-place growth that a "check the size, then read the name" reader cannot
    ## see: the object the descriptor names grows between the metadata
    ## inspection and the read. It exists only in a test-enabled compilation
    ## unit, so a production build has no seam through which an observation can
    ## be perturbed.

  var preReadObserver: PreReadObserver = nil

  proc setPreReadObserver*(observer: PreReadObserver) =
    ## Install the pre-read observer. Pass nil to remove it.
    preReadObserver = observer

proc entryPresentNoFollow*(path: string): bool =
  ## Whether a directory **entry** exists at `path`, without resolving a symlink.
  ##
  ## This answers a different question from `fileExists`, and from an `open`:
  ## it asks about the *name*, not about what the name resolves to. A dangling
  ## symlink has an entry and no object, so an `open` of it fails with `ENOENT` on
  ## the **target** while the entry - which something deliberately created - is
  ## present. A caller that read that `ENOENT` as "nothing was ever written here"
  ## would be wrong in exactly that case, so the distinction is made once, here.
  var info: Stat
  posix.lstat(path.cstring, info) == 0

proc isSymlinkNoFollow*(path: string): bool =
  ## Whether `path` is a symbolic link, asking about the name itself.
  ##
  ## A following `open` cannot answer this: it resolves the link and reports on the
  ## target. The distinction matters wherever a name is trusted because of *where*
  ## it lives, because a link is exactly how a name is made to live somewhere else.
  var info: Stat
  if posix.lstat(path.cstring, info) != 0:
    return false
  S_ISLNK(info.st_mode)

proc intermediateSymlink*(root, path: string): bool =
  ## Whether `root` itself, or any component of `path` strictly between `root`
  ## and its final component, is a symbolic link.
  ##
  ## The **final** component is excluded on purpose: a documented final-component
  ## symlink to a regular file is followed legitimately (BR11, SY05). What is
  ## excluded is a link in the *path to* the name - the root itself, or a directory
  ## on the way - because then the name no longer lives where it appears to, and
  ## the evidence it should hold may be somewhere else entirely.
  ##
  ## This is a name-level check rather than a resolved-prefix comparison. A
  ## resolved comparison would follow the very link it is meant to detect.
  if root.len == 0 or path.len == 0:
    return false
  if isSymlinkNoFollow(root):
    return true
  if not path.startsWith(root & "/"):
    # Not under the root at all: nothing to walk, and the caller decides.
    return false
  let relative = path[root.len + 1 .. ^1]
  let components = relative.split('/')
  var prefix = root
  # The last component is the name under inspection, so it is not walked.
  for index in 0 ..< max(0, components.len - 1):
    if components[index].len == 0:
      continue
    prefix = prefix / components[index]
    if isSymlinkNoFollow(prefix):
      return true
  false

proc observeFile*(path: string, limit: int): FileObservation =
  ## Observe one path as absence, evidence, an oversized object, or an
  ## unobservable object.
  ##
  ## ## One descriptor, verified before it is read
  ##
  ## The path is opened **once** with non-blocking, close-on-exec flags, and the
  ## *opened descriptor* is verified with `fstat`. The absence decision is taken
  ## from the `errno` of that same `open`, so it requires `ENOENT` and nothing
  ## else: `EACCES`, `ENOTDIR`, `ELOOP` and an I/O error are `fokUnobservable`,
  ## as is an object that exists but is not a regular file.
  ##
  ## ## The bound is on the bytes consumed
  ##
  ## At most `limit + 1` bytes are read from the descriptor; the extra byte is
  ## the overflow discriminator. A size check before a read would not be a bound,
  ## because the file can grow between the two operations.
  ##
  ## ## An inconsistent observation is refused
  ##
  ## When the bytes consumed disagree with the size the descriptor declared, the
  ## object was mutated while it was being observed. The observation is then
  ## `fokUnobservable` rather than a successful read of a version that never
  ## existed as a whole.
  result = FileObservation(kind: fokUnobservable, text: "", reason: "",
                           acceptedBytes: 0, digest: "")
  if path.len == 0:
    result.reason = "no path was named, so nothing was observed"
    return
  let opened = openDocument(path)
  if not opened.ok:
    if opened.failure == ofCouldNotOpen and opened.failureErrno == cint(ENOENT):
      result.kind = fokAbsent
      result.reason = "the path " & path & " does not exist"
      return
    if opened.failure == ofNotRegularFile:
      result.reason = "the path " & path & " is not a regular file, so it is not " &
        "an artefact this service published"
      return
    result.reason = "the path " & path & " could not be observed"
    return
  defer: closeDocument(opened.descriptor)
  when defined(ironkeeperTestSeams):
    if not preReadObserver.isNil:
      preReadObserver(path)
  let read = readDocument(opened.descriptor, limit)
  if read.failure == rfTooLarge:
    result.kind = fokTooLarge
    result.reason = "the path " & path & " exceeds the bound of " &
      $limit & " bytes"
    return
  if not read.ok:
    result.reason = "the path " & path & " could not be read"
    return
  if int64(read.text.len) != opened.size:
    result.reason = "the path " & path &
      " changed while it was being observed, so the observation is not a " &
      "consistent version of it"
    return
  # A length agreement is not a version agreement: an object rewritten with the
  # same length yields the same byte count and different bytes. The descriptor is
  # re-inspected through the same handle, so the comparison is between two
  # observations of one object and never between two looks at a pathname. An
  # object whose *pathname* was replaced while this descriptor stayed open is not
  # affected: the descriptor still names the version it named, and that version is
  # unchanged.
  let consistency = verifyUnchanged(opened.descriptor, opened.identity)
  if not consistency.unchanged:
    result.reason = "the path " & path & " is not a consistent observation: " &
      consistency.reason
    return
  result = FileObservation(kind: fokPresent, text: read.text, reason: "",
                           acceptedBytes: read.text.len)
  result.digest = sha256(read.text.toOpenArrayByte(0, read.text.len - 1))
  # The identity is the one the accepted descriptor reconciled, so a consumer that
  # records what it retained records the object the bytes came from.
  result.identity = opened.identity

proc utcNow*(): string =
  ## The current instant as an RFC 3339 UTC timestamp.
  getTime().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc elapsedSeconds*(startedAt: float): int64 =
  ## Whole seconds elapsed since a monotonic instant in seconds.
  let now = epochTime()
  if now <= startedAt:
    return 0
  (now - startedAt).int64

proc textField*(node: JsonNode, key: string): string =
  ## One text member of a document, or the empty string.
  if node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind != JString:
    return ""
  value.getStr

proc boundedText*(text: string, limit: int): string =
  ## A text value bounded to `limit` bytes at a character boundary.
  if text.len <= limit:
    return text
  var cut = limit
  while cut > 0 and (ord(text[cut]) and 0xC0) == 0x80:
    dec cut
  text[0 ..< cut]

# ---- durable publication ------------------------------------------------------
#
# `publishAtomic` makes a publication **atomic**: a reader sees the previous
# complete artefact or the new one. It does not make it **durable**: after a
# host crash the renamed file may still be in the page cache, and a directory
# entry may not have reached the medium at all.
#
# The procedures below add the two synchronisations that make a publication
# survive a crash. They are separate from `publishAtomic` because durability
# costs a wait that the human-visible progress snapshot does not need, while a
# checkpoint does.

when defined(ironkeeperTestSeams):
  var syncFailureInjected* = false
    ## The controlled **fault-injection seam** of the durable publication
    ## path.
    ##
    ## It exists only in a test-enabled compilation unit, so a production
    ## build cannot be made to fail a synchronisation by an environment
    ## variable and cannot be made to believe one succeeded. The witness of
    ## the failure path uses it to observe what the caller does when a
    ## required `fsync` does not succeed.
  var directorySyncFailureInjected* = false
    ## The controlled failure of the **directory** synchronisation alone.
    ##
    ## It is separate from `syncFailureInjected` because the two failures
    ## happen on opposite sides of the rename: a failed *file* synchronisation
    ## means nothing was published, while a failed *directory* synchronisation
    ## happens **after** the destination name already exists. A caller that
    ## treats the second case as a success acknowledges a publication that a
    ## crash can still lose, so it has to be witnessable on its own.

proc syncDirectory*(path: string): bool =
  ## Synchronise a directory, so that a rename inside it is durable.
  ##
  ## A directory is opened read-only and synchronised: the entry for the
  ## renamed file is what has to reach the medium, and the entry lives in the
  ## directory, not in the file.
  let fd = posix.open(path.cstring, O_RDONLY)
  if fd < 0:
    return false
  var synced = fsync(fd) == 0
  when defined(ironkeeperTestSeams):
    if syncFailureInjected or directorySyncFailureInjected:
      synced = false
  discard posix.close(fd)
  synced

proc syncFile*(path: string): bool =
  ## Synchronise one file, so that its bytes are on the medium.
  let fd = posix.open(path.cstring, O_RDONLY)
  if fd < 0:
    return false
  var synced = fsync(fd) == 0
  when defined(ironkeeperTestSeams):
    if syncFailureInjected:
      synced = false
  discard posix.close(fd)
  synced

proc publishDurable*(path, content: string): tuple[ok: bool, reason: string] =
  ## Publish `content` at `path`, durably and atomically.
  ##
  ## The order is the contract: write a temporary file in the **destination
  ## directory**, synchronise the file, rename it over the destination, and
  ## synchronise the directory. A caller may report the publication as
  ## complete only when this procedure returns `ok`: a failed synchronisation
  ## is a failed publication, never a warning.
  let directory = parentDir(path)
  if directory.len == 0:
    return (false, "the path " & path & " has no directory")
  if not ensureDirectory(directory):
    return (false, "the directory " & directory & " could not be created")
  let temporary = path & ".tmp." & $getCurrentProcessId() & "." &
    $epochTime().int64 & "." & $getTime().nanosecond
  var file: File
  if not open(file, temporary, fmWrite):
    return (false, "the temporary file " & temporary & " could not be created")
  var wrote = true
  try:
    file.write(content)
    file.flushFile()
  except CatchableError, OSError:
    wrote = false
  finally:
    file.close()
  if not wrote:
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, "the temporary file " & temporary & " could not be written")
  if not syncFile(temporary):
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, "the file " & temporary &
      " could not be synchronised, so nothing is published")
  try:
    moveFile(temporary, path)
  except CatchableError, OSError:
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, "the file " & path & " could not be replaced")
  if not syncDirectory(directory):
    return (false, "the directory " & directory &
      " could not be synchronised, so the publication of " & path &
      " is not reported as complete")
  (true, "")

proc publishExclusive*(path, content: string):
                      tuple[ok: bool, reason: string] =
  ## Publish `content` at `path` **once**, durably and atomically.
  ##
  ## ## Exclusivity and atomic visibility are two different guarantees
  ##
  ## `O_CREAT|O_EXCL` guarantees **exclusive creation**: exactly one publisher
  ## can create the destination and every other one is told that it already
  ## exists. It does not guarantee that a **reader** of the destination sees a
  ## complete document. A destination created that way and then written in
  ## place is observable, by any reader and after any crash, as an empty or
  ## partially written file - and because the name is published once, such a
  ## file is never repaired: the truncated bytes become the immutable record.
  ##
  ## So the content is written to an **exclusive temporary** in the
  ## destination directory, synchronised, and only then made visible under
  ## the destination name by `link(2)`, which creates the destination
  ## **exclusively and atomically**: it either fails with `EEXIST` or the
  ## destination names the complete, already synchronised content. There is
  ## no instant at which the destination exists and is incomplete.
  ##
  ## ## The order is the durability contract
  ##
  ## 1. create the exclusive temporary, write all bytes, `fsync` it;
  ## 2. link the temporary to the destination (atomic no-replace publish);
  ## 3. unlink the temporary, `fsync` the directory.
  ##
  ## A caller may report the publication as complete only when every step
  ## succeeded. A failed file synchronisation publishes **nothing** - the
  ## temporary is removed and the destination was never created - and a
  ## failed directory synchronisation is reported as an incomplete
  ## publication, never as a warning.
  let directory = parentDir(path)
  if directory.len == 0:
    return (false, "the path " & path & " has no directory")
  if not ensureDirectory(directory):
    return (false, "the directory " & directory & " could not be created")
  # The temporary carries the process identity, a monotonic-ish instant and a
  # collision counter. It is itself created with `O_CREAT|O_EXCL`, so two
  # publishers in the same directory can never share a temporary and destroy
  # each other's content.
  var temporary = ""
  var temporaryFd: cint = -1
  for attempt in 0 .. 7:
    let candidate = path & ".tmp." & $getCurrentProcessId() & "." &
      $epochTime().int64 & "." & $getTime().nanosecond & "." & $attempt
    let fd = posix.open(candidate.cstring, O_WRONLY or O_CREAT or O_EXCL,
                        Mode(S_IRUSR or S_IWUSR))
    if fd >= 0:
      temporary = candidate
      temporaryFd = fd
      break
    if errno != EEXIST:
      return (false, "the temporary file of " & path & " could not be created")
  if temporaryFd < 0:
    return (false, "the temporary file of " & path & " could not be created")
  var written = 0
  while written < content.len:
    let chunk = posix.write(temporaryFd, unsafeAddr content[written],
                            content.len - written)
    if chunk <= 0:
      discard posix.close(temporaryFd)
      try: removeFile(temporary) except CatchableError, OSError: discard
      return (false, "the document " & path & " could not be written")
    written += int(chunk)
  var synced = fsync(temporaryFd) == 0
  when defined(ironkeeperTestSeams):
    if syncFailureInjected:
      synced = false
  discard posix.close(temporaryFd)
  if not synced:
    # Nothing was published: the destination was never created, so there is
    # no half-written immutable record to explain away.
    try: removeFile(temporary) except CatchableError, OSError: discard
    return (false, "the document " & path &
      " could not be synchronised, so nothing is published")
  # The publication itself: `link` is atomic and never replaces an existing
  # destination, so exclusivity is still the kernel's and not a
  # check-then-act. The destination either does not exist or names the
  # complete content synchronised above.
  if posix.link(temporary.cstring, path.cstring) != 0:
    let alreadyExists = errno == EEXIST
    try: removeFile(temporary) except CatchableError, OSError: discard
    if alreadyExists or fileExists(path):
      return (false, "the document " & path & " already exists and is " &
        "published once")
    return (false, "the document " & path & " could not be published")
  # The temporary name is now a second link to the published document; its
  # removal is hygiene, not part of the visibility of `path`.
  try: removeFile(temporary) except CatchableError, OSError: discard
  if not syncDirectory(directory):
    return (false, "the directory " & directory &
      " could not be synchronised, so the publication of " & path &
      " is not reported as complete")
  (true, "")

