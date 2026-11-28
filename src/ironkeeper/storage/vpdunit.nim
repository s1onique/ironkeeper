## The decoding of a cached SCSI vital product data page 0x80.
##
## The page 0x80 is the **unit serial number** page of a SCSI logical
## unit. The Linux SCSI core reads the page while the device is probed and
## keeps the result in its own cache, which the kernel exposes passively
## through the sysfs attribute `vpd_pg80` of the SCSI device directory.
##
## Ironkeeper reads that cache and **never** issues an active SCSI INQUIRY
## to fill a missing passive observation. An absent observation stays
## absent.
##
## ## The format of the cached page
##
## The cached page is the **raw page**:
##
## ```text
## byte 0      the page code, 0x80 for the unit serial number page
## byte 1..2   the length of the payload, big endian
## byte 3..    the payload itself
## ```
##
## The payload of the page 0x80 is a **byte string**, not a text of a
## declared length: the device pads it to the length it declares. The
## padding is the space (or the NUL) that surrounds the serial number, and
## it is removed here. The identity data itself is never repaired: a
## payload that is not printable text names nothing, and the page is
## refused instead of being turned into a serial number.
##
## The module is a **pure decoder**: it reads no file and runs no tool.
## The owner of the file system access is `sysfs.nim`.

const
  UnitSerialPageCode* = 0x80
    ## The page code of the SCSI unit serial number page.
  VpdUnitSerialAttribute* = "vpd_pg80"
    ## The sysfs attribute of the SCSI device directory that carries the
    ## cached page 0x80 of the unit.
  MaxCachedPageBytes* = 4096
    ## The largest cached page that is read. A larger file is not a
    ## vital product data page, and it is refused rather than read.

type
  CachedUnitPage* = object
    ## The outcome of reading the cached page 0x80 of one unit.
    present*: bool
      ## True when the cached page exists.
    valid*: bool
      ## True when the page carries a usable unit serial number.
    value*: string
      ## The unit serial number, when the page is valid.
    reason*: string
      ## Why the page is not valid, when it is not.

proc decodeCachedUnitPage*(bytes: string): CachedUnitPage =
  ## Decode the cached page 0x80 of a SCSI logical unit.
  ##
  ## The page is accepted only when **all** of the following hold:
  ##
  ##   * the page carries the page code `0x80`;
  ##   * the declared payload length equals the number of the available
  ##     payload bytes;
  ##   * the payload is printable text after the padding is removed.
  ##
  ## A page that fails any of these conditions names nothing. It is
  ## reported as invalid, and it never yields a serial number.
  result.present = true
  result.valid = false
  result.value = ""
  result.reason = ""
  if bytes.len > MaxCachedPageBytes:
    result.reason = "the cached page is larger than the supported bound"
    return
  if bytes.len < 4:
    result.reason = "the cached page is too short to carry a unit serial"
    return
  let code = ord(bytes[0])
  if code != UnitSerialPageCode:
    result.reason = "the cached page carries the page code " & $code &
      " and not the unit serial number page"
    return
  let declared = (ord(bytes[1]) shl 8) or ord(bytes[2])
  let available = bytes.len - 3
  if declared != available:
    result.reason = "the cached page declares " & $declared &
      " payload bytes and carries " & $available
    return
  # The padding of the payload is removed. The identity data itself is
  # never repaired: what remains must be printable text.
  let payload = bytes[3 .. ^1]
  var first = 0
  while first < payload.len and (payload[first] == ' ' or payload[first] == '\0'):
    inc first
  var last = payload.len
  while last > first and (payload[last - 1] == ' ' or payload[last - 1] == '\0'):
    dec last
  if last <= first:
    result.reason = "the unit serial number page carries no text"
    return
  let text = payload[first ..< last]
  for ch in text:
    if ch < ' ' or ch > '~':
      result.reason = "the unit serial number page carries text that is " &
        "not printable"
      return
  result.value = text
  result.valid = true
