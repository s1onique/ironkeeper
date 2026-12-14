## The capability model of one medium's SCSI diagnostic surface.
##
## ## Two axes, never one
##
## The module keeps **capability support** and **observation outcome** apart.
## "The device advertised the page" and "we read the page" are different
## facts, and neither implies the other:
##
##   * support: unknown, advertised, observed supported, observed
##     unsupported, contradictory;
##   * outcome: not attempted, observed, unavailable, malformed, truncated,
##     transport failed, device rejected, permission denied, timed out,
##     refused by authority.
##
## A page that is advertised but whose collection failed is **not**
## unsupported, and a page that is not advertised but answered correctly is
## **observed supported** with a recorded contradiction. The distinction is
## the whole point of the module: it is what turns "the pending defect count
## was absent" into an answerable question.
##
## ## What a probe preserves
##
## Every probe keeps the requested command, the support evidence, the
## response classification, the sense data, the requested and available
## lengths, the observation timestamp, a reference to the raw response and
## the identity of the decoder. Raw bytes are bounded by the caller and the
## bound is recorded when it is reached.
##
## ## What it never claims
##
## A model name is not a capability. Nothing here caches a conclusion across
## a firmware change, a replacement or a registration change: the record
## carries the identity it was taken from, and a caller that finds a
## different identity must discard the record rather than re-use it.

import std/strutils

from ironkeeper/storage/scsicdb import DiagnosticCommand, BuiltCommand,
  dckLogSense, buildDiagnostic, commandText, SubpageSupportedSubpages,
  SubpageNoSubpage, cdbBytes, commandLength
from ironkeeper/storage/scsilog import be16, parseLogPage
from ironkeeper/storage/scsitransport import ScsiResponse, SenseData,
  ScsiOutcome, sooCompleted, sooDeviceRejected, sooTransportFailed,
  sooTimedOut, sooPermissionDenied, sooUnavailable, sooCommandRefused,
  senseClassName, classifySense, refusesCommand, succeeded, sclInvalidCommand,
  sclInvalidField, SenseFormat, sfFixed, sfDescriptor

const
  DecoderIdentity* = "irk-scsi-log-v1"
    ## The identity of the decoders in this module and in the page
    ## decoders built on it.
  MaxDiagnosticEvidenceBytes* = 65536
    ## The implementation ceiling of one command's preserved response.

type
  CapabilitySupport* = enum
    ## Whether the medium supports a diagnostic page.
    csUnknown
    csAdvertised
      ## The supported-pages log named it, and no probe was made.
    csObservedSupported
      ## A probe answered with a usable response of the requested page.
    csObservedUnsupported
      ## A probe was refused with page-specific sense evidence.
    csCommandUnsupported
      ## The device rejected the **operation code** itself. This is a
      ## statement about the command family, and it is deliberately kept
      ## apart from `csObservedUnsupported`: an invalid operation code says
      ## nothing about one page or one subpage, so it can never establish
      ## that a particular page is unsupported.
    csContradictory
      ## The advertisement and the probe disagree.

  DiagnosticOutcome* = enum
    ## What happened when the page was requested.
    doNotAttempted
    doObserved
    doUnavailable
    doMalformed
    doTruncated
    doTransportFailed
    doDeviceRejected
    doPermissionDenied
    doTimedOut
    doRefusedByAuthority

  PageIdentity* = object
    ## One log page and subpage pair.
    pageCode*: int
    subpageCode*: int

  PageAdvertisement* = object
    ## The result of one supported-pages enumeration.
    outcome*: DiagnosticOutcome
    subpageForm*: bool
      ## True when the subpage form was requested.
    honoured*: bool
      ## True when the response carried the page and subpage that were
      ## requested. A response that ignored the subpage field is not an
      ## enumeration of subpages.
    spf*: bool
      ## The subpage-format bit the response actually carried. It is
      ## preserved because it is what distinguishes an honoured subpage
      ## advertisement from an ordinary one that merely repeated the request.
    declaredLength*: int
      ## The page length the response declared, or `-1` when the response was
      ## too short to carry one.
    availableLength*: int
      ## The payload bytes that were actually present after the header.
    complete*: bool
      ## True when the advertisement is honoured, carries its whole declared
      ## payload and satisfies the pair boundary. Only a complete
      ## advertisement can establish the **absence** of a page: an incomplete
      ## enumeration says what it saw, never what it did not see.
    pairs*: seq[PageIdentity]
    detail*: string

  CapabilityRecord* = object
    ## Everything one probe established, and everything it preserved.
    page*: PageIdentity
    command*: string
    cdb*: string
      ## The exact validated command bytes, as lowercase hexadecimal. A
      ## reader can re-issue the command from this field alone.
    timeoutMs*: int
      ## The deadline the question carried.
    support*: CapabilitySupport
    outcome*: DiagnosticOutcome
    evidence*: string
    sense*: SenseData
    senseClass*: string
    ioctlOk*: bool
    ioctlErrno*: int
    scsiStatus*: int
    hostStatus*: int
    driverStatus*: int
    residual*: int
      ## The residual the driver reported, which may be negative.
    requestedLength*: int
    availableLength*: int
    rawBytes*: int
    evidenceRef*: string
      ## The identity of the preserved raw response.
    timestamp*: string
      ## The instant this command was observed, not the instant the
      ## operation started.
    decoder*: string
    detail*: string
    evidenceId*: string
      ## The identity of the command evidence this record is bound to, set by
      ## the composition that preserved the raw response. It is what lets an
      ## observation name the exact command it came from instead of the
      ## operation it happened to belong to.
    advertisement*: PageAdvertisement
      ## The decoded advertisement, when this probe was an enumeration. It is
      ## decoded once, by the dedicated enumeration grammar, and never by the
      ## parameter grammar.
    commandRejected*: bool
      ## True when the device rejected the operation code itself. It is
      ## recorded beside the page support so that "LOG SENSE is not
      ## implemented" and "this page is not supported" are never the same
      ## conclusion.
    fieldRejected*: string
      ## The CDB field a page-specific invalid-field rejection named (`page
      ## code` or `subpage code`), or the empty string.
      ##
      ## It is what keeps "the device refused the page field" distinct from
      ## "the device refused some field of this command" in the document
      ## itself, and not only in the prose of `evidence`: a reader that wants
      ## to know whether a rejection addressed the page can ask this field
      ## instead of parsing a sentence.

