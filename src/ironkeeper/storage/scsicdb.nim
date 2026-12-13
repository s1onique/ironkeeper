## The closed, typed, read-only SCSI diagnostic command vocabulary.
##
## ## Why a vocabulary and not a CDB interface
##
## Ironkeeper never lets a caller supply command bytes. The caller names a
## **diagnostic question** - "the pending defects log", "the protocol
## specific port log" - and this module turns that name into one fixed CDB
## over an allowlist of page and subpage codes. There is no opcode field,
## no flag field and no parameter pointer in the public type: a command
## that this module does not construct cannot be issued at all.
##
## ## What every command in the vocabulary has in common
##
## They are all **data-in** commands. They read one page, they allocate a
## bounded amount of memory, and they never carry a parameter list. The
## one control field that could alter the device - the LOG SENSE
## parameter-control reset (`PCR`) - is not representable, and the
## parameter-control (`PC`) field is fixed to the cumulative values that a
## read-only observation requires. There is no MODE SELECT, no LOG SELECT,
## no self-test activation, no background-scan start and no write command
## anywhere in the vocabulary, because none of them is a question.
##
## ## The bounds
##
## The allocation length is bounded per command family, the timeout is
## bounded by one ceiling, and both are refused outside their range rather
## than clamped: a caller that asks for an unbounded transfer is a caller
## with a defect, and the answer to a defect is a refusal.

import std/strutils

const
  OpInquiry* = 0x12
    ## The INQUIRY opcode.
  OpLogSense* = 0x4d
    ## The LOG SENSE opcode.

  LogPageSupportedPages* = 0x00
    ## The supported log pages page.
  LogPageWriteErrors* = 0x02
    ## The write error counter log page.
  LogPageReadErrors* = 0x03
    ## The read error counter log page.
  LogPageVerifyErrors* = 0x05
    ## The verify error counter log page.
  LogPageNonMediumErrors* = 0x06
    ## The non-medium error log page.
  LogPageTemperature* = 0x0d
    ## The temperature log page.
  LogPageStartStop* = 0x0e
    ## The start-stop cycle counter log page.
  LogPageSelfTest* = 0x10
    ## The self-test results log page.
  LogPageBackgroundResults* = 0x15
    ## The background scan results log page.
  LogPageProtocolSpecificPort* = 0x18
    ## The protocol specific port log page.
  LogPageInformationalExceptions* = 0x2f
    ## The informational exceptions log page.

  SubpageNoSubpage* = 0x00
    ## The subpage code of a page that carries no subpage.
  SubpagePendingDefects* = 0x01
    ## The pending defects subpage of the background results page.
  SubpageSupportedSubpages* = 0xff
    ## The subpage code that requests the supported-subpage form.

  VpdSupportedPages* = 0x00
    ## The supported VPD pages page.
  VpdUnitSerial* = 0x80
    ## The unit serial number VPD page.
  VpdDeviceIdentification* = 0x83
    ## The device identification VPD page.

  ParameterControlCumulative* = 0x01
    ## The only parameter control Ironkeeper requests: cumulative values.
  ParameterPointerNone* = 0
    ## The parameter pointer of every command in the vocabulary.

  MinAllocationLength* = 4
    ## The smallest allocation that can hold a page header.
  MaxInquiryAllocationLength* = 255
    ## The implementation ceiling of an INQUIRY transfer.
    ##
    ## An INQUIRY allocation field is two bytes wide, but no standard or
    ## VPD page of a device in scope is larger than this ceiling. The
    ## ceiling is an implementation decision, not a limit of the standard.
  MaxLogSenseAllocationLength* = 65535
    ## The implementation ceiling of a LOG SENSE transfer, which is also
    ## the width of the CDB field itself.
  MaxDiagnosticTimeoutMs* = 30000
    ## The implementation ceiling of one diagnostic command.

