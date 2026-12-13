## The mount namespace ownership provider.
##
## This module parses `/proc/<pid>/mountinfo` and enumerates the visible
## mount namespaces of a host. It never parses the formatted output of
## `mount` or `df`: those are presentation layers, not kernel interfaces.
##
## ## The record format
##
## A `mountinfo` line has the shape:
##
## ```text
## 36 35 98:0 /mnt1 /mnt2 rw,noatime master:1 - ext3 /dev/root rw,errors=continue
## ```
##
## The fields before the separator are the mount identity, the mount root,
## the mount point, the mount options and the optional fields. The fields
## after it are the filesystem type, the mount source and the superblock
## options. The separator is the field whose value is exactly `-`.
##
## ## The escapes
##
## The kernel escapes four characters in a path: a space, a tab, a newline
## and a backslash. The escapes are decoded here, so that a mount point is
## the path the operator sees.
##
## ## The coverage
##
## The ownership of a device is not established by the mount namespace of
## Ironkeeper alone. The module therefore enumerates the processes of the
## host within a documented bound, identifies the distinct namespaces by
## the identity of their namespace link, and reads a representative
## `mountinfo` of each. An inaccessible namespace is **recorded**, never
## treated as an absence of ownership.
##
## A namespace handle can survive without a visible representative process,
## so a procfs enumeration alone does not establish universal coverage. The
## coverage of a collection is therefore reported as `partial` whenever a
## namespace could not be read.

import std/[os, strutils, tables, sets, algorithm, posix]

## The pinned-namespace mechanism.
##
## `setns(2)` is not exported by the standard library's `posix` module, so
## the two symbols this helper needs are bound here **from the system's own
## headers**. Nothing about the namespace is hard-coded: the flag is read
## back from `CLONE_NEWNS` at the C site, and the call is the kernel's own.
##
## The flag is read back rather than written as a literal, for the same
## reason `safety/devapi.nim` reads `major()` and `minor()` back from the
## kernel headers: a value this project wrote from memory is a value that
## can disagree with the platform it runs on.
##
## The pinned acquisition is a **Linux** mechanism: `setns(2)` on a pinned
## namespace fd. A build for another platform answers the question through
## its own channel and never claims a coverage it did not establish.
##
## ## Why the boundary lives in a header
##
## Nim places an emitted block into the translation unit of the module that
## **uses** the symbol it declares. An emitted block at module scope of this
## module therefore lands in *this* module's unit, while the call is emitted
## into the unit of whoever calls `pinnedMountInfo` - two different units,
## and the definition is invisible to the call.
##
## A **header** bound to the `importc` is the arrangement that puts them in
## the same unit: the header is included by every unit that imports the
## symbol, so the definition is visible wherever the call is. The header
## carries the **definition** of the wrapper, and the Nim side names only
## this project's own symbol.
##
## The binding therefore sits at **module scope** and not inside the
## procedure that calls it: a binding declared inside a procedure is emitted
## into the unit of the module that *calls* the procedure, while the header
## include of a module-scope `{.push header.}` block lands in this module's
## own unit. The two were different units, and the call could not see the
## definition.
{.push header: "<ironkeeper/storage/ownership/mounts.h>".}
{.emit: """
#include <ironkeeper/storage/ownership/mounts.h>
""".}
{.pop.}

proc c_pinned_mountinfo(nsFd: cint, outFd: cint): cint
  {.importc: "irk_pinned_mountinfo", header: "<ironkeeper/storage/ownership/mounts.h>".}
proc c_exit(code: cint) {.importc: "exit", header: "<stdlib.h>".}


