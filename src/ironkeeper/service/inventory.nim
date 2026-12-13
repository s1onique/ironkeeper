## The passive device inventory of the Ironkeeper service.
##
## The inventory is an **observation**, not an assessment. It records what
## the kernel reports about every physical block device, with the instant
## at which the observation was made. Nothing in it is a verdict: a device
## whose SMART health has not been observed says so, and its temperature
## is absent rather than zero.
##
## The module is passive by construction: it reads sysfs, devtmpfs, the
## udev records and procfs. It never opens a device node and therefore
## cannot wake a sleeping disk. SMART observations are **not** acquired
## here, and the inventory never claims them.
##
## A device is keyed by its canonical device number and carries the stable
## identity (`wwn`, the unit serial) next to it, so that the record
## survives a kernel rename.

import std/[json, os, strutils, sets]

from ironkeeper/storage/types import DeviceRecord, Inventory, dcPhysical, dcLoop,
  transportName, confidenceName
from ironkeeper/storage/sysfs import discover, defaultRoots, DiscoveryRoots
from ironkeeper/storage/identity import reconcile
from ironkeeper/core/version import TestingBuild
from ironkeeper/service/atomic import utcNow

const
  SysfsRootEnv* = "IRONKEEPER_SYSFS_ROOT"
  DevRootEnv* = "IRONKEEPER_DEV_ROOT"
  UdevRootEnv* = "IRONKEEPER_UDEV_ROOT"
  MountInfoPath* = "/proc/self/mountinfo"
    ## The mount table of this process. It is read to establish which
    ## device numbers are **mounted**, which is the only usage statement
    ## the passive inventory makes. A device that is not named there is
    ## reported as "no mount observed", never as unowned.

type
  DeviceObservation* = object
    ## One passive observation of one physical device.
    key*: string
      ## The canonical device number, `major:minor`.
    kernelName*: string
    vendor*: string
      ## The vendor the kernel or udev reported, empty when neither did.
    wwn*: string
    serial*: string
    model*: string
    protocol*: string
    capacityBytes*: string
    registration*: string
      ## The registration (`diskseq`) the kernel reported, empty when the
      ## kernel does not publish one.
    identityConfidence*: string
    usage*: string
      ## `mounted`, `no_mount_observed` or `not_observed`.
    usageDetail*: string
    observedAt*: string
    smartObservedAt*: string
      ## Empty while no SMART observation has been made.
    smartHealth*: string
      ## `not_observed` until a SMART acquisition answers.
    smartReason*: string
    temperatureCelsius*: string
      ## Empty when it was not observed.
    temperatureObservedAt*: string
    ownership*: string
      ## `not_established` until an ownership collection answers.
    ownershipReason*: string
    eligibility*: string
      ## `not_evaluated` until the guard decides on a concrete operation.
    eligibilityReason*: string
    operation*: string
      ## The job currently operating on this device, empty when none.

  InventorySnapshot* = object
    ## One passive observation of the whole host.
    observedAt*: string
    devices*: seq[DeviceObservation]
    complete*: bool
    findings*: seq[string]

proc serviceRoots*(): DiscoveryRoots =
  ## The discovery roots of this process.
  ##
  ## The defaults are the real roots of a Linux host. A **test-enabled**
  ## build overrides them through the documented environment variables, as
  ## the incumbent CLI does, so that the production code path can be
  ## exercised against a fixture. A production build does not read those
  ## variables at all.
  let defaults = defaultRoots()
  when TestingBuild:
    let sysfs = getEnv(SysfsRootEnv)
    let dev = getEnv(DevRootEnv)
    let udev = getEnv(UdevRootEnv)
    DiscoveryRoots(
      sysfsRoot: (if sysfs.len > 0: sysfs else: defaults.sysfsRoot),
      devRoot: (if dev.len > 0: dev else: defaults.devRoot),
      udevDataDir: (if udev.len > 0: udev else: defaults.udevDataDir))
  else:
    DiscoveryRoots(sysfsRoot: defaults.sysfsRoot, devRoot: defaults.devRoot,
                   udevDataDir: defaults.udevDataDir)

func deviceHeading*(kernelName, vendor, model: string): string =
  ## The human-readable identity heading of a device.
  ##
  ## The kernel name comes first because it is the name the operator uses on
  ## the host, and the vendor and the model follow because they are what an
  ## operator recognises on a shelf. A component the device did not report is
  ## left out instead of being replaced by a placeholder; a heading with no
  ## component at all is the empty string, which a surface renders as
  ## unavailable.
  var parts: seq[string] = @[]
  if kernelName.len > 0:
    parts.add kernelName
  if vendor.len > 0:
    parts.add vendor
  if model.len > 0:
    parts.add model
  parts.join(" \xc2\xb7 ")

