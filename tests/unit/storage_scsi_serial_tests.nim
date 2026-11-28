## Regression witnesses of the protocol-specific unit serial discovery.
##
## The witnesses exercise the **production** discovery path: a synthetic
## sysfs and udev tree is read by `discover` and reconciled by
## `reconcile`. A witness never injects a `DeviceRecord` that carries the
## expected answer, because the defect that is pinned down here is a
## defect of the **discovery**.
##
## The synthetic evidence is the synthetic equivalent of the live
## counterexample of the operator: a SAS logical unit whose generic udev
## identifier carries the world-wide name of the unit, while the unit
## serial is the serial of the vital product data page 0x80.

import std/[os, strutils]

import testkit

from ironkeeper/storage/types import DeviceRecord, Inventory, Transport,
  trSas, trSata, trNvme, icAmbiguous, icAuthoritative, icProbable
from ironkeeper/storage/sysfs import discover, DiscoveryRoots
from ironkeeper/storage/identity import reconcile, selectDevice, Selector,
  SelectorKind, skWwn
from ironkeeper/storage/externaljson import parseExternal
from ironkeeper/storage.toolidentity import reconcileReportedIdentity
from ironkeeper/storage.vpdunit import decodeCachedUnitPage, MaxCachedPageBytes

const
  UnitSerialPage* = "\x00\x80\x00\x10        SYNTH001"
    ## The cached page 0x80 of the synthetic unit: the four header bytes
    ## (the peripheral qualifier and device type, the page code and the
    ## payload length) and sixteen payload bytes that are eight spaces and
    ## the unit serial.
  DisagreeingPage* = "\x00\x80\x00\x08SYNTH003"
    ## A cached page 0x80 that carries another unit serial.
  MalformedPage* = "\x00\x80\x00\x20SYNTH"
    ## A cached page that declares thirty-two payload bytes and carries
    ## four of them.
  InventedThreeBytePage* = "\x80\x00\x10        SYNTH001"
    ## The **invented** three byte header that an earlier implementation
    ## assumed. It is not a page of the SCSI wire format, and it must be
    ## refused rather than accepted as a compatibility format.

proc writeFixture(path: string, content: string) =
  ## Write one file of the synthetic tree, creating its directories.
  createDir(path.parentDir())
  system.writeFile(path, content)

proc scsiTree(name: string, udevLines: seq[string], vpd: string,
               withUdev: bool = true): Inventory =
  ## Discover one synthetic SAS logical unit.
  ##
  ## The tree is the passive interface of the discovery adapter: the
  ## kernel's own view of the device and the udev record of it. The udev
  ## record is optional, because the cached page of the kernel is an
  ## observation of its own.
  let base = uniqueTempDir("ironkeeper-scsi-serial")
  let sysfs = base / "sys"
  let deviceDir = sysfs / "class/block" / name
  writeFixture(deviceDir / "dev", "8:64\n")
  writeFixture(deviceDir / "size", "1758174768\n")
  writeFixture(deviceDir / "diskseq", "7\n")
  writeFixture(deviceDir / "queue/logical_block_size", "512\n")
  writeFixture(deviceDir / "queue/physical_block_size", "4096\n")
  writeFixture(deviceDir / "queue/rotational", "1\n")
  writeFixture(deviceDir / "device/driver", "sd\n")
  writeFixture(deviceDir / "device/sas_address", "0x5000c50000000001\n")
  writeFixture(deviceDir / "device/wwid", "naa.5000c50000000001\n")
  writeFixture(deviceDir / "device/vendor", "SEAGATE\n")
  writeFixture(deviceDir / "device/model", "ST900MM0006\n")
  writeFixture(deviceDir / "device/rev", "0004\n")
  writeFixture(deviceDir / "device/state", "running\n")
  if vpd.len > 0:
    writeFixture(deviceDir / "device/vpd_pg80", vpd)
  if withUdev:
    var content = ""
    for line in udevLines:
      content.add line & "\n"
    writeFixture(base / "run/udev/data/b8:64", content)
  result = discover(DiscoveryRoots(sysfsRoot: sysfs, devRoot: base / "dev",
                                   udevDataDir: base / "run/udev/data"))
  reconcile(result)

proc ataTree(name: string): Inventory =
  ## Discover one synthetic SATA disk that the SCSI subsystem exposes.
  let base = uniqueTempDir("ironkeeper-ata-serial")
  let sysfs = base / "sys"
  let deviceDir = sysfs / "class/block" / name
  writeFixture(deviceDir / "dev", "8:48\n")
  writeFixture(deviceDir / "size", "1000\n")
  writeFixture(deviceDir / "queue/logical_block_size", "512\n")
  writeFixture(deviceDir / "device/driver", "sd\n")
  writeFixture(deviceDir / "device/wwid", "naa.500c5000a1b2c3d4\n")
  writeFixture(base / "run/udev/data/b8:48",
    "E:ID_BUS=ata\nE:ID_SERIAL_SHORT=SYNTHETIC-ATA-000000A\n" &
    "E:ID_MODEL=Samsung SSD 870\nE:ID_VENDOR=ATA\n" &
    "E:ID_WWN=0x500c5000a1b2c3d4\n")
  result = discover(DiscoveryRoots(sysfsRoot: sysfs, devRoot: base / "dev",
                                   udevDataDir: base / "run/udev/data"))
  reconcile(result)

