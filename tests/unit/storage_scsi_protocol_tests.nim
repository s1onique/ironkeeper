## Golden-byte witnesses of the SCSI diagnostic protocol boundary.
##
## ## Provenance of every expectation
##
## The expected bytes and values in this file are derived from independent
## references recorded, with their revisions, in
## `.factory/evidence/ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-CAPABILITIES-01/02-protocol-oracle.md`:
##
##   * smartmontools `scsicmds.cpp` / `scsiprint.cpp`, revision
##     `9f83095a631ff71df44f8065c7a4a00134d3d404`;
##   * sg3_utils `src/sg_logs.c` / `lib/sg_cmds_extra.c`, revision
##     `516129c21d8aa574e3075e908477ca8f5db0fd98`;
##   * Linux `drivers/scsi/constants.c`, revision
##     `e1a93c1918306748a44cba93fdb3acc0cbfc2c68`;
##   * the SPC-4 / SBC-3 field maps those implement.
##
## A golden byte is written out by hand from the recorded layout. It is never
## produced by calling the builder under test, because a witness that asks the
## implementation what it would build proves only that the implementation
## agrees with itself.

import std/[json, strutils]

import testkit

from ironkeeper/storage/scsicdb import DiagnosticCommand, dckLogSense,
  buildDiagnostic, BuiltCommand, cdbBytes, commandLength, validateCdb
from ironkeeper/storage/scsitransport import interpretSense, classifySense,
  refusesCommand, resolveTransfer, sfFixed, sfDescriptor, sfUnrecognised,
  sclInvalidField, sclMediumError, sclUnitAttention, sclNotReady,
  sooCompleted, sooDeviceRejected, sooTransportFailed, sooTimedOut,
  ScsiResponse, ScsiStatusGood, HostStatusOk, DriverStatusOk
from ironkeeper/storage/types import DeviceRecord, osUnavailable, osObserved
from ironkeeper/storage/diagreport import runDiagnosticComposition,
  evidenceRefOf, toJson
from ironkeeper/service/diagnostic_plan import planQuestions
from ironkeeper/storage/scsicapability import decodeSupportedPages, advertises,
  PageIdentity, candidatePages, doObserved, doTruncated, doMalformed,
  doUnavailable, fieldPointerOf, classifyProbe, CapabilityRecord,
  CapabilitySupport, csUnknown, csObservedUnsupported
from ironkeeper/storage/scsilog import parseLogPage
from ironkeeper/storage/scsidefects import decodePendingDefects,
  decodeBackgroundScan
from ironkeeper/storage/scsiltl import decodeTemperature, decodeErrorCounters,
  decodeSelfTestHistory

proc bytesOf(hex: string): seq[byte] =
  ## The bytes of an independently written golden hex literal.
  result = @[]
  var i = 0
  while i + 1 < hex.len:
    result.add byte(parseHexInt(hex[i .. i + 1]))
    i += 2

proc hexOf(data: openArray[byte]): string =
  ## The lowercase hexadecimal text of a byte run.
  result = ""
  for b in data:
    result.add int(b).toHex(2)

proc cdbText(built: BuiltCommand): string =
  ## The exact command bytes, as they would reach the ioctl.
  ##
  ## A refused question has no command bytes, and the witness says so instead
  ## of reading past the end of the buffer: the point of the comparison is
  ## that the layout is right, and a refusal is the loudest possible way for
  ## it to be wrong.
  if built.commandLength == 0:
    return "<refused: no command bytes>"
  result = ""
  let cdb = built.cdbBytes
  for i in 0 ..< built.commandLength:
    result.add int(cdb[i]).toHex(2).toLowerAscii

proc logSense(page, subpage, allocation: int): BuiltCommand =
  ## The command of one LOG SENSE question.
  ##
  ## A question the builder refuses is returned as it is, so that the golden
  ## comparison reports a refusal instead of aborting the suite.
  let verdict = buildDiagnostic(DiagnosticCommand(kind: dckLogSense,
    pageCode: page, subpageCode: subpage, allocationLength: allocation,
    timeoutMs: 10000))
  verdict.command

proc cdbWitnesses(t: TestSuite) =
  ## F01: the standard ten-byte LOG SENSE layout.
  ##
  ## Every expected CDB below is the hand-computed byte string of the layout
  ## recorded as R1 of the protocol oracle: opcode, SP clear, page control 1
  ## in the two high bits of byte 2, subpage in byte 3, a zero parameter
  ## pointer in bytes 4-5, a reserved zero byte 6, the allocation length in
  ## bytes 7-8 and a zero control byte.
  let ordinary = logSense(0x00, 0x00, 252)
  t.checkEq("the ordinary enumeration CDB is exactly ten bytes",
            commandLength(ordinary), 10)
  t.checkEq("the ordinary enumeration CDB carries the golden bytes",
            cdbText(ordinary), "4d00400000000000fc00")
  t.checkEq("SP is clear for the ordinary enumeration", int(cdbBytes(ordinary)[1]), 0)

  let subpages = logSense(0x00, 0xff, 1020)
  t.checkEq("the subpage enumeration CDB is exactly ten bytes",
            commandLength(subpages), 10)
  t.checkEq("the subpage enumeration CDB carries the golden bytes",
            cdbText(subpages), "4d0040ff00000003fc00")
  t.checkEq("SP stays clear for a subpage request", int(cdbBytes(subpages)[1]), 0)

  let pending = logSense(0x15, 0x01, 1024)
  t.checkEq("the pending defects CDB is exactly ten bytes",
            commandLength(pending), 10)
  t.checkEq("the pending defects CDB carries the golden bytes",
            cdbText(pending), "4d005501000000040000")
  t.checkEq("SP stays clear for the pending defects subpage",
            int(cdbBytes(pending)[1]), 0)

  let scan = logSense(0x15, 0x00, 1024)
  t.checkEq("the background scan CDB is exactly ten bytes", commandLength(scan), 10)
  t.checkEq("the background scan CDB carries the golden bytes",
            cdbText(scan), "4d005500000000040000")
  t.checkEq("SP is clear for the background scan", int(cdbBytes(scan)[1]), 0)

  # The allocation length sits in bytes 7-8. A page that needs a different
  # allocation must move that field and nothing else.
  let wide = logSense(0x03, 0x00, 0x1234)
  t.checkEq("a wide allocation is written at bytes 7-8", cdbText(wide),
            "4d0043000000001234" & "00")