proc supportName*(s: CapabilitySupport): string =
  ## The stable wire name of a capability support state.
  case s
  of csUnknown: "unknown"
  of csAdvertised: "advertised"
  of csObservedSupported: "observed_supported"
  of csObservedUnsupported: "observed_unsupported"
  of csCommandUnsupported: "command_unsupported"
  of csContradictory: "contradictory"

proc outcomeName*(o: DiagnosticOutcome): string =
  ## The stable wire name of a diagnostic observation outcome.
  case o
  of doNotAttempted: "not_attempted"
  of doObserved: "observed"
  of doUnavailable: "unavailable"
  of doMalformed: "malformed"
  of doTruncated: "truncated"
  of doTransportFailed: "transport_failed"
  of doDeviceRejected: "device_rejected"
  of doPermissionDenied: "permission_denied"
  of doTimedOut: "timed_out"
  of doRefusedByAuthority: "refused_by_authority"

proc pageText*(page: PageIdentity): string =
  ## The stable text of a page, `0x15/0x01`.
  "0x" & page.pageCode.toHex(2) & "/0x" & page.subpageCode.toHex(2)

proc isEnumeration*(page: PageIdentity): bool =
  ## True when the page is one of the two supported-pages enumerations.
  ##
  ## The two enumerations are the only responses whose payload is a run of
  ## page codes rather than a parameter list. Dispatching on the page the
  ## operation asked for - not on the shape of the answer - is what keeps a
  ## well-formed advertisement out of the parameter grammar.
  page.pageCode == 0x00 and page.subpageCode in {0x00, 0xff}

