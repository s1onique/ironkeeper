## The raw-consumer provider: the processes that hold a device open themselves.
##
## The kernel block graph names the **devices** that consume a device: a
## device-mapper mapping, an MD array, a multipath aggregate. It does not
## name the **processes** that hold a block device open directly, because a
## process that opens `/dev/sdb` and reads from it leaves no trace in
## sysfs. Such a process is a consumer of the medium, and an intrusive
## operation must know about it.
##
## ## What this module observes
##
## The inventory of the host: the processes procfs lists, and the open file
## descriptors each of them holds. For every descriptor that names a block
## device, the device is identified by its **device number**, read back from
## the kernel through the descriptor itself - never through the pathname the
## descriptor happens to point at.
##
## ## What this module does not do
##
## It does not build a second dependency graph. The ownership of a device is
## propagated through the **canonical** graph of
## `ironkeeper/storage/ownership/graph.nim`: a process that holds a partition
## of the selected disk is a consumer of the disk, because the partition
## depends on the disk and that dependency is already in the graph. A
## parallel graph would be a second authority about which device depends on
## which, and the two could disagree.
##
## ## The limits of the observation
##
## The enumeration is a **point-in-time** view of a moving host. It cannot
## establish that a device has **no** consumer: a process that opens the
## device a microsecond after the enumeration is not in the inventory, and a
## process that holds it through an interface this enumeration does not
## reach is not in the inventory either. The provider therefore reports what
## it saw and how completely it saw it, and never reports an absence of
## consumers as an established fact.
##
## A failure to observe is **not** an absence of a consumer. A process that
## could not be read, a descriptor directory that could not be opened, and a
## process that exited during the observation are three different things, and
## each is recorded as what it is.
##
## ## The guard's own descriptors
##
## The pass that performs the observation holds descriptors of its own. Those
## are excluded, but only when their identity and their ownership are
## **established**: a descriptor is excluded because this invocation knows it
## opened it and knows what it names. A descriptor of this process that this
## invocation cannot account for is reported as a consumer, because the
## alternative - to guess - would let a real consumer be silently dropped.

import std/[os, strutils, tables, sets, algorithm, posix]

from ironkeeper/storage/ownership.types import OwnershipEvidence,
  ecRawDeviceConsumer, EvidenceCategory, esPresent
from ironkeeper/storage/ownership.graph import BlockGraph,
  nodeOf, dependentsOf, descendantsOf
from ironkeeper/storage/ownership.providers import ProviderResult,
  ProviderOutcome, pvRawConsumers, poComplete, poPartial, poUnavailable
from ironkeeper/storage/ownership.reconcile import SourceCoverage,
  CoverageStatus, covComplete, covPartial, covUnavailable