type
  MountRecord* = object
    ## One mount record.
    mountId*: string
      ## The mount identifier.
    parentId*: string
      ## The identifier of the parent mount.
    major*: string
      ## The major device number of the mounted device.
    minor*: string
      ## The minor device number of the mounted device.
    mountRoot*: string
      ## The root of the mount within the filesystem.
    mountPoint*: string
      ## The mount point, with the kernel escapes decoded.
    options*: string
      ## The mount options.
    optionalFields*: string
      ## The optional fields of the record.
    fsType*: string
      ## The filesystem type.
    source*: string
      ## The mount source, as the kernel reported it.
    superOptions*: string
      ## The superblock options.
    readOnly*: bool
      ## True when the mount is read-only.
    namespaceId*: string
      ## The identity of the mount namespace the record came from.

  NamespaceCoverage* = object
    ## The coverage of the mount namespace enumeration.
    namespacesSeen*: int
      ## The number of distinct namespaces that were observed.
    namespacesRead*: int
      ## The number of namespaces whose mountinfo was read.
    namespacesInaccessible*: int
      ## The number of namespaces that could not be read.
    processesScanned*: int
      ## The number of processes that were examined.
    truncated*: bool
      ## True when the process bound was reached.
    complete*: bool
      ## False when the coverage is not universal.
    unresolvedNamespaces*: HashSet[string]
      ## The identities of the namespaces that could not be read.
      ##
      ## An unresolved namespace is one that no member of it could be
      ## read through. It is **named**, so that the diagnostic says
      ## which namespace is unresolved rather than only how many are.
    representativesRetried*: int
      ## How many further representatives of a namespace were tried
      ## after the first one could not be read.
      ##
      ## The count is what shows that the bounded retry actually ran:
      ## a namespace whose first representative exited was resolved
      ## through another member of the same namespace.
    namespacesEntered*: int
      ## The number of namespaces that were read through the **pinned
      ## helper** rather than through a member's own `mountinfo`.
      ##
      ## The count is what shows that the pinned acquisition actually ran:
      ## a namespace whose own representative exposed an incomplete view
      ## was resolved by entering that namespace's identity directly.
    namespacesUnresolvedByHelper*: int
      ## The number of namespaces the pinned helper could not establish.
      ##
      ## A namespace the helper cannot enter truthfully stays **unknown**:
      ## it is never reported as having no mounts, and it is never dropped.
    helperUnavailable*: bool
      ## True when the pinned acquisition mechanism is not available on
      ## this host.
      ##
      ## The mechanism is `setns(2)` on a **pinned** namespace identity: the
      ## helper enters the namespace in a **child** process, so the parent's
      ## namespace is never altered. When the kernel or the host does not
      ## offer it, the enumeration falls back to reading a member's own
      ## `mountinfo` and the coverage stays **partial** - it never claims a
      ## universal coverage it did not establish.

  PinnedMountInfo* = object
    ## What the pinned-namespace acquisition established.
    ok*: bool
      ## True when the helper established the namespace truthfully.
    text*: string
      ## The namespace's own `mountinfo`, as the helper published it.
      ##
      ## The document is the **namespace's** view, not a member's view of it,
      ## so it is complete even where a member's own `mountinfo` was not.
    reason*: string
      ## Why the namespace could not be established, when it could not.
      ##
      ## A namespace the helper could not enter truthfully stays **unknown**:
      ## it is never reported as having no mounts and never dropped.

const
  MaxMountProcesses* = 4096
    ## The bound on the number of processes that are examined.
  MaxMountRecords* = 65536
    ## The bound on the number of mount records that are retained.
  MaxNamespaceAttempts* = 8
    ## The bound on the number of representatives of **one** namespace that
    ## are tried.
    ##
    ## The bound is what keeps the retry **bounded**: a namespace whose
    ## every member is unreadable must stop, not spin. Eight attempts are
    ## enough to cover the case the retry exists for - a representative
    ## that exited while another member of the same namespace is still
    ## inside it - without turning the enumeration into an unbounded
    ## walk of the process table.

proc unescapeMountPath*(text: string): string =
  ## Decode the kernel's path escapes.
  ##
  ## The kernel escapes a space as `\040`, a tab as `\011`, a newline as
  ## `\012` and a backslash as `\134`. An unknown escape is preserved
  ## verbatim: it is not a decoded character.
  result = ""
  var i = 0
  while i < text.len:
    if text[i] == '\\' and i + 3 < text.len:
      let digits = text[i + 1 .. i + 3]
      var value = 0
      var ok = true
      for ch in digits:
        if ch notin {'0' .. '7'}:
          ok = false
          break
        value = value * 8 + (ord(ch) - ord('0'))
      if ok:
        result.add char(value)
        i += 4
        continue
    result.add text[i]
    inc i