# ---- usage observations ----------------------------------------------------

proc mountInfoReadable*(): bool =
  ## Whether the mount table could be read at all.
  ##
  ## An unreadable table is **not** an empty table: the inventory says that
  ## no usage statement is made, instead of reporting every disk as
  ## unmounted.
  if not fileExists(MountInfoPath):
    return false
  try:
    let handle = open(MountInfoPath, fmRead)
    handle.close()
    true
  except CatchableError, OSError:
    false

proc mountedDeviceNumbers*(): HashSet[string] =
  ## The device numbers that appear in the mount table.
  ##
  ## The third field of a mountinfo record is the `major:minor` of the
  ## mounted filesystem, which is what a device-number comparison needs.
  result = initHashSet[string]()
  if not fileExists(MountInfoPath):
    return
  try:
    for line in lines(MountInfoPath):
      let fields = line.split(' ')
      if fields.len >= 3:
        result.incl fields[2]
  except CatchableError, OSError:
    discard

proc memberMounted*(kernelName: string,
                    mounted: HashSet[string]): bool =
  ## Whether the device, or a partition of it, is mounted.
  ##
  ## A partition carries its own device number, so the whole-disk record
  ## consults the kernel's own parent relationship instead of guessing from
  ## a name: `/sys/dev/block/<major>:<minor>` resolves to the device's
  ## sysfs directory, and a device whose directory lives under
  ## `block/<kernelName>/` is a member of that disk.
  for deviceNumber in mounted:
    var resolved = ""
    try:
      resolved = expandSymlink("/sys/dev/block/" & deviceNumber)
    except CatchableError, OSError:
      resolved = ""
    if resolved.len == 0:
      continue
    if resolved.contains("/block/" & kernelName & "/"):
      return true
    if resolved.endsWith("/block/" & kernelName):
      return true
  false

when defined(ironkeeperTestSeams):
  const FixtureBackingRoot {.strdefine: "ironkeeperFixtureRoot".} =
    "/var/lib/ironkeeper-fixture/"
    ## The only place a fixture-backed loop device may live.
    ##
    ## The seam admits nothing else: a loop device whose backing file lies
    ## outside this root stays excluded from the inventory, so the seam cannot
    ## be used to reach a real disk.

proc fixtureBackedLoop(device: DeviceRecord): bool =
  ## Whether a loop device is an invocation-owned fixture of *this* build.
  ##
  ## This is the only concession the service makes to a fixture, and it exists
  ## only in a build that was given `-d:ironkeeperTestSeams`. A production
  ## build compiles the body below to `false`, so no fixture can be admitted
  ## by it at all.
  when defined(ironkeeperTestSeams):
    if device.deviceClass != dcLoop:
      return false
    try:
      let backing = readFile("/sys/block/" & device.kernelName &
                             "/loop/backing_file").strip
      return backing.startsWith(FixtureBackingRoot)
    except CatchableError, OSError:
      return false
  else:
    discard device
    false

proc observeInventory*(roots: DiscoveryRoots): InventorySnapshot =
  ## Observe every physical block device of the host, passively.
  result.observedAt = utcNow()
  var inventory: Inventory
  try:
    inventory = discover(roots)
    reconcile(inventory)
  except CatchableError, OSError:
    result.complete = false
    result.findings.add "the device discovery failed, so this is not a " &
      "complete observation of the host"
    return
  let mountsRead = mountInfoReadable()
  if not mountsRead:
    result.findings.add "the mount table could not be read, so no usage " &
      "statement is made about any device"
  let mounted = mountedDeviceNumbers()
  result.devices = @[]
  for device in inventory.devices:
    if device.deviceClass != dcPhysical and not fixtureBackedLoop(device):
      continue
    var observation = DeviceObservation()
    observation.key = device.major & ":" & device.minor
    observation.kernelName = device.kernelName
    observation.vendor = device.vendor
    observation.wwn = device.wwn
    observation.serial = device.serial
    observation.model = device.model
    observation.protocol = transportName(device.transport)
    observation.capacityBytes = device.capacityBytes
    observation.registration = device.diskSequence
    observation.identityConfidence = confidenceName(device.identity.confidence)
    observation.observedAt = result.observedAt
    if not mountsRead:
      observation.usage = "not_observed"
      observation.usageDetail = "the mount table could not be read"
    elif memberMounted(device.kernelName, mounted):
      observation.usage = "mounted"
      observation.usageDetail = "a device number of this disk appears in " &
        "the mount table"
    else:
      observation.usage = "no_mount_observed"
      observation.usageDetail = "no device number of this disk appears in " &
        "the mount table; this is not a statement of ownership"
    observation.smartHealth = "not_observed"
    observation.smartReason = "no SMART observation has been made: the " &
      "passive inventory does not open a device and cannot wake one"
    observation.ownership = "not_established"
    observation.ownershipReason = "no ownership collection has been made " &
      "for this device; a healthy disk is never reported as unowned"
    observation.eligibility = "not_evaluated"
    observation.eligibilityReason = "no operation has been proposed for " &
      "this device, so the guard has judged nothing"
    result.devices.add observation
  result.complete = inventory.complete and mountsRead
  for finding in inventory.findings:
    result.findings.add finding