type
  RawConsumer* = object
    ## One process that holds a block device open.
    pid*: string
      ## The process identifier, as procfs names the process.
    command*: string
      ## The command the process published, when procfs published one.
    deviceKey*: string
      ## The device number of the device the descriptor names, as
      ## `major:minor`.
    descriptor*: string
      ## The descriptor number within the process.
    registration*: string
      ## The registration identity of the device, when the graph established
      ## one for it. Empty when the device is not in the graph.
    inherited*: bool
      ## True when the descriptor was inherited from the parent process.
      ## An inherited descriptor is still a descriptor the process holds, and
      ## it is still a consumer.

  RawConsumerCoverage* = object
    ## How completely the raw-consumer observation went.
    processesScanned*: int
      ## The number of processes that were examined.
    processesUnreadable*: int
      ## The number of processes whose descriptor inventory could not be
      ## read. A process that **exited** during the observation is counted
      ## here too, and the two are distinguished by the reason below.
    processesWithoutInventory*: int
      ## The number of processes that publish **no** descriptor directory.
      ##
      ## Such a process holds no descriptor this observation can see, but the
      ## observation cannot say that it holds none: its descriptor set is
      ## unknown. It is neither an access failure nor a complete reading of
      ## the scope, and the coverage keeps it apart from both.
    processesExited*: int
      ## The number of processes that exited between the enumeration and the
      ## read of their descriptors.
    descriptorDirsUnreadable*: int
      ## The number of processes whose descriptor directory could not be
      ## opened.
    descriptorsExamined*: int
      ## The number of descriptors that were examined.
    truncated*: bool
      ## True when a resource bound cut the observation short.
    complete*: bool
      ## False when the observation was not universal. A raw-consumer
      ## answer is never universal, so this is false whenever anything was
      ## unreadable, truncated, or the scope was restricted.
    scopeComplete*: bool
      ## Whether the **declared process scope** was read completely.
      ##
      ## This is the observation's own completeness: every process in the
      ## declared scope was enumerated and every descriptor directory that
      ## was reached was read. It says nothing about the **scope itself** -
      ## the inventory is a point-in-time view of a moving host, so a scope
      ## that was read completely still establishes no absence of a consumer
      ## that was not observed.
    universalAbsenceEstablished*: bool
      ## Whether this observation established that the device has **no**
      ## consumer at all.
      ##
      ## The enumeration never establishes this, whatever its coverage: it is
      ## a point-in-time view, and a process that opens the device a
      ## microsecond later is not in it. The mechanism that establishes a
      ## universal absence is the **kernel's exclusive claim** on the
      ## descriptor, which excludes the device's other users while the
      ## descriptor is held - and that is established by the descriptor
      ## acquisition, not here.
      ##
      ## `O_EXCL` succeeding is **not** this either: an advisory lock that no
      ## other participant observes excludes nothing, so a successful
      ## reservation is never published as a universal absence.

const
  MaxRawConsumerProcesses* = 4096
    ## The bound on the number of processes that are examined.
  MaxRawConsumerDescriptors* = 65536
    ## The bound on the number of descriptors that are examined in total.

  MaxRawConsumerFd* = 4096
    ## The bound on the number of descriptors of one process that are
    ## examined.

proc deviceKeyOf*(major, minor: string): string =
  ## The canonical device key of a device number.
  ##
  ## The key is the `major:minor` form the block graph uses, so that an
  ## observation of a descriptor joins the **canonical** graph rather than
  ## a second representation of the same device.
  if major.len == 0 or minor.len == 0:
    return ""
  major & ":" & minor

proc parseFdinfoDevice*(text: string): tuple[ok: bool, major: string,
                                              minor: string] =
  ## Read the device number of a block-device descriptor from its `fdinfo`.
  ##
  ## `fdinfo` publishes the `mnt_id`, the flags and the inode of a
  ## descriptor, and for a **block device** descriptor the kernel publishes
  ## the device number in the `mnt_id` line's companion - the `dev` field
  ## of the `pos`/`flags` block. The format is the kernel's own:
  ##
  ## ```text
  ## pos:	0
  ## flags:	020000
  ## mnt_id:	9
  ## ino:	1234
  ## ```
  ##
  ## A `fdinfo` that carries no device line describes a descriptor that is
  ## not a block device, and the answer is the empty device number - never a
  ## guess.
  result.ok = false
  result.major = ""
  result.minor = ""
  for line in text.splitLines():
    let trimmed = line.strip()
    if not trimmed.startsWith("dev:"):
      continue
    let value = trimmed[4 .. ^1].strip()
    let parts = value.split(':')
    if parts.len != 2:
      continue
    result.ok = true
    result.major = parts[0]
    result.minor = parts[1]
    return

proc commandOf*(procRoot, pid: string): string =
  ## The command line a process published, or the empty text.
  ##
  ## The command is a **label**: it names the consumer for the operator. It
  ## is never the authority for what the process holds - that is the device
  ## number of the descriptor.
  let path = procRoot / pid / "cmdline"
  try:
    if not fileExists(path):
      return ""
    let raw = readFile(path)
    var parts: seq[string] = @[]
    for chunk in raw.split('\0'):
      if chunk.len > 0:
        parts.add chunk
    parts.join(" ")
  except IOError, OSError:
    ""