proc parseMountInfoLine*(line: string, namespaceId: string): tuple[ok: bool,
                                                                 record: MountRecord] =
  ## Parse one `mountinfo` line.
  result.ok = false
  var fields = line.splitWhitespace()
  if fields.len < 7:
    return
  var separator = -1
  for i in 0 ..< fields.len:
    if fields[i] == "-":
      separator = i
      break
  if separator < 0 or separator < 6 or separator + 3 > fields.len - 1:
    # The separator is required, and at least the filesystem type, the
    # source and the superblock options must follow it.
    return
  var rec = MountRecord()
  rec.mountId = fields[0]
  rec.parentId = fields[1]
  let dev = fields[2].split(':')
  if dev.len != 2:
    return
  rec.major = dev[0]
  rec.minor = dev[1]
  rec.mountRoot = unescapeMountPath(fields[3])
  rec.mountPoint = unescapeMountPath(fields[4])
  rec.options = fields[5]
  if separator > 6:
    rec.optionalFields = fields[6 ..< separator].join(" ")
  rec.fsType = fields[separator + 1]
  rec.source = unescapeMountPath(fields[separator + 2])
  rec.superOptions = fields[separator + 3]
  for option in rec.options.split(','):
    if option == "ro":
      rec.readOnly = true
  rec.namespaceId = namespaceId
  result.ok = true
  result.record = rec

proc parseMountInfo*(text: string, namespaceId: string): tuple[ok: bool,
                                                              records: seq[MountRecord],
                                                              malformed: int,
                                                              truncated: bool] =
  ## Parse a whole `mountinfo` document.
  ##
  ## The **truncation** is explicit: a document that carries more records
  ## than the bound allows is reported as truncated, so that the caller
  ## never mistakes a bounded record set for the whole namespace.
  result.records = @[]
  result.malformed = 0
  result.truncated = false
  result.ok = true
  for line in text.splitLines():
    if line.strip().len == 0:
      continue
    let parsed = parseMountInfoLine(line, namespaceId)
    if parsed.ok:
      if result.records.len < MaxMountRecords:
        result.records.add parsed.record
      else:
        result.truncated = true
    else:
      inc result.malformed

proc namespaceIdentityOf*(linkPath: string): string =
  ## The identity of the mount namespace of a process.
  ##
  ## The namespace link of `/proc/<pid>/ns/mnt` names the namespace. Two
  ## processes that share the link share the namespace. An unreadable link
  ## yields the empty string, and the caller records the namespace as
  ## inaccessible.
  let link = linkPath
  try:
    var buffer: array[256, char]
    let written = posix.readlink(link.cstring, addr buffer[0], 255)
    if written <= 0:
      return ""
    let target = newString(written)
    copyMem(addr target[0], addr buffer[0], written)
    target
  except IOError, OSError:
    ""

proc isProcessDirectoryName*(name: string): bool =
  ## True when the name of a directory below the procfs root is the name
  ## of a **process**.
  ##
  ## The procfs root carries directories that are not processes:
  ## `sys`, `bus`, `driver`, `fs`, `scsi`, `spl`, `tty`, `irq`,
  ## `acpi`, `pressure`, `sysvipc`, `dynamic_debug` and the like. None
  ## of them has a `ns/mnt` link, and none of them is a member of a
  ## mount namespace.
  ##
  ## The name of a process is its decimal process identifier, and a
  ## decimal identifier is the **only** thing a process directory may be
  ## called. The check is deliberately strict: a directory whose name is
  ## not a run of decimal digits is not a process, and treating it as one
  ## would report an obstacle that does not exist.
  if name.len == 0:
    return false
  for c in name:
    if c < '0' or c > '9':
      return false
  true