proc senseWitnesses(t: TestSuite) =
  ## F03: fixed-format and descriptor-format sense decoding.
  ##
  ## The golden buffers are the byte maps recorded as R4 of the protocol
  ## oracle. The descriptor layout in particular puts the additional sense
  ## code and qualifier at bytes 2 and 3.
  let fixed = bytesOf("700005000000000a" & "00000000" & "24" & "00" &
                      "00" & "000000")
  let fixedSense = interpretSense(fixed)
  t.checkEq("a response code of 0x70 is fixed format", fixedSense.format,
            sfFixed)
  t.checkEq("the fixed format sense key is byte 2", fixedSense.senseKey, 5)
  t.checkEq("the fixed format ASC is byte 12", fixedSense.asc, 0x24)
  t.checkEq("the fixed format ASCQ is byte 13", fixedSense.ascq, 0x00)

  let deferredFixed = interpretSense(bytesOf("710005000000000a" &
                                             "00000000" & "24" & "00" &
                                             "00" & "000000"))
  t.checkEq("a response code of 0x71 is fixed format", deferredFixed.format,
            sfFixed)
  t.checkEq("the deferred fixed sense key is byte 2", deferredFixed.senseKey, 5)

  let descriptor = bytesOf("72052400" & "0000" & "000a" & "00" &
                           "00000000000000000000")
  let descriptorSense = interpretSense(descriptor)
  t.checkEq("a response code of 0x72 is descriptor format",
            descriptorSense.format, sfDescriptor)
  t.checkEq("the descriptor sense key is byte 1", descriptorSense.senseKey, 5)
  t.checkEq("the descriptor ASC is byte 2", descriptorSense.asc, 0x24)
  t.checkEq("the descriptor ASCQ is byte 3", descriptorSense.ascq, 0x00)

  let deferredDescriptor = interpretSense(bytesOf("73052400" & "0000" &
                                                  "000a" & "00" &
                                                  "00000000000000000000"))
  t.checkEq("a response code of 0x73 is descriptor format",
            deferredDescriptor.format, sfDescriptor)
  t.checkEq("the deferred descriptor ASC is byte 2", deferredDescriptor.asc,
            0x24)

  let unknown = interpretSense(bytesOf("7f0005"))
  t.checkEq("an undefined response code is not decoded as fixed format",
            unknown.format, sfUnrecognised)
  t.checkEq("an unrecognised response claims no sense key",
            unknown.senseKey, -1)

  t.checkEq("an ILLEGAL REQUEST that names a CDB field is its own class",
            classifySense(descriptorSense), sclInvalidField)
  let medium = interpretSense(bytesOf("700003000000000a" & "00000000" & "11" &
                                      "00" & "00" & "0000"))
  t.checkEq("a medium error is not a command-specific refusal",
            classifySense(medium), sclMediumError)
  let unitAttention = interpretSense(bytesOf("700006000000000a" & "00000000" &
                                             "29" & "00" & "00" & "0000"))
  t.checkEq("a unit attention is its own class",
            classifySense(unitAttention), sclUnitAttention)
  let notReady = interpretSense(bytesOf("700002000000000a" & "00000000" & "3a" &
                                        "00" & "00" & "0000"))
  t.checkEq("a not-ready condition is its own class",
            classifySense(notReady), sclNotReady)

  # Bit 7 of the response code is reserved and does not change the format.
  let masked = interpretSense(bytesOf("f00005000000000a" & "00000000" &
                                      "24" & "00" & "00" & "000000"))
  t.checkEq("the reserved response-code bit does not change the format",
            masked.format, sfFixed)
  t.checkEq("a masked fixed response still carries its sense key",
            masked.senseKey, 5)

  # A response that declares fewer additional bytes than the additional
  # sense code occupies leaves the code unobserved instead of reading
  # padding.
  let shortSense = interpretSense(bytesOf("7000050000000002" & "0000"))
  t.checkEq("a short declared sense length leaves the ASC unobserved",
            shortSense.asc, -1)
  t.checkEq("a short declared sense length leaves the ASCQ unobserved",
            shortSense.ascq, -1)
  t.checkEq("the declared additional sense length is preserved",
            shortSense.additionalSenseLength, 2)

  # Only an unambiguous refusal of the command itself may establish an
  # unsupported capability. An invalid field, a deferred sense and a medium
  # error each say something else.
  t.check("an invalid operation code is an unambiguous command refusal",
          refusesCommand(interpretSense(bytesOf("700005000000000a" &
            "00000000" & "20" & "00" & "00" & "000000"))))
  t.check("an invalid field is ambiguous and justifies no unsupported page",
          not refusesCommand(descriptorSense))
  t.check("a deferred refusal is not evidence about this command",
          not refusesCommand(interpretSense(bytesOf("710005000000000a" &
            "00000000" & "20" & "00" & "00" & "000000"))))
  t.check("a medium error is not a command refusal",
          not refusesCommand(medium))
  t.check("a unit attention is not a command refusal",
          not refusesCommand(unitAttention))

proc advertisementWitnesses(t: TestSuite) =
  ## F05: the supported log pages payload is not a parameter list.
  let ordinary = decodeSupportedPages(
    bytesOf("00000006" & "00" & "03" & "05" & "0d" & "15" & "18"), false)
  t.checkEq("an ordinary advertisement is observed", ordinary.outcome,
            doObserved)
  t.check("an ordinary advertisement is honoured", ordinary.honoured)
  t.checkEq("the ordinary advertisement carries six page codes",
            ordinary.pairs.len, 6)
  t.check("the ordinary advertisement names page 0x15",
          advertises(ordinary, PageIdentity(pageCode: 0x15, subpageCode: 0x00)))
  t.check("the ordinary advertisement does not name page 0x10",
          not advertises(ordinary, PageIdentity(pageCode: 0x10,
                                                subpageCode: 0x00)))

  let subpages = decodeSupportedPages(
    bytesOf("40ff0006" & "0d00" & "1500" & "1501"), true)
  t.checkEq("a subpage advertisement is observed", subpages.outcome,
            doObserved)
  t.check("a subpage advertisement is honoured", subpages.honoured)
  t.check("a subpage advertisement carries its SPF", subpages.spf)
  t.checkEq("the subpage advertisement carries three pairs",
            subpages.pairs.len, 3)
  t.check("the subpage advertisement names 0x15/0x01",
          advertises(subpages, PageIdentity(pageCode: 0x15,
                                            subpageCode: 0x01)))
  t.check("the subpage advertisement does not name 0x15/0x02",
          not advertises(subpages, PageIdentity(pageCode: 0x15,
                                                subpageCode: 0x02)))

  # A device that answers the subpage request with the ordinary header did
  # not honour it. Its payload is a run of one-byte page codes, so reading it
  # as pairs would invent a page/subpage combination the device never named.
  let unhonoured = decodeSupportedPages(bytesOf("00000002" & "0d00"), true)
  t.check("an ordinary answer to a subpage request is not honoured",
          not unhonoured.honoured)
  t.checkEq("an unhonoured subpage enumeration invents no pairs",
            unhonoured.pairs.len, 0)

  let truncated = decodeSupportedPages(bytesOf("40ff0008" & "0d00" & "1500"),
                                       true)
  t.checkEq("an over-declared enumeration is truncated", truncated.outcome,
            doTruncated)
  t.checkEq("a truncated enumeration keeps the pairs it carried",
            truncated.pairs.len, 2)
  t.check("a truncated enumeration is never complete", not truncated.complete)

  # AC04: the subpage-format bit and the pair boundary are part of the
  # grammar, not decoration. An advertisement that claims the subpage form
  # but does not carry it, and one whose declared payload cannot be a whole
  # number of pairs, are rejected instead of being read as an enumeration.
  let wrongSpf = decodeSupportedPages(bytesOf("00ff0004" & "0d00" & "1500"),
                                      true)
  t.checkEq("a subpage answer without SPF is malformed", wrongSpf.outcome,
            doMalformed)
  t.check("a subpage answer without SPF is not honoured", not wrongSpf.honoured)
  t.checkEq("a subpage answer without SPF invents no pairs",
            wrongSpf.pairs.len, 0)

  let spfOnOrdinary = decodeSupportedPages(bytesOf("40000002" & "0d0f"),
                                           false)
  t.checkEq("SPF set in an ordinary answer is malformed",
            spfOnOrdinary.outcome, doMalformed)
  t.checkEq("an ordinary answer with SPF invents no pairs",
            spfOnOrdinary.pairs.len, 0)

  let oddLength = decodeSupportedPages(bytesOf("40ff0003" & "0d00" & "15"),
                                       true)
  t.checkEq("an odd-length complete subpage advertisement is malformed",
            oddLength.outcome, doMalformed)
  t.checkEq("an odd-length subpage advertisement invents no pair",
            oddLength.pairs.len, 0)

  let foreign = decodeSupportedPages(bytesOf("15000002" & "0d00"), true)
  t.checkEq("an answer about another page is malformed", foreign.outcome,
            doMalformed)
  t.checkEq("a malformed enumeration invents no pairs", foreign.pairs.len, 0)