type
  DiagnosticCommandKind* = enum
    ## The diagnostic questions Ironkeeper may ask.
    dckInquiryStandard
      ## The standard INQUIRY data.
    dckInquiryVpd
      ## One VPD page.
    dckLogSense
      ## One log page, one subpage and one parameter control.

  DiagnosticCommand* = object
    ## One diagnostic question.
    ##
    ## The type carries **no** opcode, no control byte, no CDB and no
    ## arbitrary page code: a value of this type can only name a page that
    ## the allowlist already contains.
    kind*: DiagnosticCommandKind
    pageCode*: int
      ## The VPD page or the log page.
    subpageCode*: int
      ## The log subpage. Ignored by the INQUIRY forms.
    allocationLength*: int
      ## The bounded transfer size.
    timeoutMs*: int
      ## The bounded command deadline.

  BuiltCommand* = object
    ## The validated CDB of an accepted question.
    ##
    ## The fields are **not** exported. A caller cannot assemble a command
    ## of its own: the only values of this type that exist were produced by
    ## `buildDiagnostic`, and `validateCdb` re-checks the bytes at the
    ## execution boundary before the transport allocates a buffer or calls
    ## the ioctl.
    cdbField: array[16, byte]
    cdbLenField: int
    dxferLengthField: int
      ## The number of bytes the command asks the device to return.
    timeoutField: int

  BuildVerdict* = object
    ## The result of turning a question into a CDB.
    ##
    ## A refusal is a **typed outcome**, not an exception: the caller
    ## records it as a refused observation.
    ok*: bool
    command*: BuiltCommand
    refusal*: string
      ## Why the question was refused. Empty when `ok`.

const
  AllowedLogPages* = [
    (LogPageSupportedPages, SubpageNoSubpage),
    (LogPageSupportedPages, SubpageSupportedSubpages),
    (LogPageWriteErrors, SubpageNoSubpage),
    (LogPageReadErrors, SubpageNoSubpage),
    (LogPageVerifyErrors, SubpageNoSubpage),
    (LogPageNonMediumErrors, SubpageNoSubpage),
    (LogPageTemperature, SubpageNoSubpage),
    (LogPageStartStop, SubpageNoSubpage),
    (LogPageSelfTest, SubpageNoSubpage),
    (LogPageBackgroundResults, SubpageNoSubpage),
    (LogPageBackgroundResults, SubpagePendingDefects),
    (LogPageProtocolSpecificPort, SubpageNoSubpage),
    (LogPageInformationalExceptions, SubpageNoSubpage)]
    ## Every log page Ironkeeper may read, with the subpage it may use.
    ##
    ## The list is the whole vocabulary. A page that is not here is not
    ## readable: vendor-specific pages, the last-N error events page and
    ## every page that could carry a parameter list or a reset are absent
    ## on purpose.

  AllowedVpdPages* = [VpdSupportedPages, VpdUnitSerial,
                      VpdDeviceIdentification]
    ## Every VPD page Ironkeeper may read.

proc isAllowedLogPage*(pageCode, subpageCode: int): bool =
  ## True when the (page, subpage) pair is in the vocabulary.
  for pair in AllowedLogPages:
    if pair[0] == pageCode and pair[1] == subpageCode:
      return true
  false

proc isAllowedVpdPage*(pageCode: int): bool =
  ## True when the VPD page is in the vocabulary.
  for page in AllowedVpdPages:
    if page == pageCode:
      return true
  false

proc refuse(reason: string): BuildVerdict =
  BuildVerdict(ok: false, refusal: reason)

proc be16Of(cdb: openArray[byte], offset: int): int =
  ## A two-byte big-endian CDB field.
  (int(cdb[offset]) shl 8) or int(cdb[offset + 1])