proc decodeSupportedPages*(body: seq[byte], subpageForm: bool):
    PageAdvertisement =
  ## Decode a supported log pages response.
  ##
  ## The payload of this page is **not** a parameter list: it is a run of
  ## one-byte page codes, or of two-byte page and subpage pairs. The envelope
  ## is therefore validated on its own terms before a single pair is read:
  ##
  ##   * the page code must be the supported-pages page;
  ##   * the subpage-format bit must say which form the device answered in -
  ##     `SPF` set with subpage `0xff` for the subpage form, `SPF` clear with
  ##     subpage `0x00` for the ordinary form;
  ##   * a subpage request answered in the ordinary form is **not honoured**,
  ##     and its payload is not read as pairs;
  ##   * the declared payload length must not exceed the bytes present, and a
  ##     complete subpage advertisement must end on a pair boundary.
  ##
  ## A malformed or unhonoured advertisement establishes nothing: it neither
  ## names a supported page nor establishes the absence of one. A truncated
  ## advertisement keeps the pairs it carried and is never complete, so it
  ## cannot establish absence either.
  result.pairs = @[]
  result.subpageForm = subpageForm
  result.declaredLength = -1
  result.availableLength = 0
  if body.len < 4:
    result.outcome = doMalformed
    result.detail = "the response is shorter than a log page header"
    return
  let pageField = int(body[0])
  let page = pageField and 0x3f
  result.spf = (pageField and 0x40) != 0
  let subpage = int(body[1])
  if page != 0:
    result.outcome = doMalformed
    result.detail = "the response reports page 0x" & page.toHex(2) &
      " instead of the supported pages page"
    return
  let declared = be16(body, 2)
  if declared < 0:
    result.outcome = doMalformed
    result.detail = "the declared page length is not available"
    return
  result.declaredLength = declared
  result.availableLength = body.len - 4

  if subpageForm:
    if not result.spf:
      # The device answered the subpage request in the ordinary form. Its
      # payload is a run of one-byte page codes, so reading it as pairs would
      # invent page/subpage combinations the device never named. The answer is
      # a valid ordinary enumeration that does not enumerate subpages, and it
      # contributes no pair to this enumeration.
      if subpage != 0:
        result.outcome = doMalformed
        result.detail = "the response carries subpage 0x" & subpage.toHex(2) &
          " with the subpage-format bit clear; it is neither form of the " &
          "supported pages page"
        return
      result.outcome = doObserved
      result.detail = "the device answered the subpage request in the " &
        "ordinary form (SPF clear, subpage 0x00); the answer is not a " &
        "subpage enumeration"
      return
    if subpage != 0xff:
      result.outcome = doMalformed
      result.detail = "the response sets the subpage-format bit and reports " &
        "subpage 0x" & subpage.toHex(2) & " instead of the subpage 0xff it " &
        "was asked for"
      return
    result.honoured = true
    result.outcome = doObserved
    if declared > result.availableLength:
      result.outcome = doTruncated
      result.detail = "the enumeration declares " & $declared &
        " bytes but carries " & $result.availableLength
    elif (declared mod 2) != 0:
      result.outcome = doMalformed
      result.detail = "the subpage enumeration declares " & $declared &
        " bytes, which is not a whole number of page/subpage pairs"
      return
    let limit = min(declared, result.availableLength)
    var offset = 0
    while offset + 1 < limit:
      result.pairs.add PageIdentity(pageCode: int(body[4 + offset] and 0x3f),
                                    subpageCode: int(body[4 + offset + 1]))
      offset += 2
  else:
    if result.spf:
      result.outcome = doMalformed
      result.detail = "the response sets the subpage-format bit in answer to " &
        "the ordinary enumeration"
      return
    if subpage != 0:
      result.outcome = doMalformed
      result.detail = "the response reports subpage 0x" & subpage.toHex(2) &
        " in answer to the ordinary enumeration"
      return
    result.honoured = true
    result.outcome = doObserved
    if declared > result.availableLength:
      result.outcome = doTruncated
      result.detail = "the enumeration declares " & $declared &
        " bytes but carries " & $result.availableLength
    let limit = min(declared, result.availableLength)
    var offset = 0
    while offset < limit:
      result.pairs.add PageIdentity(pageCode: int(body[4 + offset] and 0x3f),
                                    subpageCode: 0)
      inc offset
  result.complete = result.honoured and result.outcome == doObserved

proc advertises*(advertisement: PageAdvertisement, page: PageIdentity): bool =
  ## True when an enumeration names the page.
  ##
  ## A truncated or unhonoured enumeration still names the pairs it carried:
  ## the answer is what the device said, not what the enumeration claims.
  for pair in advertisement.pairs:
    if pair.pageCode == page.pageCode and
       (pair.subpageCode == page.subpageCode or
        (advertisement.subpageForm and pair.subpageCode == 0xff)):
      return true
  false

proc candidatePages*(): seq[PageIdentity] =
  ## The pages whose capability a diagnostic operation attempts to establish.
  ##
  ## The list is the target diagnostic vocabulary of the ACT. It is not a
  ## claim that every medium supports every page: that is exactly what the
  ## probe establishes.
  @[PageIdentity(pageCode: 0x02, subpageCode: 0x00),
    PageIdentity(pageCode: 0x03, subpageCode: 0x00),
    PageIdentity(pageCode: 0x05, subpageCode: 0x00),
    PageIdentity(pageCode: 0x06, subpageCode: 0x00),
    PageIdentity(pageCode: 0x0d, subpageCode: 0x00),
    PageIdentity(pageCode: 0x0e, subpageCode: 0x00),
    PageIdentity(pageCode: 0x10, subpageCode: 0x00),
    PageIdentity(pageCode: 0x15, subpageCode: 0x00),
    PageIdentity(pageCode: 0x15, subpageCode: 0x01),
    PageIdentity(pageCode: 0x18, subpageCode: 0x00),
    PageIdentity(pageCode: 0x2f, subpageCode: 0x00)]