proc pendingDefectWitnesses(t: TestSuite) =
  ## F04/F08: the pending defect count is read from its own parameter.
  ##
  ## The golden pages follow the log-parameter grammar of the protocol
  ## oracle: a four-byte header (page, subpage, page length), then parameters
  ## of a two-byte code, a control byte, a one-byte length and the data.
  let empty = decodePendingDefects(parseLogPage(
    bytesOf("5501" & "0008" & "0000" & "0004" & "00000000"), 0x15, 0x01))
  t.checkEq("an observed empty count is observed", empty.outcome, doObserved)
  t.check("the empty count is an observed count", empty.countObserved)
  t.checkEq("an observed zero stays zero", empty.count, "0")
  t.checkEq("an empty record list carries no records", empty.records.len, 0)
  t.checkEq("the empty list agrees with the count", empty.agreement,
            "consistent")

  let two = decodePendingDefects(parseLogPage(
    bytesOf("5501" & "0028" &
            "0000" & "0004" & "00000002" &
            "0001" & "000c" & "00000064" & "0000000000001234" &
            "0002" & "000c" & "000000c8" & "000000000000abcd"), 0x15, 0x01))
  t.checkEq("a positive count is observed", two.outcome, doObserved)
  t.checkEq("the positive count is exact", two.count, "2")
  t.checkEq("both records are decoded", two.records.len, 2)
  t.checkEq("the first record keeps its exact LBA", two.records[0].lba, "4660")
  t.checkEq("the second record keeps its exact LBA", two.records[1].lba,
            "43981")
  t.checkEq("the first record keeps its power-on hours",
            two.records[0].accumulatedPowerOnHours, "100")
  t.checkEq("the records agree with the count", two.agreement, "consistent")

  # The count is its own quantity: a truncated record list keeps the count
  # that was parsed and reports the list as incomplete.
  let shortList = decodePendingDefects(parseLogPage(
    bytesOf("5501" & "0028" &
            "0000" & "0004" & "00000005" &
            "0001" & "000c" & "00000064" & "0000000000001234"), 0x15, 0x01))
  t.checkEq("a truncated page is reported as truncated", shortList.outcome,
            doTruncated)
  t.check("a truncated list keeps the count it parsed", shortList.countObserved)
  t.checkEq("a truncated list does not replace the count", shortList.count, "5")
  t.check("a truncated list is not complete", not shortList.recordsComplete)
  t.checkEq("a truncated list claims no agreement", shortList.agreement,
            "unknown")

  # An absent count parameter is not a zero and not an empty observation.
  let absent = decodePendingDefects(parseLogPage(
    bytesOf("5501" & "0000"), 0x15, 0x01))
  t.check("an absent count is not observed", not absent.countObserved)
  t.checkEq("an absent count is not a zero", absent.count, "")
  t.checkEq("an absent count is unavailable", absent.outcome, doUnavailable)

  # A record parameter that runs past the page is malformed, and the count
  # that was already parsed survives.
  let malformed = decodePendingDefects(parseLogPage(
    bytesOf("5501" & "0010" &
            "0000" & "0004" & "00000007" &
            "0001" & "000c" & "00000064"), 0x15, 0x01))
  t.checkEq("a malformed record is malformed", malformed.outcome, doMalformed)
  t.checkEq("a malformed page keeps the count it parsed", malformed.count, "7")
  t.check("a malformed page is not a complete list",
          not malformed.recordsComplete)

# The background scan page of the protocol oracle (R3): minutes 4100, status
# 0, five scans, no progress, four medium scans; one event that was
# successfully reassigned and one that was reassigned by an application with
# no valid data.
const ScanBody = "1500" & "0040" &
  "0000" & "000c" & "00001004" & "00" & "00" & "0005" & "0000" & "0004" &
  "0001" & "0014" & "00001004" & "23" & "11" & "00" & "0000000000" &
    "0000000012345678" &
  "0002" & "0014" & "00001004" & "73" & "11" & "00" & "0000000000" &
    "00000000deadbeef"

proc backgroundScanWitnesses(t: TestSuite) =
  ## F04: the background scan status and its events, at the SBC offsets.
  let scan = decodeBackgroundScan(parseLogPage(bytesOf(ScanBody), 0x15, 0x00))
  t.checkEq("the background scan page is observed", scan.outcome, doObserved)
  t.check("the background scan status is present", scan.statusPresent)
  t.checkEq("the accumulated power-on minutes are exact",
            scan.accumulatedPowerOnMinutes, "4100")
  t.checkEq("the derived power-on hours are kept beside the minutes",
            scan.accumulatedPowerOnHours, "68")
  t.checkEq("the number of scans performed is exact", scan.scansPerformed, "5")
  t.checkEq("the number of medium scans performed is exact",
            scan.mediumScansPerformed, "4")
  t.checkEq("the page carries two events", scan.events.len, 2)
  t.check("the event list of a complete page is complete", scan.eventsComplete)

  let recovered = scan.events[0]
  t.checkEq("the event keeps its exact LBA", recovered.lba, "305419896")
  t.checkEq("the event sense key is the low nibble of data byte 4",
            recovered.senseKey, 3)
  t.checkEq("the event ASC is data byte 5", recovered.asc, 0x11)
  t.checkEq("the event ASCQ is data byte 6", recovered.ascq, 0x00)
  t.checkEq("the reassignment status is the high nibble of data byte 4",
            recovered.reassignValue, 2)
  t.checkEq("the reassignment status is named from the defined value set",
            recovered.reassignStatus, "successfully_reassigned")
  t.check("a successfully reassigned event is recovered", recovered.recovered)
  t.check("a recovered event is not unresolved", not recovered.unresolved)

  let unrecoveredData = scan.events[1]
  t.checkEq("the second event keeps its exact LBA", unrecoveredData.lba,
            "3735928559")
  t.checkEq("the second reassignment status is read the same way",
            unrecoveredData.reassignValue, 7)
  t.checkEq("the second reassignment status is named from the value set",
            unrecoveredData.reassignStatus, "reassigned_by_app_no_valid_data")
  t.check("a reassignment without valid data is not recovered",
          not unrecoveredData.recovered)
  t.check("an adverse medium event stays unresolved",
          unrecoveredData.unresolved)

# A status parameter of nine bytes is shorter than the twelve the layout
# requires, and an event of nineteen bytes is shorter than the twenty that
# carry the LBA.
const ShortScanBody = "1500" & "0020" &
  "0000" & "0009" & "00001004" & "00" & "00" & "0005" & "0000" &
  "0001" & "0013" & "00001004" & "23" & "11" & "00" & "00000000" &
    "000000001234567"

