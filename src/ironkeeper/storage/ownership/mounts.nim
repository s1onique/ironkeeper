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

const
  MaxMountProcesses* = 4096
    ## The bound on the number of processes that are examined.
  MaxMountRecords* = 65536
    ## The bound on the number of mount records that are retained.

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
  var representatives = initTable[string, string]()
  var inaccessibleLinks = initTable[string, string]()
  var pids: seq[string] = @[]
  try:
    for kind, entry in walkDir(procRoot):
      if kind == pcDir:
        pids.add entry.extractFilename()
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
    if not representatives.hasKey(identity):
      representatives[identity] = pid
  result.coverage.namespacesSeen = representatives.len
  for identity, pid in representatives:
    let path = procRoot / pid / "mountinfo"
    if not fileExists(path):
      inc result.coverage.namespacesInaccessible
      continue
    var text = ""
    try:
      text = readFile(path)
    except IOError, OSError:
      inc result.coverage.namespacesInaccessible
      continue
    let parsed = parseMountInfo(text, identity)
    if parsed.malformed > 0:
      # A malformed record means that the namespace was not read
      # completely: the coverage stays partial.
      inc result.coverage.namespacesInaccessible
    if parsed.truncated:
      # A truncated record set is not the whole namespace: the coverage
      # stays partial and the truncation is explicit.
      result.coverage.truncated = true
    result.coverage.namespacesRead += 1
    for rec in parsed.records:
      result.records.add rec
  result.coverage.complete = (result.coverage.namespacesInaccessible == 0 and
                              not result.coverage.truncated)