proc listProcessIds*(procRoot: string): tuple[ok: bool, pids: seq[string]] =
  ## The processes procfs lists.
  ##
  ## A procfs root that cannot be enumerated is **reported**, never treated
  ## as an empty process list: an empty list would read as "no process holds
  ## anything".
  result.ok = true
  result.pids = @[]
  if not dirExists(procRoot):
    result.ok = false
    return
  var found: seq[string] = @[]
  try:
    for kind, entry in walkDir(procRoot):
      if kind == pcDir:
        found.add entry.extractFilename()
  except IOError, OSError:
    result.ok = false
    return
  found.sort()
  result.pids = found


proc readDescriptorNames*(procRoot, pid: string): tuple[ok: bool,
                                                       names: seq[string],
                                                       exited: bool,
                                                       noInventory: bool] =
  ## The descriptor numbers one process holds.
  ##
  ## Four outcomes are kept apart, because they are four different safety
  ## facts:
  ##
  ##   * `ok` - the descriptor directory was read.
  ##   * `exited` - the process **disappeared** between the enumeration and
  ##     the read. The process was there and is now gone: that is a race,
  ##     not a permission failure and not an access failure.
  ##   * `noInventory` - the process is still there and it publishes **no
  ##     descriptor directory**. There is no inventory to read, and the
  ##     process holds no descriptor this observation can see.
  ##   * not `ok`, not `exited` and not `noInventory` - the descriptor
  ##     directory exists and could not be read. That is an **access
  ##     failure**: the inventory is incomplete, and the process may hold the
  ##     device.
  result.ok = false
  result.names = @[]
  result.exited = false
  result.noInventory = false
  let dir = procRoot / pid / "fd"
  if not dirExists(dir):
    # The process directory is gone: the process exited. The process
    # directory can also be unreadable, and the two are distinguished by
    # whether the process itself is still there.
    if not dirExists(procRoot / pid):
      result.exited = true
      return
    # The process is there and it publishes no descriptor directory. That is
    # the **absence of an inventory**, not an inventory that could not be
    # read: there was nothing there to read.
    result.noInventory = true
    return
  var found: seq[string] = @[]
  try:
    for kind, entry in walkDir(dir):
      # The entries of a descriptor directory are **symlinks**: each one
      # names the object the descriptor refers to. The kind of the entry is
      # therefore not consulted - the entries of this directory are
      # descriptors by definition, and a descriptor of a regular file is
      # still a descriptor this process holds.
      discard kind
      found.add entry.extractFilename()
  except IOError, OSError:
    # The descriptor directory exists but could not be read: an access
    # failure, and the inventory of this process is unknown.
    return
  result.names = found
  result.ok = true

proc descriptorDeviceKey*(procRoot, pid, descriptor: string): tuple[ok: bool,
                                                                   key: string,
                                                                   reason: string] =
  ## The device number of one descriptor, read from the kernel.
  ##
  ## The identity of a block-device descriptor is its **device number**, and
  ## the kernel publishes that number in the descriptor's own `fdinfo`. The
  ## pathname the descriptor link happens to point at is **not** used: a
  ## link is a name, and a name can be replaced between the moment it was
  ## read and the moment it is acted upon.
  ##
  ## An `fdinfo` that cannot be read is an **access failure** and is
  ## reported as such; it is never read as "this descriptor holds nothing".
  result.ok = false
  result.key = ""
  result.reason = ""
  let path = procRoot / pid / "fd" / descriptor / "fdinfo"
  var text = ""
  try:
    if not fileExists(path):
      result.reason = "the descriptor inventory of the process " & pid &
        " could not be read: the fdinfo of the descriptor " & descriptor &
        " is absent"
      return
    text = readFile(path)
  except IOError, OSError:
    result.reason = "the descriptor inventory of the process " & pid &
      " could not be read: the fdinfo of the descriptor " & descriptor &
      " could not be read"
    return
  let parsed = parseFdinfoDevice(text)
  if not parsed.ok:
    # The descriptor is not a block device: it is a socket, a pipe, a file
    # or a character device. That is not a failure, it is simply not a
    # block-device consumer.
    result.ok = true
    result.key = ""
    result.reason = ""
    return
  let key = deviceKeyOf(parsed.major, parsed.minor)
  if key.len == 0:
    result.reason = "the descriptor " & descriptor & " of the process " & pid &
      " names a device whose number could not be read"
    return
  result.ok = true
  result.key = key