proc backgroundScanNegativeWitnesses(t: TestSuite) =
  ## F04: a short parameter is not silently decoded from its prefix.
  let scan = decodeBackgroundScan(parseLogPage(bytesOf(ShortScanBody),
                                               0x15, 0x00))
  t.check("a short status parameter is not an observed status",
          not scan.statusPresent)
  t.check("a short event is not silently completed", not scan.eventsComplete)
  t.checkEq("a short event page is malformed", scan.outcome, doMalformed)

proc temperatureWitnesses(t: TestSuite) =
  ## F06: the temperature is data byte 1 of a two-byte parameter.
  let warm = decodeTemperature(parseLogPage(
    bytesOf("0d00" & "0006" & "0000" & "0002" & "0023"), 0x0d, 0x00))
  t.checkEq("a temperature page is observed", warm.outcome, doObserved)
  t.check("the current temperature is observed", warm.current.present)
  t.checkEq("the current temperature is data byte 1", warm.current.value, "35")
  t.checkEq("the current temperature keeps its unit", warm.current.unit,
            "celsius")

  let unavailable = decodeTemperature(parseLogPage(
    bytesOf("0d00" & "0006" & "0000" & "0002" & "00ff"), 0x0d, 0x00))
  t.check("the unavailable sentinel is not an observed temperature",
          not unavailable.current.present)
  t.checkEq("the unavailable sentinel never becomes a value",
            unavailable.current.value, "")

  let absent = decodeTemperature(parseLogPage(
    bytesOf("0d00" & "0000"), 0x0d, 0x00))
  t.checkEq("a page without a temperature parameter is unavailable",
            absent.outcome, doUnavailable)
  t.check("an absent temperature is not an observed zero",
          not absent.current.present)

proc counterWitnesses(t: TestSuite) =
  ## F07: the error counters are unsigned and length aware.
  ##
  ## The golden page carries a two-byte total, a four-byte total that fills
  ## its field and an eight-byte total beyond 2^32.
  let counters = decodeErrorCounters(parseLogPage(
    bytesOf("0300" & "001a" &
            "0000" & "0002" & "012c" &
            "0003" & "0004" & "ffffffff" &
            "0005" & "0008" & "0000000100000000"), 0x03, 0x00), "read")
  t.checkEq("the read error counter page is observed", counters.outcome,
            doObserved)
  t.check("a two-byte counter is observed", counters.correctedWithoutDelay.present)
  t.checkEq("a two-byte counter keeps its exact value",
            counters.correctedWithoutDelay.value, "300")
  t.check("a four-byte counter is observed",
          counters.totalErrorsCorrected.present)
  t.checkEq("a full four-byte counter is unsigned, never negative",
            counters.totalErrorsCorrected.value, "4294967295")
  t.check("the eight-byte counter is observed",
          counters.totalBytesProcessed.present)
  t.checkEq("an eight-byte counter keeps every byte",
            counters.totalBytesProcessed.value, "4294967296")

proc transferWitnesses(t: TestSuite) =
  ## F03: a transfer that did not resolve establishes no length and preserves
  ## no response bytes.
  ##
  ## This is the rule that keeps a zero-filled transfer buffer from being
  ## published as a response the device never sent, and it is also why a
  ## timeout is not evidence that the kernel terminated the command.
  let failed = resolveTransfer(false, sooTransportFailed, 1024, 0)
  t.checkEq("an ioctl failure establishes no length", failed.available, -1)
  t.check("an ioctl failure preserves no response bytes", not failed.keep)

  let timedOut = resolveTransfer(true, sooTimedOut, 1024, 0)
  t.checkEq("a timeout establishes no length", timedOut.available, -1)
  t.check("a timeout preserves no response bytes", not timedOut.keep)

  let broken = resolveTransfer(true, sooTransportFailed, 1024, 1024)
  t.checkEq("a transport failure establishes no length", broken.available, -1)
  t.check("a transport failure preserves no response bytes", not broken.keep)

  let completed = resolveTransfer(true, sooCompleted, 1024, 80)
  t.checkEq("a completed transfer reports the residual length",
            completed.available, 944)
  t.check("a completed transfer preserves its bytes", completed.keep)

  let rejected = resolveTransfer(true, sooDeviceRejected, 1024, 0)
  t.checkEq("a device rejection keeps its reported length",
            rejected.available, 1024)

  let overshot = resolveTransfer(true, sooCompleted, 1024, 2048)
  t.checkEq("a residual beyond the transfer establishes no length",
            overshot.available, -1)
  t.check("a residual beyond the transfer preserves no bytes", not overshot.keep)

proc selfTestEntry(code, codeByte, segment, poh: int, lba: string,
                   senseKey, asc, ascq: int): string =
  ## One twenty-byte self-test parameter, written from its fields.
  result = int(code shr 8).toHex(2) & int(code and 0xff).toHex(2) & "00" &
    "10" & int(codeByte).toHex(2) & int(segment).toHex(2) &
    int(poh shr 8).toHex(2) & int(poh and 0xff).toHex(2) & lba &
    int(senseKey).toHex(2) & int(asc).toHex(2) & int(ascq).toHex(2) & "00"

proc selfTestPage(entries: seq[string]): seq[byte] =
  ## A full self-test results page: header, the given entries, then **unused
  ## parameters** up to the declared four hundred bytes.
  ##
  ## An unused slot is not padding. The device allocates twenty slots, and an
  ## empty one carries a valid parameter code and control header with an
  ## all-zero sixteen-byte payload. A page that is merely zero-filled after its
  ## entries is not a slot list at all, so this helper emits real slots: the
  ## witnesses below can then tell an unused slot from a padded tail, which is
  ## exactly the distinction the corrected decoder draws.
  result = bytesOf("1000" & "0190")
  for entry in entries:
    result.add bytesOf(entry)
  var code = 1 + entries.len
  while result.len + 20 <= 404:
    var slot = int(code shr 8).toHex(2) & int(code and 0xff).toHex(2) & "00" &
      "10"
    for _ in 0 ..< 16:
      slot.add "00"
    result.add bytesOf(slot)
    inc code