type
  DiagnosticTransport* = proc (built: BuiltCommand,
                               commandText: string): ScsiResponse
    {.closure, gcsafe.}
    ## The transport of one diagnostic operation.
    ##
    ## The composition is given a transport rather than an open descriptor,
    ## so that the same production composition can be exercised against
    ## bounded binary responses without a device and without a second
    ## implementation of the composition.

proc senseText*(sense: SenseData): string =
  ## The stable text of the sense fields, with unknown fields named.
  let key = if sense.senseKey < 0: "unknown" else: "0x" & sense.senseKey.toHex(2)
  let asc = if sense.asc < 0: "unknown" else: "0x" & sense.asc.toHex(2)
  let ascq = if sense.ascq < 0: "unknown" else: "0x" & sense.ascq.toHex(2)
  "sense_key=" & key & " asc=" & asc & " ascq=" & ascq

type
  FieldPointer* = object
    ## The sense-key-specific field pointer a sense response carries.
    ##
    ## ILLEGAL REQUEST / INVALID FIELD IN CDB names **a field of the
    ## command**, and the sense also says which one: in fixed-format sense
    ## the pointer is the sense-key-specific field, in descriptor-format
    ## sense it is the sense-key-specific descriptor (type `0x02`). Both
    ## layouts carry the same three things - a command/data bit, an optional
    ## bit pointer and a sixteen-bit big-endian field pointer - and every one
    ## of them is preserved here, because the inference the caller draws
    ## depends on all three. A response that carries no valid pointer names
    ## no field, and a response whose pointer names parameter data, or a CDB
    ## byte other than the page or the subpage, is not a statement about
    ## this page.
    present*: bool
      ## True when a complete, well-formed pointer carrying SKSV was read.
    fieldPointer*: int
      ## The unsigned sixteen-bit pointer exactly as the sense encoded it,
      ## big-endian, or `-1` when none was read.
    commandField*: bool
      ## The C/D bit: true when the pointer addresses the command (CDB),
      ## false when it addresses the parameter data.
    cdbByte*: int
      ## The zero-based CDB byte offset the pointer names. It is the pointer
      ## itself only when C/D names the command, and `-1` otherwise, so a
      ## parameter-data pointer can never be mistaken for a CDB field.
    bitPointerValid*: bool
      ## True when BPV was set and the bit pointer is therefore defined.
    bitPointer*: int
      ## The bit pointer as the sense encoded it, or `-1` when BPV is clear.
    cdbBit*: int
      ## The bit position the bit pointer names inside `cdbByte`, counted
      ## from the least significant bit, or `-1` when there is no bit
      ## pointer. The pointer is encoded directly: bit pointer `0` names
      ## bit 0 (the least significant bit) and bit pointer `7` names bit 7
      ## (the most significant bit), so the resolved position is the
      ## encoded value itself.
    refusal*: string
      ## Why pointer-shaped evidence was refused, or `""` when nothing was
      ## refused. A refusal is evidence that the response carried something
      ## the wire format does not permit, and it is never read as an absent
      ## pointer.

const
  ## The CDB byte offsets of the two fields that address a log page. A
  ## LOG SENSE carries the page control and the page code in byte 2 and the
  ## subpage code in byte 3, so a field pointer at either of them is a
  ## statement about the page the command addressed.
  LogSensePageField* = 2
  LogSenseSubpageField* = 3

  ## The sense-key-specific flags. Fixed format carries them in sense byte
  ## 15 and descriptor format in the descriptor-relative byte 4; the two
  ## layouts agree bit for bit, which is why one set of constants serves
  ## both decoders.
  SksvBit = 0x80
    ## Sense-key-specific valid: without it the remaining bits of the field
    ## are reserved and carry no pointer.
  CommandDataBit = 0x40
    ## C/D: set when the pointer addresses the command (CDB), clear when it
    ## addresses the parameter data.
  BitPointerValidBit = 0x08
    ## BPV: set when the bit pointer is defined.
  BitPointerMask = 0x07
    ## The three-bit pointer to the bit in error, numbered directly: the
    ## value is the bit position inside the addressed byte, counted from
    ## the least significant bit.

  FixedSenseFieldOffset = 15
    ## The first byte of the fixed-format sense-key-specific field.
  FixedSenseFieldBytes = 3
    ## SKSV, C/D, BPV and the bit pointer, then the two pointer bytes.
  FixedSenseHeaderLength = 8
    ## The fixed-format header: the additional sense length in its byte 7
    ## counts the bytes that follow it.
  DescriptorSenseHeaderLength = 8
    ## The descriptor-format header: its additional sense length is byte 7.
  SenseKeySpecificDescriptorType = 0x02
    ## The sense-key-specific descriptor. Type `0x00` is the **information**
    ## descriptor and never carries a field pointer.
  SenseKeySpecificDescriptorLength = 0x06
    ## The additional length a sense-key-specific descriptor declares; with
    ## its two header bytes the descriptor is eight bytes long.
  DescriptorFlagsOffset = 4
    ## SKSV, C/D, BPV and the bit pointer, descriptor-relative.
  DescriptorPointerOffset = 5
    ## The two big-endian field pointer bytes, descriptor-relative.