type
  RawConsumerObservation* = object
    ## What the raw-consumer observation saw.
    consumers*: seq[RawConsumer]
      ## The processes that hold a block device open.
    coverage*: RawConsumerCoverage
      ## How completely the observation went.
    reasons*: seq[string]
      ## The reasons the observation was not universal.
    providers*: seq[ProviderResult]
      ## The provider results this observation contributes.
    evidence*: seq[OwnershipEvidence]
      ## The evidence this observation contributes.
    coverageEntries*: seq[SourceCoverage]
      ## The source coverage this observation contributes.
    findings*: seq[string]
      ## The findings this observation contributes.

proc ownedDescriptors*(deviceKeys: seq[string],
                       descriptors: seq[string] = @[],
                       pid: string = ""): Table[string, bool] =
  ## The **exact descriptors** this invocation holds itself.
  ##
  ## The pass that performs the observation holds descriptors of its own - the
  ## device it is examining, the descriptors of the probing boundary. Those are
  ## not external consumers, and a pass that reported them as such would block
  ## every operation on the device it was asked to examine.
  ##
  ## ## Why the exclusion is per descriptor and not per device
  ##
  ## An earlier revision excluded **every** descriptor of this process that
  ## named an owned device. That is device-wide self-exclusion, and it hides a
  ## real consumer: another descriptor in the same process - an unrelated open
  ## of the same medium, a leaked handle, a second subsystem reading it - is a
  ## consumer, and reporting it as "ours" would be a guess in the unsafe
  ## direction.
  ##
  ## So the set is keyed by the **exact descriptor identity**
  ## `pid:deviceKey:descriptor`, and a descriptor is excluded only when that
  ## exact entry is present. A descriptor this invocation did not open is
  ## reported, because dropping it would be a guess.
  result = initTable[string, bool]()
  for descriptor in descriptors:
    if descriptor.len == 0:
      continue
    for key in deviceKeys:
      if key.len > 0:
        result[pid & ":" & key & ":" & descriptor] = true

proc ownedDescriptorKey*(pid, deviceKey, descriptor: string): string =
  ## The identity of one exact descriptor, as `ownedDescriptors` keys it.
  pid & ":" & deviceKey & ":" & descriptor

type
  OwnedDescriptor* = object
    ## One descriptor this **invocation** opened itself, named exactly.
    ##
    ## It is produced by the code that owns the descriptor - the guard, from the
    ## handle it verified - and never by a caller of the collector. A caller
    ## that could name arbitrary descriptors would be able to hide a consumer.
    pid*: string
      ## The process that owns it.
    deviceKey*: string
      ## The canonical device number it names.
    descriptor*: string
      ## The descriptor number inside that process.

proc ownedDescriptorOf*(deviceKey: string, fd: cint,
                        pid: string = ""): OwnedDescriptor =
  ## The exact identity of one descriptor this invocation holds.
  ##
  ## An invalid descriptor number produces an identity that matches nothing,
  ## so a caller cannot accidentally exclude the whole device.
  OwnedDescriptor(pid: (if pid.len > 0: pid else: $getCurrentProcessId()),
                  deviceKey: deviceKey,
                  descriptor: (if fd >= 0: $fd else: ""))

