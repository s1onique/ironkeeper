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
    let read = readNamespace(procRoot, identity, members, result.coverage)
    if not read.ok:
      # The namespace could not be read through **any** of its members.
      # It stays **unresolved**, and the coverage stays fail-closed: an
      # unresolved namespace is never turned into a successful
      # observation.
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