proc validateCdb*(cdb: openArray[byte], cdbLen, allocation,
                  timeoutMs: int): string =
  ## Why a command representation is refused, or the empty string when it is
  ## one that the diagnostic vocabulary can have produced.
  ##
  ## This is the authority of the **execution** boundary. The transport calls
  ## it on the exact bytes it is about to submit, before it allocates a
  ## transfer buffer and before it calls the ioctl. A data-in transfer alone
  ## does not establish a non-mutating command - MODE SELECT and LOG SELECT
  ## are data-out commands that have been issued with the wrong direction
  ## before - so the operation code is allowlisted here, the direction is
  ## fixed by the transport and the flags, the page control, the parameter
  ## pointer and the control byte are checked field by field.
  if timeoutMs < 1 or timeoutMs > MaxDiagnosticTimeoutMs:
    return "the diagnostic timeout is outside the accepted range"
  if allocation < MinAllocationLength:
    return "the allocation length is smaller than a page header"
  if cdbLen < 6 or cdbLen > cdb.len:
    return "the command length is outside the accepted range"
  case int(cdb[0])
  of OpLogSense:
    if cdbLen != 10:
      return "a LOG SENSE command is exactly ten bytes"
    if int(cdb[1]) != 0:
      return "a diagnostic LOG SENSE command keeps SP and the reserved " &
        "bits clear"
    if (int(cdb[2]) shr 6) != ParameterControlCumulative:
      return "the parameter control is not the cumulative form"
    let page = int(cdb[2]) and 0x3f
    let subpage = int(cdb[3])
    if not isAllowedLogPage(page, subpage):
      return "the log page and subpage pair is not in the diagnostic " &
        "vocabulary"
    if int(cdb[4]) != 0 or int(cdb[5]) != 0:
      return "the parameter pointer is not zero"
    if int(cdb[6]) != 0:
      return "the reserved byte of the ten-byte LOG SENSE form is not zero"
    if allocation > MaxLogSenseAllocationLength:
      return "the LOG SENSE allocation length exceeds the CDB field"
    if be16Of(cdb, 7) != allocation:
      return "the allocation length field does not carry the transfer length"
    if int(cdb[9]) != 0:
      return "the control byte is not zero"
    ""
  of OpInquiry:
    if cdbLen != 6:
      return "an INQUIRY command is exactly six bytes"
    if allocation > MaxInquiryAllocationLength:
      return "the INQUIRY allocation length exceeds the ceiling"
    if int(cdb[1]) == 0x00:
      if int(cdb[2]) != 0:
        return "a standard INQUIRY names a page"
    elif int(cdb[1]) == 0x01:
      if not isAllowedVpdPage(int(cdb[2])):
        return "the VPD page is not in the diagnostic vocabulary"
    else:
      return "the INQUIRY flags are not in the diagnostic vocabulary"
    if be16Of(cdb, 3) != allocation:
      return "the allocation length field does not carry the transfer length"
    if int(cdb[5]) != 0:
      return "the control byte is not zero"
    ""
  else:
    "the operation code is not in the diagnostic vocabulary"