proc refusePointer(result: var FieldPointer, reason: string) =
  ## Record pointer-shaped evidence the wire format does not permit.
  result.present = false
  result.fieldPointer = -1
  result.cdbByte = -1
  result.bitPointer = -1
  result.cdbBit = -1
  result.refusal = reason

proc decodeSenseField(flags: byte, pointer: int): FieldPointer =
  ## The three fields both layouts carry, decoded once.
  ##
  ## A bit pointer whose validity bit is clear is not a zero bit pointer:
  ## the bits mean nothing at all, and reading a stale value as an offset
  ## would invent a precision the device did not state.
  result.present = true
  result.fieldPointer = pointer
  result.commandField = (flags and CommandDataBit) != 0
  result.cdbByte = if result.commandField: pointer else: -1
  result.bitPointerValid = (flags and BitPointerValidBit) != 0
  result.bitPointer = if result.bitPointerValid:
                        int(flags and BitPointerMask)
                      else:
                        -1
  # The bit pointer is numbered directly (Linux `scsi_debug.c`
  # `resp_start_stop()` reports the START field, mask 0x01, with bit pointer
  # 0 and the power condition field, mask 0xf0, with bit pointer 7), so the
  # resolved bit position is the encoded value and never its complement.
  result.cdbBit = if result.bitPointerValid: result.bitPointer else: -1

proc fixedFieldPointer(sense: SenseData, result: var FieldPointer) =
  ## The fixed-format sense-key-specific field, or why it is unusable.
  ##
  ## The field is bytes 15 to 17, so the pointer is complete only when both
  ## the response and the additional sense length it declares carry at least
  ## eighteen bytes. A response that sets SKSV and stops short is refused
  ## rather than read for the half of the pointer it happens to contain, and
  ## the two pointer bytes are read as one unsigned big-endian value instead
  ## of as a single byte.
  if sense.raw.len <= FixedSenseFieldOffset:
    return
  let flags = sense.raw[FixedSenseFieldOffset]
  if (flags and SksvBit) == 0:
    # SKSV clear: the whole field is reserved and carries no pointer.
    return
  let declared = FixedSenseHeaderLength + sense.additionalSenseLength
  if sense.raw.len < FixedSenseFieldOffset + FixedSenseFieldBytes or
     sense.additionalSenseLength < 0 or
     declared < FixedSenseFieldOffset + FixedSenseFieldBytes:
    refusePointer(result, "the sense-key-specific field is not fully " &
      "contained in the response and in the additional sense length it " &
      "declares")
    return
  if (flags and BitPointerValidBit) == 0 and (flags and BitPointerMask) != 0:
    refusePointer(result, "the sense declares a bit pointer without setting " &
      "its valid bit")
    return
  result = decodeSenseField(flags, be16(sense.raw, FixedSenseFieldOffset + 1))