proc nvmeTree(name: string): Inventory =
  ## Discover one synthetic NVMe namespace.
  let base = uniqueTempDir("ironkeeper-nvme-serial")
  let sysfs = base / "sys"
  let deviceDir = sysfs / "class/block" / name
  writeFixture(deviceDir / "dev", "259:0\n")
  writeFixture(deviceDir / "size", "1000\n")
  writeFixture(deviceDir / "queue/logical_block_size", "512\n")
  writeFixture(deviceDir / "eui", "0011223344556677\n")
  writeFixture(deviceDir / "device/serial", "SYNTHETIC-CTRL-1\n")
  writeFixture(base / "run/udev/data/b259:0",
    "E:ID_BUS=nvme\nE:ID_SERIAL_SHORT=SYNTHETIC-CTRL-1\n")
  result = discover(DiscoveryRoots(sysfsRoot: sysfs, devRoot: base / "dev",
                                   udevDataDir: base / "run/udev/data"))
  reconcile(result)

proc findingsOf(device: DeviceRecord): string =
  ## The findings of one device, as one text.
  device.findings.join("; ")

proc runSuite*(): int =
  var t = newTestSuite("storage-scsi-serial")

  # ======================================================================
  # The live counterexample of the operator
  # ======================================================================
  #
  # The generic udev identifier of the unit carries the world-wide name
  # of the unit. The unit serial is the udev-recorded unit serial, and
  # the cached page 0x80 corroborates it.
  let counterexample = scsiTree("sdz", @[
      "E:ID_SCSI=1",
      "E:ID_BUS=scsi",
      "E:ID_SERIAL=35000c50000000001",
      "E:ID_SERIAL_SHORT=5000c50000000001",
      "E:ID_WWN=0x5000c50000000001",
      "E:ID_WWN_WITH_EXTENSION=0x5000c50000000001",
      "E:ID_SCSI_SERIAL=SYNTH001"], UnitSerialPage)
  t.checkEq("the counterexample discovers exactly one device",
            counterexample.devices.len, 1)
  let unit = counterexample.devices[0]
  t.checkEq("the unit serial of a SCSI device is the udev-recorded unit serial",
            unit.serial, "SYNTH001")
  t.checkEq("the provenance of the unit serial is preserved",
            unit.serialSource, "udev:ID_SCSI_SERIAL")
  t.check("the generic udev identifier is never the unit serial of a SCSI device",
          not unit.serial.contains("5000c50000000001"))
  t.checkEq("the world-wide name of the unit is preserved", unit.wwn,
            "naa.5000c50000000001")
  t.checkEq("the identity of the unit is authoritative",
            unit.identity.confidence, icAuthoritative)
  t.check("the refused generic identifier is reported",
          findingsOf(unit).contains("not a unit serial number"))

  # ======================================================================
  # The reconciliation of the comparable observations
  # ======================================================================
  let agreeing = scsiTree("sdy", @[
      "E:ID_BUS=scsi",
      "E:ID_WWN=0x5000c50000000001",
      "E:ID_SCSI_SERIAL=SYNTH001"], UnitSerialPage)
  t.checkEq("both genuine observations of the unit serial are kept",
            agreeing.devices[0].serialObservations.len, 2)
  t.check("the cached page 0x80 and the udev unit serial agree",
          agreeing.devices[0].identity.conflicts.len == 0)
  t.checkEq("the agreeing identity is authoritative",
            agreeing.devices[0].identity.confidence, icAuthoritative)

  let disagreeing = scsiTree("sdy", @[
      "E:ID_BUS=scsi",
      "E:ID_WWN=0x5000c50000000001",
      "E:ID_SCSI_SERIAL=SYNTH002"], DisagreeingPage)
  t.checkEq("two genuine serial sources that disagree are an identity contradiction",
            disagreeing.devices[0].identity.confidence, icAmbiguous)
  t.check("the contradiction names both sources",
          disagreeing.devices[0].identity.conflicts.join("; ")
                  .contains("vpd:page_0x80"))
  let refused = selectDevice(disagreeing,
    Selector(kind: skWwn, value: "5000c50000000001"))
  t.check("a contradicted identity is never selected", not refused.ok)

  # ======================================================================
  # The absence of a genuine serial observation
  # ======================================================================
  let without = scsiTree("sdx", @[
      "E:ID_BUS=scsi",
      "E:ID_SERIAL=35000c50000000001",
      "E:ID_SERIAL_SHORT=5000c50000000001",
      "E:ID_WWN=0x5000c50000000001"], "")
  t.checkEq("a SCSI device without a genuine serial reports no serial",
            without.devices[0].serial, "")
  t.checkEq("the world-wide name of a SCSI device is preserved without a serial",
            without.devices[0].wwn, "naa.5000c50000000001")
  t.check("the absent serial is reported as absent",
          findingsOf(without.devices[0]).contains("unavailable"))

  # ======================================================================
  # The malformed cached page
  # ======================================================================
  let malformed = scsiTree("sdw", @[
      "E:ID_BUS=scsi",
      "E:ID_SERIAL_SHORT=5000c50000000001",
      "E:ID_WWN=0x5000c50000000001"], MalformedPage)
  t.checkEq("a malformed cached page never yields a serial number",
            malformed.devices[0].serial, "")
  t.check("the malformed cached page is reported",
          findingsOf(malformed.devices[0]).contains("is not usable"))

  # The decoder itself: the page code, the declared length, the
  # available bytes and the text representation are all validated.
  let good = decodeCachedUnitPage(UnitSerialPage)
  t.check("a valid cached page decodes", good.valid)
  t.checkEq("the padding of the payload is removed", good.value, "SYNTH001")
  let invented = decodeCachedUnitPage(InventedThreeBytePage)
  t.check("the invented three byte header is refused", not invented.valid)
  let short = decodeCachedUnitPage("\x00\x80\x00\x10SYNTH001")
  t.check("a page whose declared length does not match is refused", not short.valid)
  let truncated = decodeCachedUnitPage("\x00\x80\x00")
  t.check("a page that is shorter than its header is refused", not truncated.valid)
  let wrongPage = decodeCachedUnitPage("\x00\x83\x00\x08SYNTH003")
  t.check("a page that is not the unit serial page is refused", not wrongPage.valid)
  let empty = decodeCachedUnitPage("\x00\x80\x00\x08        ")
  t.check("a page without any text is refused", not empty.valid)
  let binary = decodeCachedUnitPage("\x00\x80\x00\x02\x01\x02")
  t.check("a page whose payload is not printable text is refused", not binary.valid)
  let oversized = decodeCachedUnitPage("\x00\x80\x00\x00" &
                                       repeat("A", MaxCachedPageBytes + 1))
  t.check("a page that is larger than the supported bound is refused",
          not oversized.valid)

  # ======================================================================
  # The cached page is a kernel observation of its own
  # ======================================================================
  #
  # The udev record is not the source of the cached page, and its absence
  # never removes the observation that the kernel already made.
  let withoutUdev = scsiTree("sdv", @[], UnitSerialPage, withUdev = false)
  t.checkEq("a valid cached page without a udev record yields the unit serial",
            withoutUdev.devices[0].serial, "SYNTH001")
  t.checkEq("the provenance of the cached page is preserved",
            withoutUdev.devices[0].serialSource, "vpd:page_0x80")
  t.check("the missing udev record is reported",
          findingsOf(withoutUdev.devices[0]).contains("no udev properties"))

  # ======================================================================
  # The attribution of the tool-reported identity
  # ======================================================================
  #
  # The reconciliation is the production one: the device is the device
  # that the discovery found, and the document is the document that the
  # tool produced.
  let matching = parseExternal("""{"serial_number": "SYNTH001",
    "logical_unit_id": "0x5000c50000000001", "smart_status": {"passed": true}}""")
  t.check("a matching SMART serial and world-wide name keep the attribution bound",
          reconcileReportedIdentity(unit, matching.root).len == 0)

  let contradictingSerial = parseExternal("""{"serial_number": "SYNTH999",
    "logical_unit_id": "0x5000c50000000001"}""")
  let serialRefusal = reconcileReportedIdentity(unit, contradictingSerial.root)
  t.check("a contradicting SMART serial refuses the attribution",
          serialRefusal.len > 0)

  let contradictingWwn = parseExternal("""{"serial_number": "SYNTH001",
    "logical_unit_id": "0x5000c500ffffffff"}""")
  let wwnRefusal = reconcileReportedIdentity(unit, contradictingWwn.root)
  t.check("a contradicting SMART world-wide name refuses the attribution",
          wwnRefusal.len > 0)

  # ======================================================================
  # The protocols that keep their own semantics
  # ======================================================================
  let ata = ataTree("sda")
  t.checkEq("the ATA serial keeps its ATA semantics",
            ata.devices[0].serial, "SYNTHETIC-ATA-000000A")
  t.checkEq("the provenance of the ATA serial is preserved",
            ata.devices[0].serialSource, "udev:ID_SERIAL_SHORT")
  t.checkEq("the ATA identity stays probable",
            ata.devices[0].identity.confidence, icProbable)

  let nvme = nvmeTree("nvme0n1")
  t.checkEq("the NVMe controller serial is not a namespace serial",
            nvme.devices[0].serial, "")
  t.checkEq("the NVMe controller serial is preserved",
            nvme.devices[0].controllerSerial, "SYNTHETIC-CTRL-1")
  t.checkEq("the NVMe namespace identity stays authoritative",
            nvme.devices[0].identity.confidence, icAuthoritative)

  t.finish()