proc deviceDocument*(observation: DeviceObservation): JsonNode =
  ## The wire document of one device observation.
  var root = newJObject()
  root["key"] = newJString(observation.key)
  root["kernel_name"] = newJString(observation.kernelName)
  root["vendor"] = newJString(observation.vendor)
  root["heading"] = newJString(deviceHeading(observation.kernelName,
                                             observation.vendor,
                                             observation.model))
  root["wwn"] = newJString(observation.wwn)
  root["serial"] = newJString(observation.serial)
  root["model"] = newJString(observation.model)
  root["protocol"] = newJString(observation.protocol)
  root["capacity_bytes"] = newJString(observation.capacityBytes)
  root["registration"] = newJString(observation.registration)
  root["identity_confidence"] = newJString(observation.identityConfidence)
  root["usage"] = newJObject()
  root["usage"]["state"] = newJString(observation.usage)
  root["usage"]["detail"] = newJString(observation.usageDetail)
  root["observed_at"] = newJString(observation.observedAt)
  root["smart"] = newJObject()
  root["smart"]["health"] = newJString(observation.smartHealth)
  root["smart"]["reason"] = newJString(observation.smartReason)
  root["smart"]["observed_at"] = newJString(observation.smartObservedAt)
  root["temperature"] = newJObject()
  root["temperature"]["celsius"] = newJString(observation.temperatureCelsius)
  root["temperature"]["observed_at"] =
    newJString(observation.temperatureObservedAt)
  root["ownership"] = newJObject()
  root["ownership"]["state"] = newJString(observation.ownership)
  root["ownership"]["reason"] = newJString(observation.ownershipReason)
  root["eligibility"] = newJObject()
  root["eligibility"]["state"] = newJString(observation.eligibility)
  root["eligibility"]["reason"] = newJString(observation.eligibilityReason)
  root["operation"] = newJString(observation.operation)
  root

proc inventoryDocument*(snapshot: InventorySnapshot): JsonNode =
  ## The wire document of one inventory observation.
  var root = newJObject()
  root["schema_version"] = newJInt(1)
  root["observed_at"] = newJString(snapshot.observedAt)
  root["complete"] = newJBool(snapshot.complete)
  var devices = newJArray()
  for observation in snapshot.devices:
    devices.add deviceDocument(observation)
  root["devices"] = devices
  var findings = newJArray()
  for finding in snapshot.findings:
    findings.add newJString(finding)
  root["findings"] = findings
  root

proc findDevice*(snapshot: InventorySnapshot, selector: string):
                 tuple[ok: bool, device: DeviceObservation, reason: string] =
  ## Find one device by its stable identity, its canonical number or its
  ## kernel name.
  ##
  ## The selector is resolved against the **observed** inventory, never
  ## against a caller-supplied path: the control plane accepts an identity,
  ## not a device node.
  if selector.len == 0:
    return (false, DeviceObservation(), "no device was named")
  var matches: seq[DeviceObservation] = @[]
  for observation in snapshot.devices:
    if selector == observation.wwn or selector == observation.key or
       selector == observation.kernelName or selector == observation.serial:
      matches.add observation
  if matches.len == 0:
    return (false, DeviceObservation(),
      "no physical device matches " & selector)
  if matches.len > 1:
    return (false, DeviceObservation(),
      "the identity " & selector & " matches " & $matches.len & " devices")
  (true, matches[0], "")