proc descriptorFieldPointer(sense: SenseData, result: var FieldPointer) =
  ## The descriptor-format sense-key-specific descriptor, or why it is
  ## unusable.
  ##
  ## The descriptors are walked only inside the envelope the header declares
  ## - its byte 7 additional sense length, bounded by the bytes actually
  ## present - so a descriptor that runs past the declared sense data is
  ## refused instead of being read out of padding or out of a neighbouring
  ## descriptor. **Every** descriptor's extent is validated before the
  ## cursor advances, including a descriptor of a type this decoder does not
  ## interpret: a malformed trailing descriptor means the descriptor chain
  ## itself is unusable, and a chain that cannot be walked establishes no
  ## field pointer even when an earlier descriptor looked well formed. Two
  ## sense-key-specific descriptors are ambiguous and are refused, and so is
  ## one that declares any additional length other than six. The flags and
  ## the pointer come from descriptor-relative bytes 4 and 5-6; byte 6 of
  ## the descriptor is neither, and reading a pointer from it is the mistake
  ## type `0x02` exists to prevent.
  if sense.raw.len < DescriptorSenseHeaderLength:
    return
  let declared = int(sense.raw[DescriptorSenseHeaderLength - 1])
  let envelope = min(sense.raw.len, DescriptorSenseHeaderLength + declared)
  var found = -1
  var offset = DescriptorSenseHeaderLength
  while offset + 2 <= envelope:
    let descriptorType = int(sense.raw[offset])
    let descriptorLength = int(sense.raw[offset + 1])
    if offset + 2 + descriptorLength > envelope:
      # The extent is checked for every type, and before anything else is
      # read from the descriptor, so that the cursor can never step past
      # the declared envelope on the strength of a length the response
      # does not back with bytes.
      refusePointer(result, "the descriptor of type 0x" &
        descriptorType.toHex(2) & " declares " & $descriptorLength &
        " additional bytes, which are not contained in the additional " &
        "sense length the response declares")
      return
    if descriptorType == SenseKeySpecificDescriptorType:
      if found >= 0:
        refusePointer(result, "the response carries more than one " &
          "sense-key-specific descriptor")
        return
      if descriptorLength != SenseKeySpecificDescriptorLength:
        refusePointer(result, "the sense-key-specific descriptor declares an " &
          "additional length of " & $descriptorLength & " instead of 6")
        return
      found = offset
    offset += 2 + descriptorLength
  if found < 0:
    return
  let flags = sense.raw[found + DescriptorFlagsOffset]
  if (flags and SksvBit) == 0:
    return
  if (flags and BitPointerValidBit) == 0 and (flags and BitPointerMask) != 0:
    refusePointer(result, "the sense declares a bit pointer without setting " &
      "its valid bit")
    return
  result = decodeSenseField(flags, be16(sense.raw,
                                        found + DescriptorPointerOffset))

proc fieldPointerOf*(sense: SenseData): FieldPointer =
  ## The sense-key-specific field pointer a sense response carries.
  ##
  ## Only a current sense describes this command; a deferred response is
  ## read by the caller before this procedure is consulted, and only
  ## ILLEGAL REQUEST / INVALID FIELD IN CDB (24/00) is eligible to carry a
  ## pointer at all. Both sense layouts are decoded, because a device may
  ## answer in either, and each is decoded as its own specification defines
  ## it rather than as one shared guess:
  ##
  ##   * fixed format reads SKSV, C/D, BPV and the bit pointer from byte 15
  ##     and the field pointer from bytes 16-17;
  ##   * descriptor format reads the same flags from descriptor-relative
  ##     byte 4 of the type `0x02` descriptor and the field pointer from its
  ##     offsets 5-6.
  ##
  ## The caller learns three things it must keep apart: whether a pointer
  ## was read, which address space and offset it names, and whether the
  ## response carried pointer-shaped bytes that were refused. A refusal is
  ## never the same answer as an absent pointer.
  result.present = false
  result.fieldPointer = -1
  result.cdbByte = -1
  result.bitPointerValid = false
  result.bitPointer = -1
  result.cdbBit = -1
  result.refusal = ""
  case sense.format
  of sfFixed:
    fixedFieldPointer(sense, result)
  of sfDescriptor:
    descriptorFieldPointer(sense, result)
  else:
    discard