proc buildDiagnostic*(cmd: DiagnosticCommand): BuildVerdict =
  ## Turn one diagnostic question into its fixed CDB.
  ##
  ## The function is total: every question has either a CDB or a typed
  ## refusal, and a refusal never becomes a command with a defaulted field.
  if cmd.timeoutMs < 1 or cmd.timeoutMs > MaxDiagnosticTimeoutMs:
    return refuse("the diagnostic timeout is outside the accepted range")
  if cmd.allocationLength < MinAllocationLength:
    return refuse("the allocation length is smaller than a page header")

  case cmd.kind
  of dckInquiryStandard:
    if cmd.allocationLength > MaxInquiryAllocationLength:
      return refuse("the INQUIRY allocation length exceeds the ceiling")
    result.ok = true
    result.command.cdbField[0] = byte(OpInquiry)
    # Byte 1 is zero: neither the obsolete CMDDT form nor EVPD is
    # requested, so the standard data is returned.
    result.command.cdbField[1] = 0
    result.command.cdbField[2] = 0
    result.command.cdbField[3] = byte((cmd.allocationLength shr 8) and 0xff)
    result.command.cdbField[4] = byte(cmd.allocationLength and 0xff)
    result.command.cdbLenField = 6
    result.command.dxferLengthField = cmd.allocationLength
    result.command.timeoutField = cmd.timeoutMs
  of dckInquiryVpd:
    if not isAllowedVpdPage(cmd.pageCode):
      return refuse("the VPD page is not in the diagnostic vocabulary")
    if cmd.allocationLength > MaxInquiryAllocationLength:
      return refuse("the INQUIRY allocation length exceeds the ceiling")
    result.ok = true
    result.command.cdbField[0] = byte(OpInquiry)
    # EVPD is set; CMDDT stays clear.
    result.command.cdbField[1] = 0x01
    result.command.cdbField[2] = byte(cmd.pageCode and 0xff)
    result.command.cdbField[3] = byte((cmd.allocationLength shr 8) and 0xff)
    result.command.cdbField[4] = byte(cmd.allocationLength and 0xff)
    result.command.cdbLenField = 6
    result.command.dxferLengthField = cmd.allocationLength
    result.command.timeoutField = cmd.timeoutMs
  of dckLogSense:
    if not isAllowedLogPage(cmd.pageCode, cmd.subpageCode):
      return refuse("the log page and subpage pair is not in the " &
                    "diagnostic vocabulary")
    if cmd.allocationLength > MaxLogSenseAllocationLength:
      return refuse("the LOG SENSE allocation length exceeds the CDB field")
    result.ok = true
    result.command.cdbField[0] = byte(OpLogSense)
    # SP is clear. The subpage is selected by byte 3 alone: SP would select
    # the subpage format of the whole command, and the diagnostic vocabulary
    # never uses that form.
    result.command.cdbField[1] = 0
    # The parameter control is fixed to cumulative values: the reset and
    # the threshold forms are not reachable.
    result.command.cdbField[2] =
      byte((ParameterControlCumulative shl 6) or (cmd.pageCode and 0x3f))
    result.command.cdbField[3] = byte(cmd.subpageCode and 0xff)
    # The parameter pointer is fixed to zero: no partial page request and
    # no vendor-specific offset is expressible.
    result.command.cdbField[4] = 0
    result.command.cdbField[5] = 0
    # Byte 6 is reserved. The allocation length of the ten-byte LOG SENSE
    # form lives in bytes 7-8, not in bytes 6-7.
    result.command.cdbField[6] = 0
    result.command.cdbField[7] = byte((cmd.allocationLength shr 8) and 0xff)
    result.command.cdbField[8] = byte(cmd.allocationLength and 0xff)
    # The control byte is zero: no NACA, no link and no flag.
    result.command.cdbField[9] = 0
    result.command.cdbLenField = 10
    result.command.dxferLengthField = cmd.allocationLength
    result.command.timeoutField = cmd.timeoutMs
  # The builder and the execution boundary share one validator: a command
  # the boundary would refuse is refused here, where the refusal can still be
  # reported as a question that was not asked.
  let refusal = validateCdb(result.command.cdbField,
                            result.command.cdbLenField,
                            result.command.dxferLengthField,
                            result.command.timeoutField)
  if refusal.len > 0:
    return refuse("the built command is not valid: " & refusal)

proc cdbBytes*(built: BuiltCommand): array[16, byte] =
  ## The exact command bytes of a validated command.
  built.cdbField

proc commandLength*(built: BuiltCommand): int =
  ## The number of command bytes a validated command submits.
  built.cdbLenField

proc transferLength*(built: BuiltCommand): int =
  ## The number of bytes a validated command asks the device to return.
  built.dxferLengthField

proc deadlineMs*(built: BuiltCommand): int =
  ## The deadline the validated question carried.
  built.timeoutField

proc accepted*(built: BuiltCommand): string =
  ## The empty string when a validated command is still acceptable to the
  ## execution boundary, otherwise the reason it is refused.
  ##
  ## The transport calls this on the bytes it is about to submit: a value
  ## that somehow left the vocabulary is stopped before a buffer is
  ## allocated and before the ioctl is invoked.
  validateCdb(built.cdbField, built.cdbLenField, built.dxferLengthField,
              built.timeoutField)

proc commandText*(cmd: DiagnosticCommand): string =
  ## The stable text of a diagnostic question.
  ##
  ## The text is evidence: it names the page and the subpage exactly as the
  ## command asked for them, so that a decoder conclusion can be tied to the
  ## command that produced it.
  case cmd.kind
  of dckInquiryStandard:
    "INQUIRY standard"
  of dckInquiryVpd:
    "INQUIRY VPD 0x" & cmd.pageCode.toHex(2)
  of dckLogSense:
    "LOG SENSE 0x" & cmd.pageCode.toHex(2) & "/0x" &
      cmd.subpageCode.toHex(2)