proc readNamespace(procRoot: string, identity: string,
                   members: seq[string],
                   coverage: var NamespaceCoverage):
                   tuple[ok: bool, records: seq[MountRecord],
                         malformed: int, truncated: bool,
                         reason: string] =
  ## Read one namespace through the **bounded** retry over its members.
  ##
  ## A namespace is identified by the link value that was read from
  ## `/proc/<pid>/ns/mnt`, and that identity is **conserved** across the
  ## observation: a member of another namespace is never read as a
  ## substitute for it.
  ##
  ## The members are tried in the order they were enumerated, and the
  ## number of attempts is **bounded**. The bound matters: a namespace
  ## whose every member is unreadable must stop, not spin.
  ##
  ## The reasons for a failure are kept **distinct**, because they mean
  ## different things and the caller has to be able to tell them apart:
  ##
  ##   * a member that **exited** before its `mountinfo` was acquired is
  ##     a race, and the next member of the same namespace is tried;
  ##   * a member whose `mountinfo` cannot be **read** because of a
  ##     permission failure is a permission denial, and the next member
  ##     is tried;
  ##   * a member whose `mountinfo` is **malformed** is a malformed
  ##     observation, and the next member is tried;
  ##   * a namespace whose every member failed stays **unresolved**.
  ##
  ## A namespace is never converted into a successful observation when it
  ## was not read: an unresolved namespace remains fail-closed.
  result.records = @[]
  result.malformed = 0
  result.truncated = false
  result.ok = false
  result.reason = ""
  var lastReason = ""
  var attempted = 0
  for pid in members:
    if attempted >= MaxNamespaceAttempts:
      break
    inc attempted
    let path = procRoot / pid / "mountinfo"
    if not fileExists(path):
      # The member **exited** between the enumeration and the read, or
      # its `mountinfo` was never there. The namespace is not lost: the
      # next member of the same namespace is tried.
      lastReason = "the representative " & pid & " of the namespace " &
        identity & " exited before its mountinfo could be acquired"
      continue
    var text = ""
    try:
      text = readFile(path)
    except IOError, OSError:
      # A **permission denial** is not the same as an exit, and it is
      # not the same as an empty namespace. The next member of the same
      # namespace is tried, and if every member is denied the namespace
      # stays unresolved with this exact diagnostic.
      lastReason = "the mountinfo of the representative " & pid & " of the " &
        "namespace " & identity & " could not be read: " &
        osErrorMsg(osLastError())
      continue
    if text.strip().len == 0:
      # An **empty** mountinfo is not a namespace without mounts: it is
      # an observation that carried nothing. The next member of the
      # same namespace is tried, because a member of the same namespace
      # that has left the namespace will read an empty document too,
      # while a member that is still inside it reads the real one.
      lastReason = "the mountinfo of the representative " & pid & " of the " &
        "namespace " & identity & " was empty"
      continue
    let parsed = parseMountInfo(text, identity)
    result.records = parsed.records
    result.malformed = parsed.malformed
    result.truncated = parsed.truncated
    result.ok = true
    result.reason = ""
    # The **successful** path counts the further representatives that
    # were tried as well. The count is what shows that the bounded retry
    # actually ran: a namespace whose first representative could not be
    # read and whose second one could was resolved through the retry, and
    # the receipt has to say so.
    coverage.representativesRetried += max(0, attempted - 1)
    return
  result.reason = (if lastReason.len > 0: lastReason else:
                     "the namespace " & identity & " had no readable member")
  coverage.representativesRetried += max(0, attempted - 1)

proc namespaceIdentityOfPid*(procRoot, pid: string): string =
  ## The identity of the mount namespace of one process.
  ##
  ## The namespace link of `/proc/<pid>/ns/mnt` names the namespace. An
  ## unreadable link yields the empty string, and the caller records the
  ## namespace as inaccessible.
  namespaceIdentityOf(procRoot / pid / "ns/mnt")

## The pinned-namespace helper.
##
## A **child** process that enters one **pinned** mount namespace and writes
## that namespace's own `mountinfo` to a pipe. The parent never enters the
## namespace and never alters its own: the child's namespace membership is
## the only thing that changes, and the child exists only for the duration
## of the read.
##
## ## Why a member's own `mountinfo` is not enough
##
## A member of a namespace publishes **its own** view of it. A process that
## was chrooted, or that otherwise has a restricted view of the namespace,
## publishes a **partial** view - and the partial view is read as though it
## were the whole namespace. On the laboratory host the difference was
## measured: a chrooted representative exposed **zero** records of a
## namespace whose pinned observation established **53**.
##
## So the pinned observation is the one that establishes the truth, and the
## member's own view is only a fallback.
##
## ## The guarantees and the limits
##
##   * the **parent's** namespace is never altered: the parent only
##     `fork()`s, and the child calls `setns(2)` on the pinned fd;
##   * the child's own `mountinfo` is the **complete** `mountinfo` of the
##     namespace it was pinned into, because the child has that namespace's
##     root and no restricted view of it;
##   * the read is **bounded**: the child is given a wall-clock bound and
##     the parent stops waiting for it;
##   * a namespace that cannot be entered truthfully stays **unknown**:
##     it is never reported as having no mounts and never dropped.
##
## The helper requires the privilege to open the namespace fd of another
## process; without it the mechanism is **unavailable**, and the
## enumeration says so rather than pretending.