proc classifyProbe*(response: ScsiResponse, page: PageIdentity,
                    record: var CapabilityRecord) =
  ## Turn one transport result into a capability state and an outcome.
  ##
  ## This is the only place where the two axes are set, and the rules are
  ## deliberately asymmetric: only a command-specific refusal establishes
  ## an unsupported capability, and every other failure leaves the support
  ## **unknown**. A page that answered correctly is observed supported even
  ## when its payload is truncated, because the truncation is an outcome of
  ## the observation and not a property of the page.
  record.requestedLength = response.requestedLength
  record.availableLength = response.availableLength
  record.sense = response.sense
  record.ioctlOk = response.ioctlOk
  record.ioctlErrno = response.ioctlErrno
  record.scsiStatus = response.scsiStatus
  record.hostStatus = response.hostStatus
  record.driverStatus = response.driverStatus
  record.residual = response.residual
  record.senseClass = senseClassName(classifySense(response.sense))
  case response.outcome
  of sooUnavailable:
    record.support = csUnknown
    record.outcome = doUnavailable
    record.evidence = response.detail
  of sooPermissionDenied:
    record.support = csUnknown
    record.outcome = doPermissionDenied
    record.evidence = "the descriptor did not permit the command"
  of sooTimedOut:
    record.support = csUnknown
    record.outcome = doTimedOut
    record.evidence = "the command exceeded its deadline"
  of sooTransportFailed:
    record.support = csUnknown
    record.outcome = doTransportFailed
    record.evidence = "the transfer did not reach the device"
  of sooCommandRefused:
    # The command never reached the device, so the question was not asked
    # and nothing about the page was established. The outcome says exactly
    # that: the operation guard refused it, and a refused command is not an
    # executed command that happened to fail.
    record.support = csUnknown
    record.outcome = doRefusedByAuthority
    record.evidence = "the command representation was refused at the " &
      "execution boundary: " & response.detail
  of sooDeviceRejected:
    record.outcome = doDeviceRejected
    # The sense data is read as a whole - key, ASC **and** ASCQ - because
    # the three say different things. Collapsing them would let "LOG SENSE
    # is not implemented" masquerade as "this subpage is not supported".
    let sense = response.sense
    let senseClass = classifySense(sense)
    if sense.deferred:
      record.support = csUnknown
      record.evidence = "the device returned a deferred sense, which " &
        "describes an earlier command: " & senseText(sense)
    elif senseClass == sclInvalidCommand and sense.ascq == 0x00:
      # ILLEGAL REQUEST / INVALID COMMAND OPERATION CODE. This is a
      # statement about the operation code of the command, not about the
      # page or the subpage it addressed, so it never establishes that a
      # page is unsupported.
      record.support = csCommandUnsupported
      record.commandRejected = true
      record.evidence = "the device rejected the LOG SENSE operation code " &
        "itself (" & senseText(sense) & "); no page support is established " &
        "by it"
    elif senseClass == sclInvalidField and sense.asc == 0x24:
      # ILLEGAL REQUEST / INVALID FIELD IN CDB. Only the standard 24/00
      # assignment is eligible: 24/01, 24/08 and 24/09 are different
      # conditions that merely share the additional sense code, and none of
      # them is a statement about a CDB field. The additional sense code
      # alone says only that *some* field of the command was refused; the
      # sense-key-specific field pointer is what names the field, and the
      # pointer is read - never guessed - in either sense layout.
      if sense.ascq != 0x00:
        record.support = csUnknown
        record.evidence = "the device refused a field of the command with a " &
          "0x24 additional sense code not qualified by 0x00, which is not " &
          "INVALID FIELD IN CDB and names no field of the CDB (" &
          senseText(sense) & ")"
      else:
        let pointer = fieldPointerOf(sense)
        if pointer.refusal.len > 0:
          record.support = csUnknown
          record.evidence = "the device named an invalid field, and the " &
            "pointer evidence it supplied is unusable: " & pointer.refusal &
            " (" & senseText(sense) & ")"
        elif not pointer.present:
          record.support = csUnknown
          record.evidence = "the device rejected a field of the command " &
            "without a valid field pointer, and an invalid field in the CDB " &
            "is not evidence that the page is unsupported (" &
            senseText(sense) & ")"
        elif not pointer.commandField:
          record.support = csUnknown
          record.evidence = "the device named byte " & $pointer.fieldPointer &
            " of the parameter data, which is not a field of the CDB (" &
            senseText(sense) & "); no page support is established by it"
        elif pointer.cdbByte == LogSenseSubpageField:
          # CDB byte 3 is the subpage code and nothing else.
          record.support = csObservedUnsupported
          record.fieldRejected = "subpage code"
          record.evidence = "the device rejected the subpage code field of " &
            "this request, which is CDB byte " & $pointer.cdbByte & " (" &
            senseText(sense) & ")"
        elif pointer.cdbByte == LogSensePageField and pointer.cdbBit >= 0 and
             pointer.cdbBit <= 5:
          # CDB byte 2 carries the page control in bits 7-6 and the page
          # code in bits 5-0, so only a pointer into the low six bits names
          # the page code.
          record.support = csObservedUnsupported
          record.fieldRejected = "page code"
          record.evidence = "the device rejected bit " & $pointer.cdbBit &
            " of CDB byte 2, which lies in the page code field (" &
            senseText(sense) & ")"
        elif pointer.cdbByte == LogSensePageField and pointer.cdbBit >= 6:
          record.support = csUnknown
          record.evidence = "the device rejected bit " & $pointer.cdbBit &
            " of CDB byte 2, which is part of the page control field rather " &
            "than the page code (" & senseText(sense) & "); no page support " &
            "is established by it"
        elif pointer.cdbByte == LogSensePageField:
          record.support = csUnknown
          record.evidence = "the device named CDB byte 2 without a bit " &
            "pointer; the byte carries both the page control field and the " &
            "page code, so the rejection does not say which of them it " &
            "refused (" & senseText(sense) & ")"
        else:
          record.support = csUnknown
          record.evidence = "the device rejected CDB byte " &
            $pointer.fieldPointer & ", which is neither the page nor the " &
            "subpage field of this request (" & senseText(sense) & "); no " &
            "page support is established by it"
    elif senseClass == sclInvalidField:
      # ILLEGAL REQUEST / INVALID FIELD IN PARAMETER LIST, and the other
      # field codes: the request carried something the device would not
      # accept, but the sense does not establish which field, so it is
      # retained as indeterminate rather than as a page rejection.
      record.support = csUnknown
      record.evidence = "the device rejected a field of the request without " &
        "naming the page: " & senseText(sense)
    else:
      record.support = csUnknown
      record.evidence = "the device refused the command without " &
        "page-specific evidence: " & senseText(sense)
  of sooCompleted:
    if not succeeded(response):
      record.support = csUnknown
      record.outcome = doMalformed
      record.detail = "the transfer did not carry a usable length"
      return
    if isEnumeration(page):
      # A supported-pages payload is a run of page codes, not a parameter
      # list. It is dispatched to its own grammar immediately after the
      # transport validation above, and it is never handed to the generic
      # log-parameter parser.
      let advertisement = decodeSupportedPages(response.data,
                                               page.subpageCode == 0xff)
      record.advertisement = advertisement
      record.outcome = advertisement.outcome
      case advertisement.outcome
      of doObserved, doTruncated:
        record.support = csObservedSupported
      else:
        record.support = csUnknown
      if advertisement.detail.len > 0:
        record.detail = advertisement.detail
      return
    let parsed = parseLogPage(response.data, page.pageCode, page.subpageCode)
    if parsed.truncated:
      record.support = csObservedSupported
      record.outcome = doTruncated
    elif not parsed.complete:
      record.support = csUnknown
      record.outcome = doMalformed
    else:
      record.support = csObservedSupported
      record.outcome = doObserved
    if parsed.problem.len > 0:
      record.detail = parsed.problem