proc selfTestWitnesses(t: TestSuite) =
  ## F11: the self-test results page is a parameter list of twenty entries.
  let empty = decodeSelfTestHistory(selfTestPage(@[]))
  t.checkEq("an empty self-test history is observed", empty.outcome, doObserved)
  t.checkEq("an empty history carries no entries", empty.entries.len, 0)
  t.check("an empty history is complete", empty.complete)

  let one = decodeSelfTestHistory(selfTestPage(@[
    selfTestEntry(0x0001, 0x25, 0x02, 0x0100, "ffffffffffffffff", 3, 0x11,
                  0x00)]))
  t.checkEq("a recorded test is observed", one.outcome, doObserved)
  t.checkEq("the entry keeps its parameter code", one.entries[0].index, 1)
  t.checkEq("the test code is the high bits of the status byte",
            one.entries[0].testCode, 1)
  t.checkEq("the result code is the low bits of the status byte",
            one.entries[0].resultCode, 5)
  t.checkEq("the failed segment is decoded", one.entries[0].failedSegment, 2)
  t.checkEq("the accumulated power-on hours are decoded",
            one.entries[0].powerOnHours, "256")
  t.checkEq("the all-ones failing LBA is not an address",
            one.entries[0].lbaFirstFailure, "")
  t.checkEq("the sense key of a failed test is decoded",
            one.entries[0].senseKey, 3)
  t.checkEq("the ASC of a failed test is decoded", one.entries[0].asc, 0x11)
  t.check("a one-entry history is complete", one.complete)

  var full = ""
  for i in 0 ..< 20:
    full.add selfTestEntry(0x0001 + i, 0x00, 0, 100 + i,
                           "00000000000000ff", 0, 0, 0)
  let complete = decodeSelfTestHistory(bytesOf("1000" & "0190") &
                                       bytesOf(full))
  t.checkEq("a full history is observed", complete.outcome, doObserved)
  t.checkEq("a full history carries twenty entries", complete.entries.len, 20)
  t.check("a full history is complete", complete.complete)
  t.checkEq("an entry keeps its exact failing LBA",
            complete.entries[0].lbaFirstFailure, "255")

  let inProgress = decodeSelfTestHistory(selfTestPage(@[
    selfTestEntry(0x0001, 0x0f, 0, 10, "ffffffffffffffff", 0, 0, 0)]))
  t.check("a self-test in progress is read as in progress",
          inProgress.entries[0].inProgress)

  let truncated = decodeSelfTestHistory(bytesOf("1000" & "0190") &
    bytesOf(selfTestEntry(0x0001, 0x00, 0, 1, "ffffffffffffffff", 0, 0, 0)))
  t.checkEq("a truncated history is truncated", truncated.outcome, doTruncated)
  t.check("a truncated history is not complete", not truncated.complete)

  let shortEntry = decodeSelfTestHistory(selfTestPage(@[
    "0001000c" & "000000000000000000000000"]))
  t.checkEq("a parameter of the wrong length is malformed",
            shortEntry.outcome, doMalformed)
  t.check("a malformed history is not complete", not shortEntry.complete)

  let foreign = decodeSelfTestHistory(bytesOf("0d00" & "0190") &
                                      newSeq[byte](400))
  t.checkEq("an answer about another page is malformed", foreign.outcome,
            doMalformed)

proc bodyResponse(body: string, requested: int): ScsiResponse =
  ## A completed transfer of one golden response body.
  let data = bytesOf(body)
  ScsiResponse(outcome: sooCompleted, ioctlOk: true,
               scsiStatus: ScsiStatusGood, hostStatus: HostStatusOk,
               driverStatus: DriverStatusOk, residual: requested - data.len,
               requestedLength: requested, availableLength: data.len,
               data: data)

proc rejectedResponse(asc: int): ScsiResponse =
  ## A device rejection with an ILLEGAL REQUEST and the given ASC.
  let sense = interpretSense(bytesOf("700005000000000a" & "00000000" &
                                     int(asc).toHex(2) & "00" & "00" &
                                     "000000"))
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
               hostStatus: HostStatusOk, driverStatus: DriverStatusOk,
               residual: 0, requestedLength: 1024, availableLength: -1,
               sense: sense)

proc rejectedPageFieldResponse(cdbByte = 2): ScsiResponse =
  ## A page-level rejection: ILLEGAL REQUEST / INVALID FIELD IN CDB whose
  ## sense-key-specific field pointer names the page code field of the CDB.
  ##
  ## This is what a device that does not implement a page actually answers.
  ## The additional sense code alone would say only that *some* field of the
  ## command was refused, which establishes nothing about the page, so the
  ## fixture states the pointer a real device supplies: SKSV set, C/D set (a
  ## command field), BPV set, and a bit pointer that names page-code bit 3.
  let sense = interpretSense(bytesOf("700005000000000a" & "00000000" &
                                     "24" & "00" & "00" & "cb" & "00" &
                                     int(cdbByte).toHex(2)))
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
               hostStatus: HostStatusOk, driverStatus: DriverStatusOk,
               residual: 0, requestedLength: 1024, availableLength: -1,
               sense: sense)

proc reportWitnesses(t: TestSuite) =
  ## F09/F08/F14: the evidence of a whole operation.
  ##
  ## Every command carries its own identity, its exact validated command,
  ## its transport facts, its digests and the instant it was observed. The
  ## completeness of the operation separates a measurement that was obtained
  ## from a command that was merely answered.
  var tick = 0
  let clock = proc (): string =
    inc tick
    "2026-12-13T00:00:" & align($tick, 2, '0') & "Z"
  let send = proc (built: BuiltCommand, text: string): ScsiResponse =
    # The command text of the production vocabulary is uppercase hex.
    let asked = text.toUpperAscii
    if asked == "LOG SENSE 0X00/0X00":
      # The medium advertises exactly the pages it answers. A page that is
      # neither advertised nor implemented is refused with the page-level
      # field rejection below, which establishes its absence without
      # contradicting the advertisement.
      bodyResponse("00000003" & "00" & "0d" & "15", 252)
    elif asked == "LOG SENSE 0X00/0XFF":
      # The subpage form, answered in the subpage form: SPF set and subpage
      # 0xff. An answer that cleared SPF would be a valid ordinary
      # enumeration and not a subpage enumeration at all.
      bodyResponse("40ff0006" & "0d00" & "1500" & "1501", 1020)
    elif asked == "LOG SENSE 0X15/0X01":
      bodyResponse("5501" & "0008" & "0000" & "0004" & "00000000", 1024)
    elif asked == "LOG SENSE 0X15/0X00":
      bodyResponse(ScanBody, 1024)
    elif asked == "LOG SENSE 0X0D/0X00":
      bodyResponse("0d00" & "0006" & "0000" & "0002" & "0023", 1024)
    else:
      # A page this medium does not implement is refused with ILLEGAL
      # REQUEST / INVALID FIELD IN CDB whose field pointer names the page
      # code field of the request, which is what a device that does not
      # implement the page actually answers. The operation-code rejection
      # (0x20) is exercised separately, because it establishes something
      # different.
      rejectedPageFieldResponse(2)

  let plan = planQuestions()
  var report = runDiagnosticComposition(send, DeviceRecord(), plan,
                                       "2026-12-13T00:00:00Z", clock)

  t.checkEq("every planned command carries evidence",
            report.commandEvidence.len, plan.questions.len)
  t.checkEq("the assessment counts the same plan",
            report.assessment.plannedCommands, plan.questions.len)
  # AC01: the composition returned a finalized document - the caller ran no
  # stage of its own.
  t.check("the composition emitted observations", report.observations.len > 0)
  t.check("the composition assessed the operation",
          report.assessment.completeness.len > 0)
  let first = report.commandEvidence[0]
  t.checkEq("the evidence carries the exact validated command", first.cdb,
            "4d00400000000000fc00")
  t.checkEq("the evidence carries the requested deadline", first.timeoutMs,
            10000)
  t.check("the evidence carries the ioctl result", first.ioctlOk)
  t.checkEq("the evidence carries the SCSI status", first.scsiStatus,
            ScsiStatusGood)
  t.checkEq("the evidence carries the host status", first.hostStatus,
            HostStatusOk)
  t.checkEq("the evidence carries the driver status", first.driverStatus,
            DriverStatusOk)
  t.checkEq("the evidence carries the residual", first.residual, 252 - 7)
  t.checkEq("the evidence carries the received length",
            first.availableLength, 7)
  t.checkEq("the whole-response digest is a SHA-256", first.rawDigest.len, 64)
  t.checkEq("an untruncated response digests to its retained prefix",
            first.retainedDigest, first.rawDigest)
  t.checkNe("the first command carries its own instant", first.timestamp,
            "2026-12-13T00:00:00Z")
  t.checkNe("the second command carries a different instant",
            report.commandEvidence[1].timestamp, first.timestamp)
  t.checkEq("the operation keeps its own instant", report.timestamp,
            "2026-12-13T00:00:00Z")
  t.check("the port inventory states the PHY limitation",
          report.limitations[0].contains("per-PHY counters are"))

  var pending = ""
  var pendingStatus = osUnavailable
  for observation in report.observations:
    if observation.name == "scsi.pending_defect_count":
      pending = observation.value
      pendingStatus = observation.status
  t.checkEq("an observed empty count is published as zero", pending, "0")
  t.checkEq("the pending defect count is observed", pendingStatus, osObserved)
  t.checkEq("an operation whose measurements were all established is " &
            "complete", report.assessment.completeness, "complete")
  t.checkEq("a complete operation names no missing measurement",
            report.assessment.missingMeasurements.len, 0)

  # A measurement refused with a medium error is neither observed nor
  # unsupported: it is missing, and the operation is not complete.
  let sendMissing = proc (built: BuiltCommand, text: string): ScsiResponse =
    if text.toUpperAscii == "LOG SENSE 0X0D/0X00":
      rejectedResponse(0x11)
    else:
      send(built, text)
  var partial = runDiagnosticComposition(sendMissing, DeviceRecord(), plan,
                                        "2026-12-13T00:00:00Z", clock)
  t.checkEq("a missing measurement makes the operation partial",
            partial.assessment.completeness, "partial")
  t.checkEq("the missing measurement is named",
            partial.assessment.missingMeasurements[0], "temperature")
  t.check("an unavailable temperature is not an observed value",
          not partial.temperature.current.present)

  # The evidence survives serialization with its identity and its digests,
  # and the document still carries no media verdict.
  let document = toJson(report)
  t.checkEq("the serialized evidence keeps the exact command",
            document["command_evidence"][0]["cdb"].getStr(),
            "4d00400000000000fc00")
  t.checkEq("the serialized evidence keeps the retained digest",
            document["command_evidence"][0]["retained_sha256"].getStr().len, 64)
  t.checkEq("the serialized document carries no media verdict",
            document["media_verdict"].kind, JNull)
  t.checkEq("the serialized assessment names no missing measurement",
            document["assessment"]["missing_measurements"].len, 0)