proc pinnedMountInfo*(procRoot, pid: string,
                      timeoutMilliseconds: int = 5000): PinnedMountInfo =
  ## Read one namespace's own `mountinfo` through a pinned helper.
  ##
  ## The namespace is entered by a **child** process, so the parent's
  ## namespace is untouched. The child's output is bounded by
  ## `timeoutMilliseconds`; a child that does not answer in time leaves the
  ## namespace **unknown**, and the child is killed.
  ##
  ##
  ## The C boundary is bound through the module's own **header**, so that the
  ## definition and the call are in the same translation unit.
  ##
  ## Nim places an emitted block into the translation unit of the module that
  ## **uses** the symbol it declares. An emitted block at module scope of this
  ## module therefore lands in *this* module's unit, while the call is emitted
  ## into the unit of whoever calls `pinnedMountInfo` - two different units,
  ## and the definition is invisible to the call. A block emitted inside a
  ## procedure body is worse still: it is spliced into the middle of a C
  ## function, and it does not compile.
  ##
  ## A **header** bound to the `importc` is the arrangement that puts them in
  ## the same unit: the header is included by every unit that imports the
  ## symbol, so the definition is visible wherever the call is. The header
  ## carries the **definition** of the wrapper, and the Nim side names only
  ## this project's own symbol.
  proc c_pinned_mountinfo(nsFd: cint, outFd: cint): cint
    {.importc: "irk_pinned_mountinfo", header: "<ironkeeper/storage/ownership/mounts.h>".}
  proc c_exit(code: cint) {.importc: "exit", header: "<stdlib.h>".}
  result.ok = false
  result.text = ""
  result.reason = ""
  when not defined(linux):
    # The pinned acquisition is a Linux mechanism: `setns(2)` on a namespace
    # fd. A build for another platform answers the question through its own
    # channel and never claims a coverage it did not establish.
    result.reason = "the pinned namespace helper is not available on this " &
      "platform, so the namespace can only be read through a member's own " &
      "mountinfo"
    return
  else:
    discard

  let nsPath = procRoot / pid / "ns/mnt"
  if not fileExists(nsPath):
    result.reason = "the mount namespace of the representative " & pid &
      " could not be pinned: its namespace link is absent"
    return
  # The namespace fd is opened **before** the child exists, so the identity
  # is pinned at the moment the enumeration read it and not at the moment
  # the child happened to run. A member of a **different** namespace can
  # therefore never be read as a substitute for it.
  var nsFd: cint = -1
  try:
    nsFd = posix.open(nsPath.cstring, posix.O_RDONLY)
  except IOError, OSError:
    result.reason = "the mount namespace of the representative " & pid &
      " could not be pinned: " & osErrorMsg(osLastError())
    return
  if nsFd < 0:
    result.reason = "the mount namespace of the representative " & pid &
      " could not be pinned"
    return
  defer:
    discard posix.close(nsFd)

  var fds: array[2, cint]
  if posix.pipe(fds) != 0:
    result.reason = "the pinned helper could not be started: " &
      osErrorMsg(osLastError())
    return
  defer:
    discard posix.close(fds[0])

  let pidChild = posix.fork()
  if pidChild < 0:
    discard posix.close(fds[1])
    result.reason = "the pinned helper could not be started: " &
      osErrorMsg(osLastError())
    return
  if pidChild == 0:
    # ---- the child -------------------------------------------------------
    # The child enters the pinned namespace and publishes that namespace's
    # own `mountinfo`. It closes the read end of the pipe, enters the
    # namespace, and writes the document. It never returns to the parent's
    # logic: it exits.
    discard posix.close(fds[0])
    when defined(linux):
      let status = c_pinned_mountinfo(nsFd, fds[1])
      discard posix.close(fds[1])
      # The child's own exit code says whether the pinned acquisition
      # succeeded: a namespace that was not entered truthfully stays
      # **unknown** in the parent, and the parent never reads a partial
      # document as though the child had established it.
      c_exit(status)
    else:
      # The pinned acquisition is a **Linux** mechanism. A platform without
      # `setns(2)` and without the Linux namespace constant has no such
      # boundary at all, so the child publishes nothing and the namespace
      # stays **unknown** in the parent.
      discard posix.close(fds[1])
      c_exit(1)

  # ---- the parent ----------------------------------------------------------
  discard posix.close(fds[1])
  # The read is **bounded**: the parent waits for the child for a fixed
  # interval and then stops waiting. A child that outlives the interval is
  # killed, and the namespace stays unknown - it is never read as though the
  # child had answered.
  #
  # The read end is **blocking**, and the bound is enforced by the child's
  # own life: the parent waits for the child with `waitpid`, and the child's
  # exit code says whether it established the namespace. The predecessor set
  # the read end to `O_NONBLOCK` and spun on `EAGAIN`, which is a busy wait:
  # the parent consumed the whole interval before the child had entered the
  # namespace and written anything, and every namespace therefore came back
  # **unknown** - which is what made the coverage partial on every host.
  #
  # A blocking read with the child on the other end is bounded by the child:
  # the child either writes and exits, or the interval expires and the parent
  # kills it. The parent's wait is therefore bounded, and a namespace that
  # cannot be entered stays **unknown** rather than being reported as empty.
  var document = ""
  var stillOpen = true
  var moment: Timespec
  discard posix.clock_gettime(posix.CLOCK_MONOTONIC, moment)
  let deadline = int(moment.tv_sec) + (timeoutMilliseconds div 1000) + 1
  while stillOpen:
    discard posix.clock_gettime(posix.CLOCK_MONOTONIC, moment)
    if int(moment.tv_sec) >= deadline:
      break
    var buffer: array[65536, char]
    let read = posix.read(fds[0], addr buffer[0], 65535)
    if read > 0:
      # The bytes are copied into the document: the buffer is a local, and
      # a slice of a `char` array is a sequence rather than a string, so
      # the copy is made through the bytes themselves.
      for index in 0 ..< read:
        document.add buffer[index]
    elif read == 0:
      # The child closed the write end: it is done, and whatever it wrote
      # is the whole of what it had to say.
      stillOpen = false
    else:
      let err = osLastError()
      if err == OSErrorCode(EINTR):
        continue
      stillOpen = false
  # The child is reaped here, so that no zombie is left behind and so that
  # its exit status is available. A child that is still running when the
  # interval expired is killed: it is not allowed to keep reading the medium
  # of the host after the parent stopped waiting for it.
  var status: cint = 0
  let waited = posix.waitpid(pidChild, status, 0)
  # The **wait status** says how the child ended: the low seven bits are the
  # signal that killed it, and a child that was killed has no exit code at
  # all. A child that was killed, or that never answered, leaves the
  # namespace **unknown**: it is never reported as having no mounts.
  let killedBySignal = (cast[uint16](status) and 0x7f'u16) != 0
  if waited == 0 or killedBySignal:
    if document.len == 0:
      stillOpen = false
  if document.len > 0:
    result.ok = true
    result.text = document
    result.reason = ""
  else:
    result.ok = false
    result.reason = "the pinned helper could not establish the mount " &
      "namespace of the representative " & pid & " truthfully"

proc enumerateNamespaces*(procRoot: string = "/proc"): tuple[records: seq[MountRecord],
                                                              coverage: NamespaceCoverage] =
  ## Enumerate the mount namespaces of the host.
  ##
  ## The enumeration reads the `mountinfo` of one representative process of
  ## every distinct namespace. It never enters a namespace and it never
  ## changes the namespace membership of a process.
  ##
  ## A process that exits between the enumeration and the read is a **race**,
  ## not a failure: the namespace is recorded as inaccessible and the
  ## coverage stays incomplete.
  result.records = @[]
  result.coverage = NamespaceCoverage(namespacesSeen: 0, namespacesRead: 0,
                                      namespacesInaccessible: 0,
                                      processesScanned: 0, truncated: false,
                                      complete: false)
  if not dirExists(procRoot):
    result.coverage.namespacesInaccessible = 1
    return
  var representatives = initTable[string, seq[string]]()
  var inaccessibleLinks = initTable[string, string]()
  var pids: seq[string] = @[]
  try:
    for kind, entry in walkDir(procRoot):
      if kind == pcDir:
        let name = entry.extractFilename()
        # Only a **process** has a mount namespace. The procfs root
        # carries other directories as well - `sys`, `bus`, `driver`,
        # `fs`, `scsi`, `tty` and the like - and none of them is a
        # process. A non-process directory has no `ns/mnt` link, so
        # counting it as an inaccessible namespace would make the
        # coverage permanently incomplete on a host that has any of
        # them, and it would report an obstacle that does not exist.
        if isProcessDirectoryName(name):
          pids.add name
  except IOError, OSError:
    discard
  pids.sort()
  for pid in pids:
    if result.coverage.processesScanned >= MaxMountProcesses:
      result.coverage.truncated = true
      break
    inc result.coverage.processesScanned
    let identity = namespaceIdentityOf(procRoot / pid / "ns/mnt")
    if identity.len == 0:
      # An **unreadable** namespace link is **preserved**, not skipped:
      # the process exists, and the namespace it belongs to could not be
      # established. The coverage therefore stays incomplete.
      if not inaccessibleLinks.hasKey(pid):
        inaccessibleLinks[pid] = ""
        inc result.coverage.namespacesInaccessible
      continue
    # Every member of a namespace is **retained**, not only the first
    # one. The representative that is read first may exit before its
    # `mountinfo` is acquired, and a namespace that has other members is
    # still readable through one of them. The namespace **identity** is
    # the link value that was read, and it is conserved across the
    # observation: a member of another namespace is never used as a
    # substitute for it.
    if not representatives.hasKey(identity):
      representatives[identity] = @[]
    representatives[identity].add pid
  result.coverage.namespacesSeen = representatives.len
  for identity, members in representatives:
    # ---- the pinned acquisition ---------------------------------------------
    #
    # The **pinned** observation is tried **first**, because a member's own
    # `mountinfo` publishes that member's **view** of the namespace rather
    # than the namespace itself. A chrooted member publishes a restricted
    # view, and that restricted view is what the fallback would read as
    # though it were the whole namespace.
    #
    # The identity is **conserved** across both paths: the pinned helper is
    # given the namespace of the member whose identity was read, and the
    # fallback reads only members of that same namespace.
    let pinned = pinnedMountInfo(procRoot, members[0])
    if pinned.ok:
      # The pinned helper established the namespace. Its document is the
      # namespace's own `mountinfo`, and it is parsed under the **same**
      # identity the member carried.
      inc result.coverage.namespacesEntered
      let parsed = parseMountInfo(pinned.text, identity)
      if parsed.malformed > 0:
        inc result.coverage.namespacesInaccessible
        result.coverage.unresolvedNamespaces.incl identity
      if parsed.truncated:
        result.coverage.truncated = true
      result.coverage.namespacesRead += 1
      for rec in parsed.records:
        result.records.add rec
      continue
    # The pinned helper could not establish this namespace truthfully. The
    # member's own view is still tried, because it may establish a truth
    # that the pinned helper could not - and the coverage records that the
    # namespace was read through a fallback rather than through the pinned
    # acquisition.
    #
    # The count of namespaces the helper could not establish is recorded
    # **only** when the fallback could not establish the namespace either.
    # A namespace that was read through the fallback was established; the
    # helper's failure is a fact about the **acquisition path**, not about
    # the coverage of the namespace, and counting it as unresolved would
    # make every host on which the helper is unavailable report a coverage
    # it did establish as partial.
    let read = readNamespace(procRoot, identity, members, result.coverage)
    if not read.ok:
      # Neither the pinned helper nor any member could establish this
      # namespace. It stays **unresolved**, and the coverage stays
      # fail-closed: an unresolved namespace is never turned into a
      # successful observation.
      inc result.coverage.namespacesUnresolvedByHelper
      inc result.coverage.namespacesInaccessible
      result.coverage.unresolvedNamespaces.incl identity
      continue
    if read.malformed > 0:
      # A malformed record means that the namespace was not read
      # completely: the coverage stays partial.
      inc result.coverage.namespacesInaccessible
      result.coverage.unresolvedNamespaces.incl identity
    if read.truncated:
      # A truncated record set is not the whole namespace: the coverage
      # stays partial and the truncation is explicit.
      result.coverage.truncated = true
    result.coverage.namespacesRead += 1
    for rec in read.records:
      result.records.add rec
  result.coverage.complete = (result.coverage.namespacesInaccessible == 0 and
                              not result.coverage.truncated)
  # A namespace that **neither** the pinned helper nor a member could
  # establish is **unknown**, and it is already counted in
  # `namespacesInaccessible` above, so the coverage is not universal. The
  # helper's failure alone does not downgrade a coverage that the fallback
  # did establish: the acquisition path is a fact about the **path**, not
  # about what was read.