proc cdbHex*(built: BuiltCommand): string =
  ## The exact command bytes of a validated command, as lowercase hex.
  const digits = "0123456789abcdef"
  result = ""
  let cdb = built.cdbBytes
  for i in 0 ..< built.commandLength:
    result.add digits[int(cdb[i] shr 4)]
    result.add digits[int(cdb[i] and 0x0f)]

proc probeCommand*(send: DiagnosticTransport, command: DiagnosticCommand,
                   timestamp: string):
    tuple[record: CapabilityRecord, raw: seq[byte]] =
  ## Ask one **planned** command and preserve everything the answer
  ## established.
  ##
  ## The command is the planned command itself, not a reconstruction of it:
  ## the exact CDB that was validated for the plan is the exact CDB that is
  ## issued, so the roster the operation planned and the roster it executed
  ## cannot drift apart.
  ##
  ## The raw response is bounded: when it exceeds the evidence ceiling the
  ## record says so, and the preserved bytes are a prefix rather than a
  ## silently shortened page.
  let page = PageIdentity(pageCode: command.pageCode,
                          subpageCode: command.subpageCode)
  var record = CapabilityRecord(page: page, command: commandText(command),
                                support: csUnknown, outcome: doNotAttempted,
                                decoder: DecoderIdentity, timestamp: timestamp,
                                timeoutMs: command.timeoutMs)
  let built = buildDiagnostic(command)
  if not built.ok:
    record.outcome = doNotAttempted
    record.detail = built.refusal
    return (record, newSeq[byte](0))
  record.cdb = cdbHex(built.command)
  let response = send(built.command, commandText(command))
  classifyProbe(response, page, record)
  var raw = response.data
  if raw.len > MaxDiagnosticEvidenceBytes:
    raw.setLen(MaxDiagnosticEvidenceBytes)
    record.detail = "the raw response was truncated at the evidence ceiling"
  record.rawBytes = raw.len
  record.evidenceRef = "scsi:" & record.command & ":" & $record.rawBytes & "B"
  (record, raw)

proc probePage*(send: DiagnosticTransport, page: PageIdentity,
                timestamp: string, allocationLength = 1024,
                timeoutMs = 10000):
    tuple[record: CapabilityRecord, raw: seq[byte]] =
  ## Ask one page and preserve everything the answer established.
  ##
  ## This is the ad-hoc form of a probe, used where a page is examined on
  ## its own. A diagnostic operation does not use it: the operation probes
  ## the commands of its plan, through `probeCommand`.
  let command = DiagnosticCommand(kind: dckLogSense, pageCode: page.pageCode,
                                  subpageCode: page.subpageCode,
                                  allocationLength: allocationLength,
                                  timeoutMs: timeoutMs)
  probeCommand(send, command, timestamp)