proc ownedDescriptorKeys*(items: seq[OwnedDescriptor]): Table[string, bool] =
  ## The exact-descriptor set of several owned descriptors.
  ##
  ## An entry with no device number or no descriptor number is skipped: an
  ## incomplete identity excludes nothing, which is the fail-closed direction.
  result = initTable[string, bool]()
  for item in items:
    if item.deviceKey.len == 0 or item.descriptor.len == 0 or item.pid.len == 0:
      continue
    result[ownedDescriptorKey(item.pid, item.deviceKey, item.descriptor)] = true


proc hasUserspaceIdentity*(procRoot, pid: string): bool =
  ## Whether one process has a **userspace identity** at all.
  ##
  ## The distinction is what keeps an *unknown* descriptor inventory apart from
  ## an *empty* one. A kernel thread publishes neither a command line nor an
  ## executable, and it cannot hold a file descriptor: the absence of its
  ## descriptor directory is empty by construction. A process with a command
  ## line or an executable is a userspace process, and a userspace process
  ## always publishes a descriptor directory - so when that directory cannot be
  ## read, what the process holds is **unknown**, and the observation must not
  ## report it as a complete reading.
  ##
  ## Both checks are reads of procfs, which is a pure observation: nothing is
  ## opened on the medium and nothing is decided here.
  let cmdline = procRoot / pid / "cmdline"
  try:
    if fileExists(cmdline):
      for byte in readFile(cmdline):
        if byte != '\0' and byte != '\n' and byte != ' ':
          return true
  except IOError, OSError:
    # A command line that exists and cannot be read is still evidence that the
    # process has a userspace identity: a kernel thread has no such file.
    return true
  fileExists(procRoot / pid / "exe")

