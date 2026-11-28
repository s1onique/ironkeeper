## The protocol-specific representation of the persistent identifiers.
##
## A persistent identifier is not "a hexadecimal string of at least eight
## digits". Each protocol has its **own** representation, and an identifier
## that does not satisfy the representation of its protocol is not a usable
## identifier: it names nothing.
##
## This module is the single place where the representation of an
## identifier is decided. The identity reconciliation asks it, and never
## decides the representation itself.
##
## ## The representations
##
## | kind | representation |
## |---|---|
## | SCSI logical-unit WWN | a NAA identifier: 16 hexadecimal digits |
## | ATA WWN | 16 hexadecimal digits, conventionally prefixed `0x` |
## | NVMe EUI-64 | 16 hexadecimal digits |
## | NVMe NGUID | 32 hexadecimal digits |
## | NVMe UUID | 8-4-4-4-12 hexadecimal digits with dashes |
##
## ## The namespaces
##
## The namespace of an identifier is **not** derived from the kind alone:
## the kernel reports the NVMe identifiers of a **namespace**, the SCSI and
## ATA world-wide names of a **logical unit**, and the controller serial of
## a **controller**. A controller serial is never a namespace identifier, and
## a SCSI world-wide name is never an NVMe namespace identifier.

import std/strutils

type
  IdentifierForm* = enum
    ## The protocol-specific representation of an identifier.
    ifUnknown
      ## The representation could not be decided.
    ifScsiWwn
      ## A SCSI logical-unit world-wide name.
    ifAtaWwn
      ## An ATA world-wide name.
    ifEui64
      ## An NVMe namespace EUI-64.
    ifNguid
      ## An NVMe namespace global unique identifier.
    ifNvmeUuid
      ## An NVMe namespace UUID.

proc isHexDigits*(text: string): bool =
  ## True when the text consists only of hexadecimal digits.
  if text.len == 0:
    return false
  for ch in text:
    if ch notin {'0' .. '9'} and ch notin {'a' .. 'f'} and ch notin {'A' .. 'F'}:
      return false
  true

proc stripHexPrefix*(text: string): string =
  ## Remove a `0x` or `0X` prefix.
  if text.len > 2 and text[0] == '0' and (text[1] == 'x' or text[1] == 'X'):
    return text[2 .. ^1]
  text

proc isScsiWwnForm*(text: string): bool =
  ## True when the text is a usable SCSI logical-unit world-wide name.
  ##
  ## The representation is the NAA identifier: sixteen hexadecimal
  ## digits, or thirty-two for the extended NAA formats. A shorter or a
  ## longer value is not a SCSI world-wide name.
  let hex = stripHexPrefix(text.strip())
  (hex.len == 16 or hex.len == 32) and isHexDigits(hex)

proc isAtaWwnForm*(text: string): bool =
  ## True when the text is a usable ATA world-wide name.
  ##
  ## The representation is sixteen hexadecimal digits. The `0x` prefix is
  ## conventional and is accepted, but it is not required: the digits are
  ## what the identifier consists of.
  let hex = stripHexPrefix(text.strip())
  hex.len == 16 and isHexDigits(hex)

proc isEui64Form*(text: string): bool =
  ## True when the text is a usable NVMe EUI-64.
  let hex = stripHexPrefix(text.strip())
  hex.len == 16 and isHexDigits(hex)

proc isNguidForm*(text: string): bool =
  ## True when the text is a usable NVMe NGUID.
  let hex = stripHexPrefix(text.strip())
  hex.len == 32 and isHexDigits(hex)

proc isNvmeUuidForm*(text: string): bool =
  ## True when the text is a usable NVMe namespace UUID.
  ##
  ## The representation is the canonical 8-4-4-4-12 form with hexadecimal
  ## digits. A UUID without the dashes is **not** accepted: it is a
  ## different spelling, and accepting it would let two spellings of the
  ## same identifier be compared as two different identifiers.
  let text = text.strip()
  if text.len != 36:
    return false
  for pos in [8, 13, 18, 23]:
    if text[pos] != '-':
      return false
  var digits = ""
  for i, ch in text:
    if i in [8, 13, 18, 23]:
      continue
    digits.add ch
  digits.len == 32 and isHexDigits(digits)

proc canonicalUuid*(text: string): string =
  ## The canonical lowercase form of a UUID.
  text.strip().toLowerAscii

proc canonicalHex*(text: string): string =
  ## The canonical lowercase hexadecimal form of an identifier.
  stripHexPrefix(text.strip()).toLowerAscii

proc classifyIdentifier*(text: string, namespaceIsNvme: bool,
                        isScsi: bool): IdentifierForm =
  ## Decide the protocol-specific representation of an observed identifier.
  ##
  ## The decision uses the **namespace** of the observation and the
  ## **protocol** of the device, never the length of the text alone. An
  ## NVMe namespace identifier is an EUI-64, an NGUID or a UUID; a
  ## world-wide name of a SCSI device is a SCSI WWN, and the world-wide
  ## name of an ATA device is an ATA WWN.
  ##
  ## The **Linux namespace ABI** is the authority for the prefix of an
  ## NVMe namespace identifier: the kernel reports the EUI-64 and the
  ## NGUID of a namespace with the prefix `eui.`, and the two are
  ## distinguished by their length - sixteen hexadecimal digits for the
  ## EUI-64 and thirty-two for the NGUID. The UUID carries the prefix
  ## `uuid.`, and the kernel's composite fallback carries the prefix
  ## `nvme.`; the fallback names **no** persistent identifier and is
  ## therefore never given authority.
  let raw = text.strip()
  if raw.len == 0:
    return ifUnknown
  # The kernel's NVMe `wwid` carries the namespace of the identifier in
  # its prefix: `uuid.`, `eui.` or the composite fallback `nvme.`.
  let dot = raw.find('.')
  if dot > 0:
    let prefix = raw[0 ..< dot].toLowerAscii
    let rest = raw[dot + 1 .. ^1]
    if prefix == "uuid":
      if isNvmeUuidForm(rest): return ifNvmeUuid
      return ifUnknown
    if prefix == "eui":
      # The EUI-64 and the NGUID share the prefix and are distinguished
      # by their length.
      if isEui64Form(rest): return ifEui64
      if isNguidForm(rest): return ifNguid
      return ifUnknown
    if prefix == "nguid":
      if isNguidForm(rest): return ifNguid
      return ifUnknown
    if prefix == "nvme":
      # The kernel's composite fallback names the namespace, not a
      # persistent identifier of it.
      return ifUnknown
  if namespaceIsNvme:
    # A bare NVMe namespace identifier: the representation decides.
    if isNguidForm(raw): return ifNguid
    if isEui64Form(raw): return ifEui64
    if isNvmeUuidForm(raw): return ifNvmeUuid
    return ifUnknown
  if isScsi:
    if isScsiWwnForm(raw): return ifScsiWwn
    return ifUnknown
  if isAtaWwnForm(raw): return ifAtaWwn
  ifUnknown
