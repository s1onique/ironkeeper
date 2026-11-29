## The bounded read-only metadata probe.
##
## The probe reads a **small, fixed set of regions** of one explicitly
## selected device and recognises a **closed set of signatures** in them.
##
## ## What the probe is not
##
## The probe is not a filesystem checker and it does not claim to be one.
## It recognises a fixed list of magic values, and it says so:
##
##   * a **positive** signature is authoritative evidence of residual
##     ownership metadata, and it blocks a future qualification under the
##     initial conservative policy;
##   * a **negative** probe means that no *recognised* signature was found
##     within the *probed* coverage. It does not mean that the disk is
##     empty, erased or disposable, and it never authorises an operation
##     by itself;
##   * a **probe failure** is an incomplete coverage, never an absence.
##
## ## The bounds
##
## The probe reads at most `MaxProbeBytes` bytes, and it reads only the
## regions that the supported signatures live in:
##
##   * offset 0 - the first 4 KiB (filesystem superblocks, partition
##     tables, the LUKS header, the MD metadata);
##   * offset 1 MiB - one sector, for the backup GPT header.
##
## The probe never reads the whole device and never writes anything. It
## runs only when the operator explicitly requested it.

import std/[posix, os, strutils]

type
  SignatureKind* = enum
    ## The closed vocabulary of recognised signatures.
    skNone
      ## No recognised signature was found within the probed coverage.
    skPartitionTable
      ## A GPT or MBR partition table.
    skFilesystem
      ## A recognised filesystem superblock.
    skLvmPhysicalVolume
      ## An LVM2 physical volume.
    skMdMember
      ## An MD RAID member superblock.
    skZfsMember
      ## A ZFS label.
    skLuks
      ## A LUKS header.
    skSwap
      ## A swap area.

  SignatureFinding* = object
    ## One recognised signature.
    kind*: SignatureKind
      ## The kind of the signature.
    name*: string
      ## The stable name of the signature.
    offset*: string
      ## The offset of the signature, as an exact decimal string.
    ambiguous*: bool
      ## True when two recognisable signatures occupy the same region.

  SignatureProbe* = object
    ## The outcome of one bounded probe.
    performed*: bool
      ## True when the probe was actually performed.
    ok*: bool
      ## True when the probe read the regions it was supposed to read.
    findings*: seq[SignatureFinding]
      ## The recognised signatures.
    bytesRead*: string
      ## The number of bytes that were read, as an exact decimal string.
    reason*: string
      ## Why the probe could not be completed.

const
  MaxProbeBytes* = 4096 + 512
    ## The bound on the number of bytes that one probe reads.
  ProbeFirstRegion* = 4096
    ## The size of the first probed region.
  ProbeBackupHeaderOffset* = 1048576
    ## The offset of the backup partition-table header.

proc matchesAt(buffer: string, offset: int, magic: string): bool =
  ## True when the magic is present at the offset of the buffer.
  if offset < 0 or offset + magic.len > buffer.len:
    return false
  for i in 0 ..< magic.len:
    if buffer[offset + i] != magic[i]:
      return false
  true

proc classify(buffer: string, regionOffset: int): seq[SignatureFinding] =
  ## Recognise the closed set of signatures in one probed region.
  result = @[]
  var found = 0

  # The partition tables.
  if matchesAt(buffer, 0, "EFI PART") or matchesAt(buffer, 512, "EFI PART"):
    result.add SignatureFinding(kind: skPartitionTable, name: "gpt",
                                offset: $regionOffset, ambiguous: false)
    inc found
  elif buffer.len >= 512 and buffer[510] == '\x55' and buffer[511] == '\xAA':
    result.add SignatureFinding(kind: skPartitionTable, name: "mbr",
                                offset: $regionOffset, ambiguous: false)
    inc found

  # The filesystem superblocks.
  if matchesAt(buffer, 0, "XFSB"):
    result.add SignatureFinding(kind: skFilesystem, name: "xfs",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "_BHRfS_M"):
    result.add SignatureFinding(kind: skFilesystem, name: "btrfs",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "NTFS    "):
    result.add SignatureFinding(kind: skFilesystem, name: "ntfs",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 1080, "\x53\xEF"):
    result.add SignatureFinding(kind: skFilesystem, name: "ext2_ext3_ext4",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "SWAPSPACE2") or matchesAt(buffer, 0, "SWAP-SPACE"):
    result.add SignatureFinding(kind: skSwap, name: "swap",
                                offset: $regionOffset, ambiguous: false)
    inc found

  # The ownership-bearing metadata.
  if matchesAt(buffer, 512, "LVM2 001"):
    result.add SignatureFinding(kind: skLvmPhysicalVolume, name: "lvm2_member",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "mdadm 1."):
    result.add SignatureFinding(kind: skMdMember, name: "linux_raid_member",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "LUKS\xba\xbe"):
    result.add SignatureFinding(kind: skLuks, name: "luks",
                                offset: $regionOffset, ambiguous: false)
    inc found
  if matchesAt(buffer, 0, "\xc0\x7f\xa1\x0b"):
    result.add SignatureFinding(kind: skZfsMember, name: "zfs_member",
                                offset: $regionOffset, ambiguous: false)
    inc found

  if found > 1:
    # Two recognisable signatures in the same region are **ambivalent**:
    # the region is not attributable to one owner, and the conservative
    # policy refuses it.
    for i in 0 ..< result.len:
      result[i].ambiguous = true

proc probe*(fd: cint): SignatureProbe =
  ## Probe an open descriptor for residual metadata.
  ##
  ## The probe is bounded and read-only. A read failure is an incomplete
  ## coverage, never an absence.
  ##
  ## A **short** read is a failure too: a region that was not read
  ## completely was not classified, and a probe that did not read what it
  ## promised never reports a successful completion.
  result.performed = true
  result.ok = false
  result.findings = @[]
  result.bytesRead = "0"
  result.reason = ""
  var total = 0
  var first = newString(ProbeFirstRegion)
  let readFirst = posix.pread(fd, addr first[0], ProbeFirstRegion, 0)
  if readFirst < 0:
    result.reason = "the probe could not read the first region of the device"
    return
  if readFirst != ProbeFirstRegion:
    result.reason = "the probe read only " & $readFirst & " of " &
      $ProbeFirstRegion & " bytes of the first region of the device"
    result.bytesRead = $readFirst
    return
  total += readFirst
  result.findings.add classify(first, 0)
  var backup = newString(512)
  let readBackup = posix.pread(fd, addr backup[0], 512, ProbeBackupHeaderOffset)
  if readBackup < 0:
    result.reason = "the probe could not read the backup partition-table header"
    result.bytesRead = $total
    return
  if readBackup != 512:
    result.reason = "the probe read only " & $readBackup & " of 512 bytes of " &
      "the backup partition-table header"
    result.bytesRead = $(total + readBackup)
    return
  total += readBackup
  # The second region is **classified** as well: a backup partition-table
  # header that carries a signature is a signature of the device, and a
  # region that is not classified is a region that was not observed.
  result.findings.add classify(backup, ProbeBackupHeaderOffset)
  result.bytesRead = $total
  if total > MaxProbeBytes:
    result.reason = "the probe exceeded its byte bound"
    return
  result.ok = true