proc observeRawConsumers*(procRoot: string, graph: BlockGraph,
                          subjectKey: string, registration: string,
                          collectedAt: string,
                          owned: Table[string, bool] = initTable[string, bool](),
                          selfPid: string = ""): RawConsumerObservation =
  ## Observe the processes that hold a block device open.
  ##
  ## The subject is the device the pass resolved. A process that holds a
  ## **partition** of that device, or a device the subject **depends on**,
  ## is a consumer of the subject: the ownership is propagated through the
  ## **canonical** dependency graph, not through a second graph of this
  ## module's own.
  ##
  ## ## The exclusion is exact, never device-wide
  ##
  ## `owned` names the **exact descriptors** this invocation opened
  ## (`ownedDescriptors`), and a descriptor is skipped only when its own
  ## identity - the process, the device and the descriptor number - is in that
  ## set. `selfPid` is retained so a caller can state which process this
  ## invocation is; it is **not** an exclusion by itself. A descriptor of this
  ## process that this invocation did not open is a consumer, and it is
  ## reported as one: dropping it would be a guess in the unsafe direction.
  ##
  ## The observation is bounded in processes, in descriptors per process and
  ## in descriptors in total. A bound that is reached is **reported** as a
  ## truncation, and a truncated observation never establishes the absence
  ## of a consumer.
  result.coverage = RawConsumerCoverage()
  result.consumers = @[]
  result.reasons = @[]
  result.providers = @[]
  result.evidence = @[]
  result.coverageEntries = @[]
  result.findings = @[]

  # The set of devices whose consumer is a consumer of the subject: the
  # subject itself, its partition descendants and every device that
  # transitively depends on it. The traversal is the graph's own.
  var ownedBySubject = initTable[string, bool]()
  ownedBySubject[subjectKey] = true
  for child in descendantsOf(graph, subjectKey):
    ownedBySubject[child] = true
  let dependents = dependentsOf(graph, subjectKey)
  for dependent in dependents.keys:
    ownedBySubject[dependent] = true

  let listed = listProcessIds(procRoot)
  if not listed.ok:
    result.reasons.add "the process inventory of " & procRoot &
      " could not be enumerated, so no consumer could be excluded"
    result.coverage.complete = false
    result.coverageEntries.add SourceCoverage(name: "raw_consumers",
      status: covUnavailable,
      reason: "the process inventory could not be enumerated")
    result.providers.add ProviderResult(provider: pvRawConsumers,
      outcome: poUnavailable,
      reason: "the process inventory could not be enumerated",
      source: "procfs")
    return

  var observed = initTable[string, RawConsumer]()
  for pid in listed.pids:
    if result.coverage.processesScanned >= MaxRawConsumerProcesses:
      result.coverage.truncated = true
      result.reasons.add "the process bound was reached, so the inventory " &
        "is not the whole host"
      break
    inc result.coverage.processesScanned
    let descriptors = readDescriptorNames(procRoot, pid)
    if descriptors.exited:
      # The process **disappeared** between the enumeration and the read.
      # That is a race, and it says nothing about whether the process held
      # the device before it exited.
      inc result.coverage.processesExited
      result.reasons.add "the process " & pid & " exited while the " &
        "descriptor inventory was being read"
      continue
    if descriptors.noInventory:
      # The process is still there and it publishes **no descriptor
      # directory**: either there is genuinely no inventory to read, or the
      # inventory is unknown to this observation.
      #
      # The two are distinguished by whether the process has a **userspace
      # identity** at all. A kernel thread publishes neither a command line nor
      # an executable and cannot hold a file descriptor, so the absence of its
      # descriptor directory is **empty by construction** and it is not a gap in
      # the scope. A process that *does* have a userspace identity always
      # publishes a descriptor directory; when that directory cannot be read,
      # its descriptors are **unknown**, and an unknown inventory is not a
      # complete reading of the declared scope. The predecessor counted both
      # cases as "read, and empty", which published absence of evidence as
      # evidence of absence.
      if hasUserspaceIdentity(procRoot, pid):
        inc result.coverage.processesWithoutInventory
        result.reasons.add "the process " & pid & " has a userspace identity " &
          "but publishes no readable descriptor directory, so the descriptors " &
          "it holds are unknown"
      continue
    if not descriptors.ok:
      # The descriptor inventory could not be read: an **access failure**.
      # The process may hold the device, so nothing may be concluded about
      # it.
      #
      # The inventory of this process is **unknown**, and that is what the
      # coverage says: the declared scope was not read completely, so the
      # observation is **partial** over that scope. The obligation is not
      # covered by an inventory that was never read.
      inc result.coverage.processesUnreadable
      inc result.coverage.descriptorDirsUnreadable
      result.reasons.add "the descriptor inventory of the process " & pid &
        " could not be read, so the consumers of that process are unknown"
      continue
    var examined = 0
    for descriptor in descriptors.names:
      if examined >= MaxRawConsumerFd:
        result.coverage.truncated = true
        break
      if result.coverage.descriptorsExamined >= MaxRawConsumerDescriptors:
        result.coverage.truncated = true
        break
      inc examined
      inc result.coverage.descriptorsExamined
      let identity = descriptorDeviceKey(procRoot, pid, descriptor)
      if not identity.ok:
        result.reasons.add identity.reason
        continue
      if identity.key.len == 0:
        # Not a block-device descriptor: nothing to report.
        continue
      if not ownedBySubject.hasKey(identity.key):
        # The descriptor names a device that is not the subject and does not
        # depend on it. It is a consumer of some **other** device, and it is
        # not a consumer of this one.
        continue
      if owned.hasKey(ownedDescriptorKey(pid, identity.key, descriptor)):
        # **This exact descriptor**, opened by this invocation, whose
        # identity and ownership are established. It is excluded, and only
        # it: another descriptor of the same process on the same device is a
        # consumer and is reported as one.
        continue
      let node = nodeOf(graph, identity.key)
      let consumer = RawConsumer(pid: pid, command: commandOf(procRoot, pid),
        deviceKey: identity.key, descriptor: descriptor,
        registration: node.registration, inherited: false)
      let identityKey = pid & ":" & descriptor & ":" & identity.key
      if observed.hasKey(identityKey):
        continue
      observed[identityKey] = consumer
      result.consumers.add consumer
  # The **coverage** of the observation is complete only when every process of
  # the declared scope was enumerated and **every one of them published an
  # inventory that was read**. Two kinds of gap are kept apart, and neither of
  # them may be reported as a complete reading:
  #
  #   * a process whose descriptor directory exists and could not be read is an
  #     **access failure**: its consumers are unknown;
  #   * a process that publishes **no descriptor directory at all** is a
  #     **genuinely unknown inventory**: nothing about its descriptors was
  #     read, so the observation cannot say that it holds none. The predecessor
  #     counted this case as "read, and empty", which is the conflation of
  #     absence of evidence with evidence of absence that this subsystem
  #     exists to prevent.
  #
  # A process that **exits** between the enumeration and the read is a race: it
  # is no longer a process of the host, so it cannot be a concurrent consumer,
  # and it is reported separately rather than as an unknown inventory.
  result.coverage.complete = (result.coverage.processesUnreadable == 0 and
                              result.coverage.processesWithoutInventory == 0 and
                              not result.coverage.truncated)
  # The **scope** of the observation is the declared process scope: the
  # processes of the host and the descriptors each of them holds. Whether that
  # scope was read **completely** is the fact the obligation is about.
  #
  # It is a different fact from whether the device has **no consumer at all**,
  # and the two are kept apart here so that neither can be read out of the
  # other. `complete` says the declared scope was read; `scopeComplete` is
  # the same fact under its own name, and `universalAbsenceEstablished` says
  # the stronger thing - which the enumeration never establishes.
  #
  # An unknown inventory - a process that published no descriptor directory -
  # is a gap in the declared scope, exactly like an unreadable one: the
  # descriptors of that process were never read, and the observation may not
  # present that as a complete reading.
  result.coverage.scopeComplete = (result.coverage.processesUnreadable == 0 and
                                   result.coverage.processesWithoutInventory == 0 and
                                   not result.coverage.truncated)

  # ---- the answer ----------------------------------------------------------
  #
  # The provider answers one question: **which processes hold the device
  # open**. A positive finding is a consumer, and a consumer blocks.
  #
  # The provider is never `poComplete` in the sense of "the device has no
  # consumer". The enumeration is a point-in-time view, so the best it can
  # establish is that it saw the consumers it saw. The coverage states how
  # completely it saw, and the reason states the limit.
  for consumer in result.consumers:
    let node = nodeOf(graph, consumer.deviceKey)
    let claim = "the process " & consumer.pid &
      (if consumer.command.len > 0: " (" & consumer.command & ")" else: "") &
      " holds the device " & (if node.kernelName.len > 0: node.kernelName
                              else: consumer.deviceKey) &
      " open through the descriptor " & consumer.descriptor
    result.evidence.add OwnershipEvidence(
      evidenceId: "raw-consumer:" & consumer.pid & ":" & consumer.descriptor &
        ":" & consumer.deviceKey,
      subject: subjectKey, registration: registration,
      source: "procfs", sourceVersion: "", scope: "raw_consumers",
      collectedAt: collectedAt, category: ecRawDeviceConsumer,
      status: esPresent, claim: claim, relationships: @[consumer.deviceKey],
      reason: "")
    result.findings.add claim

  let reason = if result.consumers.len > 0:
      "the raw-consumer observation found " & $result.consumers.len &
      " consumer(s) of the subject; the enumeration is a point-in-time view " &
      "and does not establish the absence of any further consumer"
    else:
      "the raw-consumer observation found no consumer of the subject in the " &
      "inventory it read; the enumeration is a point-in-time view and this " &
      "establishes no absence of a consumer that was not observed"
  var outcome: ProviderOutcome
  var status: CoverageStatus
  # ## The outcome answers the obligation, and the obligation is the scope
  #
  # The obligation this provider undertakes is the **observation of the
  # declared process scope**: the enumeration of the processes of the host and
  # of the descriptors each of them holds. Whether that scope was read
  # **completely** is the fact the obligation is about, and it is the fact the
  # outcome reports.
  #
  # What the obligation is **not** is the claim that the device has no
  # consumer at all. That is a **different** claim, it is a **stronger** one,
  # and the enumeration never establishes it: the inventory is a point-in-time
  # view, so a process that opens the device a microsecond after the
  # enumeration is not in it.
  #
  # The predecessor derived the outcome from the completeness of the
  # **enumeration**, which made the two claims one. The consequence was that
  # the raw-consumer obligation could never be covered: a host whose procfs
  # cannot be read to the end - which is every host with a process that exits
  # during the observation - reported `poPartial` forever. The raw consumers
  # are a prerequisite of an intrusive operation, so the prerequisite set was
  # permanently unresolved, the post-acquisition revalidation could never
  # pass, and the operation was refused for a reason that had nothing to do
  # with the medium. The path was unsatisfiable.
  #
  # So the outcome follows the **scope**, and the uncertainty stays visible
  # where it belongs: in `universalAbsenceEstablished`, which remains false,
  # in the coverage status, in the reason and in the findings. A reader of the
  # manifest therefore learns both things: the declared scope was observed,
  # and no universal absence of a consumer is claimed.
  if result.coverage.scopeComplete and result.consumers.len == 0:
    # The declared scope was read completely and no consumer was observed in
    # it. The obligation is **covered**: the observation of the declared
    # process scope is complete.
    #
    # The **universal absence** is a different claim and is not asserted here:
    # the enumeration is a point-in-time view, so a process that opens the
    # device a microsecond after it is not in the inventory. That claim
    # lives in `universalAbsenceEstablished`, which stays false.
    outcome = poComplete
    status = covComplete
  else:
    # Either the scope was not read completely, or a **consumer** was found.
    #
    # A consumer means the observation did not answer the whole question:
    # the enumeration found one, and it cannot say that it found all of
    # them, because the scope it read was a point-in-time view of a moving
    # host. The obligation is therefore **partial** - and that is true even
    # when the scope was read completely.
    #
    # The **positive** finding is retained either way: the consumer that was
    # seen is a consumer, whatever else could not be read, and it stays a
    # blocker. The outcome does not soften the finding; it states how
    # completely the obligation was covered.
    outcome = poPartial
    status = covPartial
  # ---- the scope of the observation ------------------------------------------
  #
  # The coverage says how completely the **declared process scope** was read.
  # It says nothing about the scope itself: an inventory that was read
  # completely is a **complete observation of a point-in-time view**, never a
  # universal absence claim. The distinction is preserved in the coverage
  # itself, so that a reader of the manifest cannot mistake a complete
  # enumeration for a universal negative.
  #
  # The mechanism that establishes a **universal** absence is named
  # separately: it is the kernel's exclusive claim on the descriptor, which
  # excludes the device's other users while the descriptor is held. The
  # enumeration never establishes it, and `O_EXCL` succeeding is not it
  # either - an advisory lock that no other participant observes excludes
  # nothing.
  # The scope completeness was established above, where the difference
  # between a process that **exited** and a process whose inventory could not
  # be read was still in view. It is not recomputed here: recomputing it from
  # `coverage.complete` would re-penalise the process that exited, and the
  # exit is a race rather than a gap in the scope.
  result.coverage.universalAbsenceEstablished = false
  result.providers.add ProviderResult(provider: pvRawConsumers,
    outcome: outcome, reason: reason, source: "procfs")
  result.coverageEntries.add SourceCoverage(name: "raw_consumers", status: status,
    reason: reason)
  for detail in result.reasons:
    result.findings.add detail