proc cdbOf(bytes: varargs[int]): seq[byte] =
  ## A command built field by field from the recorded layout, so that a
  ## missing or extra byte is visible at the call site.
  result = @[]
  for b in bytes:
    result.add byte(b)

proc authorityWitnesses(t: TestSuite) =
  ## F02: the execution boundary refuses a representation that is not one
  ## the diagnostic vocabulary can have produced.
  ##
  ## Every refusal is decided from the command bytes alone, before a transfer
  ## buffer is allocated and before the ioctl is invoked. A data-in transfer
  ## alone is not a non-mutating command: LOG SELECT (`0x4c`) is refused by
  ## its operation code, not by its direction.
  let golden = bytesOf("4d00400000000000fc00")
  t.checkEq("the golden LOG SENSE command is accepted",
            validateCdb(golden, 10, 252, 10000), "")
  t.checkEq("the golden INQUIRY command is accepted",
            validateCdb(cdbOf(0x12, 0x00, 0x00, 0x00, 0xff, 0x00), 6, 255,
                        10000), "")
  t.checkEq("a VPD page of the vocabulary is accepted",
            validateCdb(cdbOf(0x12, 0x01, 0x80, 0x00, 0xfc, 0x00), 6, 252,
                        10000), "")

  t.check("a LOG SENSE with SP set is refused",
          validateCdb(cdbOf(0x4d, 0x01, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("the eight-byte LOG SENSE form is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0xfc),
                      8, 252, 10000).len > 0)
  t.check("an allocation length at bytes 6-7 is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0xfc,
                            0x00, 0x00), 10, 252, 10000).len > 0)
  t.check("a non-cumulative page control is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("a non-zero reserved byte is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x40, 0x00, 0x00, 0x00, 0xff, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("a non-zero parameter pointer is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x40, 0x00, 0x00, 0x01, 0x00, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("a non-zero control byte is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0xfc, 0x01), 10, 252, 10000).len > 0)
  t.check("a LOG SELECT operation code is refused",
          validateCdb(cdbOf(0x4c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("a page pair outside the vocabulary is refused",
          validateCdb(cdbOf(0x4d, 0x00, 0x43, 0x01, 0x00, 0x00, 0x00, 0x00,
                            0xfc, 0x00), 10, 252, 10000).len > 0)
  t.check("a VPD page outside the vocabulary is refused",
          validateCdb(cdbOf(0x12, 0x01, 0x7f, 0x00, 0xfc, 0x00), 6, 252,
                      10000).len > 0)
  t.check("an allocation that disagrees with the transfer is refused",
          validateCdb(golden, 10, 1024, 10000).len > 0)
  t.check("a zero timeout is refused", validateCdb(golden, 10, 252, 0).len > 0)
  t.check("a timeout beyond the ceiling is refused",
          validateCdb(golden, 10, 252, 30001).len > 0)
  t.check("an allocation below a page header is refused",
          validateCdb(golden, 10, 2, 10000).len > 0)

proc rejectedWith(senseHex: string): ScsiResponse =
  ## A device rejection whose CHECK CONDITION carries the golden sense bytes.
  ##
  ## The sense is decoded by the production reader, exactly as an ioctl
  ## result would be, so that the pointer decoder under test sees the same
  ## `SenseData` a device would produce.
  ScsiResponse(outcome: sooDeviceRejected, ioctlOk: true, scsiStatus: 0x02,
               hostStatus: HostStatusOk, driverStatus: DriverStatusOk,
               residual: 0, requestedLength: 1024, availableLength: -1,
               sense: interpretSense(bytesOf(senseHex)))

proc verdict(text: string): tuple[support: CapabilitySupport, field: string,
                                  evidence: string] =
  ## What the production classifier concludes from one golden sense.
  ##
  ## The page is the temperature page of the diagnostic vocabulary, so the
  ## question is exactly the one the product asks: does this rejection say
  ## that *this page* is unsupported?
  var record = CapabilityRecord(page: PageIdentity(pageCode: 0x0d,
                                                   subpageCode: 0x00),
                                support: csUnknown)
  classifyProbe(rejectedWith(text), record.page, record)
  (record.support, record.fieldRejected, record.evidence)

proc fixedSense(flags, pointer: string): string =
  ## A fixed-format ILLEGAL REQUEST / INVALID FIELD IN CDB sense with the
  ## given sense-key-specific flags byte and two field pointer bytes.
  ##
  ## The layout is the one recorded in the protocol oracle: eight header
  ## bytes with an additional sense length of ten (0x0a), four command
  ## specific bytes, ASC 0x24, ASCQ 0x00, FRU 0x00, then the three
  ## sense-key-specific bytes. Every caller writes the flags and the pointer
  ## out by hand from the layout.
  "700005000000000a" & "00000000" & "24" & "00" & "00" & flags & pointer

proc descriptorSense(additionalLength, descriptor: string): string =
  ## A descriptor-format sense with the given header additional length and
  ## descriptor bytes.
  ##
  ## The header is response code 0x72, sense key ILLEGAL REQUEST, ASC 0x24,
  ## ASCQ 0x00, three reserved bytes and the additional sense length in byte
  ## seven. The sense-key-specific descriptor is eight bytes long: type
  ## 0x02, additional length 0x06, two reserved bytes, the flags byte, the
  ## two field pointer bytes and one reserved byte.
  "72052400000000" & additionalLength & descriptor

proc senseFieldPointerWitnesses(t: TestSuite) =
  ## W1/W2: the sense-key-specific field pointer is read from the layout the
  ## references record, and the capability classifier draws only the
  ## inference the evidence supports.
  ##
  ## Every golden buffer is written out by hand from the recorded layout -
  ## fixed format: SKSV, C/D, BPV and the bit pointer in byte 15 and the
  ## pointer in bytes 16-17; descriptor format: descriptor type 0x02,
  ## additional length 6, flags in descriptor-relative byte 4 and the
  ## pointer in offsets 5-6. None of them is produced by the decoder under
  ## test, and the expectations below are the values the layouts define.
  ##
  ## The witnesses are deliberately symmetric: for every pointer that does
  ## establish a page-code or subpage rejection there is a neighbour that
  ## looks like one and establishes nothing, so a decoder that reads the
  ## wrong byte, the wrong bit or the wrong length fails here rather than in
  ## the field.

  # (1) A command-field pointer at CDB byte 2 with no bit pointer names a
  # byte that carries both the page control and the page code.
  let byteTwo = fieldPointerOf(interpretSense(bytesOf(fixedSense("c0", "0002"))))
  t.check("a command pointer at CDB byte 2 is read", byteTwo.present)
  t.checkEq("the pointer is the sixteen-bit big-endian value 2",
            byteTwo.fieldPointer, 2)
  t.checkEq("a command pointer names CDB byte 2", byteTwo.cdbByte, 2)
  t.check("a command pointer is not a parameter-data pointer",
          byteTwo.commandField)
  t.check("the sense carries no bit pointer", not byteTwo.bitPointerValid)
  t.checkEq("an absent bit pointer is not bit zero", byteTwo.cdbBit, -1)
  let ambiguousByteTwo = verdict(fixedSense("c0", "0002"))
  t.checkEq("a byte-2 pointer without a bit pointer is indeterminate",
            ambiguousByteTwo.support, csUnknown)
  t.checkEq("an indeterminate byte-2 rejection names no field",
            ambiguousByteTwo.field, "")

  # (2) A parameter-data pointer of 512 is not CDB byte 2.
  let parameterData = fieldPointerOf(
    interpretSense(bytesOf(fixedSense("80", "0200"))))
  t.checkEq("the high pointer byte is the high byte",
            parameterData.fieldPointer, 512)
  t.check("a pointer with C/D clear addresses the parameter data",
          not parameterData.commandField)
  t.checkEq("a parameter-data pointer names no CDB byte",
            parameterData.cdbByte, -1)
  t.checkEq("a parameter-data pointer establishes no page support",
            verdict(fixedSense("80", "0200")).support, csUnknown)

  # (3) CDB byte 3 is the subpage code.
  let subpage = verdict(fixedSense("c0", "0003"))
  t.checkEq("a command pointer at CDB byte 3 is page-specific evidence",
            subpage.support, csObservedUnsupported)
  t.checkEq("CDB byte 3 is the subpage code", subpage.field, "subpage code")
  t.checkEq("the subpage pointer is read from both pointer bytes",
            fieldPointerOf(interpretSense(
              bytesOf(fixedSense("c0", "0003")))).cdbByte, 3)

  # (4) A pointer with a nonzero high byte is 512, not 2.
  let widePointer = fieldPointerOf(
    interpretSense(bytesOf(fixedSense("c0", "0200"))))
  t.checkEq("a command pointer with a nonzero high byte is 512",
            widePointer.fieldPointer, 512)
  t.checkEq("the named CDB byte is 512 and not byte 2", widePointer.cdbByte,
            512)
  t.checkEq("a command pointer beyond the subpage field establishes nothing",
            verdict(fixedSense("c0", "0200")).support, csUnknown)

  # (5) SKSV clear: the field is reserved and carries no pointer, even
  # though it contains bytes a decoder could mistake for a page field.
  let notValid = fieldPointerOf(interpretSense(bytesOf(fixedSense("40", "0002"))))
  t.check("an SKSV-clear field carries no pointer", not notValid.present)
  t.checkEq("an SKSV-clear field carries no field pointer",
            notValid.fieldPointer, -1)
  t.checkEq("an SKSV-clear field names no CDB byte", notValid.cdbByte, -1)
  t.checkEq("an SKSV-clear byte-2 field establishes nothing",
            verdict(fixedSense("40", "0002")).support, csUnknown)

  # (6) The field must fit both the response and its declared length.
  let truncated = interpretSense(bytesOf(fixedSense("c0", "00")))
  t.checkEq("the truncated response carries seventeen bytes",
            truncated.raw.len, 17)
  t.check("a field the response truncates is refused",
          fieldPointerOf(truncated).refusal.len > 0)
  t.check("a field the response truncates carries no pointer",
          not fieldPointerOf(truncated).present)
  let outsideDeclared = "7000050000000006" & "00000000" & "24" & "00" & "00" &
    "c0" & "0002"
  let undershort = interpretSense(bytesOf(outsideDeclared))
  t.checkEq("the short sense still carries INVALID FIELD IN CDB",
            undershort.asc, 0x24)
  t.checkEq("the short sense declares six additional bytes",
            undershort.additionalSenseLength, 6)
  t.check("a field outside the declared length is refused",
          fieldPointerOf(undershort).refusal.len > 0)
  t.checkEq("a field outside the declared length establishes nothing",
            verdict(outsideDeclared).support, csUnknown)

  # (7) A byte-2 pointer whose bit pointer names page-code bit 3.
  #
  # The bit pointer is numbered directly: the encoded value *is* the bit
  # position inside the addressed byte, so `cb` (BPV set, bit pointer 3)
  # names bit 3 and the page-code field.
  let pageCodeBit = fieldPointerOf(
    interpretSense(bytesOf(fixedSense("cb", "0002"))))
  t.check("the bit pointer is marked valid", pageCodeBit.bitPointerValid)
  t.checkEq("the bit pointer is preserved as the sense encoded it",
            pageCodeBit.bitPointer, 3)
  t.checkEq("the bit pointer names the encoded bit position",
            pageCodeBit.cdbBit, 3)
  let pageCode = verdict(fixedSense("cb", "0002"))
  t.checkEq("a bit pointer into bits 0-5 is page-code evidence",
            pageCode.support, csObservedUnsupported)
  t.checkEq("a page-code rejection names the page code field", pageCode.field,
            "page code")

  # (8) Every bit pointer of CDB byte 2, in both sense layouts.
  #
  # Byte 2 carries the page control in bits 7-6 and the page code in bits
  # 5-0. The bit pointer is numbered directly, as Linux `scsi_debug.c`
  # encodes it in `resp_start_stop()`: the START field (mask 0x01) is
  # reported with bit pointer 0 and the power condition field (mask 0xf0)
  # with bit pointer 7. With SKSV, C/D and BPV set, the flags byte 0xc8 is
  # therefore bit 0 and 0xcf is bit 7. A byte 2 with no bit pointer at all
  # (0xc0) stays ambiguous and is witnessed in (1).
  const byteTwoPointers = [("c8", 0, csObservedUnsupported),
                           ("c9", 1, csObservedUnsupported),
                           ("ca", 2, csObservedUnsupported),
                           ("cb", 3, csObservedUnsupported),
                           ("cc", 4, csObservedUnsupported),
                           ("cd", 5, csObservedUnsupported),
                           ("ce", 6, csUnknown),
                           ("cf", 7, csUnknown)]
  for (flags, bit, expected) in byteTwoPointers:
    let resolved = fieldPointerOf(
      interpretSense(bytesOf(fixedSense(flags, "0002"))))
    t.checkEq("fixed " & flags & " resolves to bit " & $bit, resolved.cdbBit,
              bit)
    let conclusion = verdict(fixedSense(flags, "0002"))
    t.checkEq("fixed " & flags & " classifies CDB byte 2 bit " & $bit,
              conclusion.support, expected)
    t.checkEq("fixed " & flags & " names the rejected field",
              conclusion.field,
              if expected == csObservedUnsupported: "page code" else: "")
  for (flags, bit, expected) in byteTwoPointers:
    let describedBit = descriptorSense("08", "02060000" & flags & "000200")
    t.checkEq("descriptor " & flags & " resolves to bit " & $bit,
              fieldPointerOf(interpretSense(bytesOf(describedBit))).cdbBit,
              bit)
    t.checkEq("descriptor " & flags & " classifies CDB byte 2 bit " & $bit,
              verdict(describedBit).support, expected)

  # (9) The descriptor-format sense-key-specific descriptor, type 0x02.
  let descriptorSubpage = "02060000c0000300"
  let described = fieldPointerOf(
    interpretSense(bytesOf(descriptorSense("08", descriptorSubpage))))
  t.check("a type 0x02 descriptor carries a pointer", described.present)
  t.checkEq("the descriptor pointer is read from offsets 5-6",
            described.fieldPointer, 3)
  t.checkEq("a descriptor command pointer names CDB byte 3",
            described.cdbByte, 3)
  let describedVerdict = verdict(descriptorSense("08", descriptorSubpage))
  t.checkEq("a descriptor rejection of CDB byte 3 is page-specific evidence",
            describedVerdict.support, csObservedUnsupported)
  t.checkEq("the descriptor rejection names the subpage code",
            describedVerdict.field, "subpage code")

  # (10) The information descriptor, type 0x00, never carries a field
  # pointer - even when the bytes a shared guess would read happen to name
  # CDB byte 2.
  let information = descriptorSense("0c", "000a80000000020000000000")
  let informationPointer = fieldPointerOf(interpretSense(bytesOf(information)))
  t.check("a type 0x00 descriptor is not a field pointer",
          not informationPointer.present)
  t.checkEq("a type 0x00 descriptor names no CDB byte",
            informationPointer.cdbByte, -1)
  t.checkEq("an information descriptor establishes no page support",
            verdict(information).support, csUnknown)

  # (11) A descriptor with invalid SKSV or a data pointer, and one whose
  # declared additional length is not 6.
  let sksvClear = descriptorSense("08", "0206000040000300")
  t.check("an SKSV-clear descriptor carries no pointer",
          not fieldPointerOf(interpretSense(bytesOf(sksvClear))).present)
  t.checkEq("an SKSV-clear descriptor establishes nothing",
            verdict(sksvClear).support, csUnknown)
  let descriptorData = fieldPointerOf(interpretSense(
    bytesOf(descriptorSense("08", "0206000080000300"))))
  t.check("a descriptor data pointer is read", descriptorData.present)
  t.check("a descriptor data pointer addresses the parameter data",
          not descriptorData.commandField)
  t.checkEq("a descriptor data pointer names no CDB byte",
            descriptorData.cdbByte, -1)
  let shortDescriptor = descriptorSense("06", "02040000c00003")
  t.check("a descriptor of the wrong additional length is refused",
          fieldPointerOf(
            interpretSense(bytesOf(shortDescriptor))).refusal.len > 0)
  t.checkEq("a malformed descriptor establishes nothing",
            verdict(shortDescriptor).support, csUnknown)

  # (12) A descriptor that runs past the declared sense envelope.
  let beyondEnvelope = descriptorSense("06", "02060000c0000300")
  t.check("the response is longer than the length it declares",
          bytesOf(beyondEnvelope).len > 8 + 6)
  t.check("a descriptor beyond the declared sense data is refused",
          fieldPointerOf(
            interpretSense(bytesOf(beyondEnvelope))).refusal.len > 0)
  t.checkEq("a descriptor beyond the declared envelope establishes nothing",
            verdict(beyondEnvelope).support, csUnknown)

  # (16) A malformed trailing descriptor invalidates the chain, even though
  # the sense-key-specific descriptor before it is well formed: the extent
  # of every descriptor is validated before the cursor advances, so a length
  # the response does not back with bytes cannot be walked past, and the
  # remainder of the chain never becomes capability evidence.
  let trailing = descriptorSense("0e", "02060000c0000300" & "000600000000")
  t.checkEq("the malformed chain carries no field pointer",
            fieldPointerOf(interpretSense(bytesOf(trailing))).fieldPointer, -1)
  t.check("a malformed trailing descriptor is refused",
          fieldPointerOf(interpretSense(bytesOf(trailing))).refusal.len > 0)
  t.checkEq("a malformed trailing descriptor establishes nothing",
            verdict(trailing).support, csUnknown)
  # The converse direction: a well-formed trailing descriptor leaves the
  # chain walkable and the sense-key-specific pointer is still read.
  let wellFormedChain = descriptorSense("0c", "02060000c0000300" & "00020000")
  t.checkEq("a well-formed trailing descriptor leaves the chain usable",
            verdict(wellFormedChain).support, csObservedUnsupported)


  # (13) 24/00 without a valid pointer is indeterminate, in both layouts.
  t.checkEq("a fixed 24/00 without SKSV establishes nothing",
            verdict(fixedSense("00", "0000")).support, csUnknown)
  t.checkEq("a descriptor 24/00 without a descriptor establishes nothing",
            verdict(descriptorSense("00", "")).support, csUnknown)

  # (14) A deferred sense describes an earlier command, not this one.
  let deferredText = "710005000000000a" & "00000000" & "24" & "00" & "00" &
    "c0" & "0002"
  let deferred = interpretSense(bytesOf(deferredText))
  t.check("the response is a deferred sense", deferred.deferred)
  t.check("a deferred sense still carries its pointer",
          fieldPointerOf(deferred).present)
  t.checkEq("a deferred page-code pointer establishes nothing",
            verdict(deferredText).support, csUnknown)

  # (15) A non-standard ASCQ is not INVALID FIELD IN CDB.
  let nonStandard = "700005000000000a" & "00000000" & "24" & "02" & "00" &
    "cb" & "0002"
  t.checkEq("the response carries a 0x24 code",
            interpretSense(bytesOf(nonStandard)).asc, 0x24)
  t.checkEq("the response qualifies it with 0x02",
            interpretSense(bytesOf(nonStandard)).ascq, 0x02)
  t.checkEq("a non-standard 24/xx code establishes nothing",
            verdict(nonStandard).support, csUnknown)
  t.checkEq("a non-standard 24/xx code names no rejected field",
            verdict(nonStandard).field, "")

proc runSuite*(): int =
  ## Run every golden-byte and decoder witness of the protocol boundary.
  var t = newTestSuite("scsi_protocol_witnesses")
  cdbWitnesses(t)
  senseWitnesses(t)
  senseFieldPointerWitnesses(t)
  transferWitnesses(t)
  authorityWitnesses(t)
  advertisementWitnesses(t)
  pendingDefectWitnesses(t)
  backgroundScanWitnesses(t)
  backgroundScanNegativeWitnesses(t)
  temperatureWitnesses(t)
  selfTestWitnesses(t)
  reportWitnesses(t)
  counterWitnesses(t)
  t.finish()

when isMainModule:
  quit runSuite()

