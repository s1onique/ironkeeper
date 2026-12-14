## The standard informational-exceptions log page (0x2F/0x00).
##
## ## What the page is
##
## Page `0x2F/0x00` is the SPC **Informational Exceptions log page**. It is a
## standard page, not a vendor page: parameter `0x0000` carries the
## informational-exception additional sense code (ASC), its qualifier (ASCQ)
## and, from SPC-4, the current temperature the device reports. The earlier
## internal name `vendor_page_2f` was a misnomer; the canonical designation
## this module exposes is `informational_exceptions`, and the historical name
## is kept as an alias so that reports that still carry it remain readable.
##
## ## What it decodes, and what it refuses to
##
## Only the fields whose presence the parameter identity and length establish
## are decoded:
##
##   * ASC when parameter `0x0000` carries at least one data byte;
##   * ASCQ when it carries at least two;
##   * the current temperature when it carries at least three.
##
## Every remaining byte is preserved verbatim and is **not** assigned a
## meaning: the bytes after the temperature are reserved by the standard, and
## a reserved or vendor-specific value is not a quantity this decoder can
## establish. Unrecognized parameters are preserved as parameters, never
## interpreted.
##
## ## What an observed zero ASC says
##
## The decision this page supports is keyed on the ASC alone, because that is
## what the standard keys it on: "If the INFORMATIONAL EXCEPTION ADDITIONAL
## SENSE CODE field contains zero, no informational exception condition is
## pending and contents of the ... QUALIFIER field are unspecified" (Seagate
## SCSI Commands Reference Manual, Rev. J, doc 100293068, section 5.2.12, Table
## 312, page 338).
##
## An observed ASC `0x00` therefore means that this observation reported **no
## informational exception**, whatever the ASCQ byte happens to contain. The
## qualifier's content is preserved verbatim, but with a zero ASC it has no
## specified meaning and this decoder does not invent one. A nonzero ASC means
## an informational exception condition exists, and the ASCQ is then that
## condition's qualifier.
##
## Either way it is exactly that - an observation of the page at one instant.
## It is not a comprehensive media-health PASS, not a surface verdict, and not
## evidence about any sector.
##
## ## How the temperature byte is read
##
## The temperature byte is the MOST RECENT TEMPERATURE READING of Table 312,
## read as the standard defines it:
##
##   * `0xFF` means the device could not detect a valid temperature, so the
##     field is **unavailable** and no measurement is published;
##   * `0x00` is the **saturated** encoding for a temperature at or below zero
##     degrees Celsius - not a sentinel for absence and not an exact
##     measurement. It is published as an observed reading with a zero lower
##     bound, so a display can render `<= 0 C` without inventing a value;
##   * any other byte is an exact observed reading in degrees Celsius.
##
## The raw encoded byte is published beside the interpretation, so a reader can
## see which encoding produced the reading. The standard states an accuracy of
## plus or minus three degrees Celsius at steady state within the device's
## environmental limits; that is a bound on the reading, not a licence to
## discard an unusual but valid value

import std/strutils

from ironkeeper/storage/scsilog import LogPage, LogParameter, be16,
  parseLogPage, parameterOf
from ironkeeper/storage/scsicapability import DiagnosticOutcome, doObserved,
  doTruncated, doMalformed, doUnavailable, DecoderIdentity

const
  InformationalExceptionsPageCode* = 0x2f
    ## The standard informational exceptions log page.
  InformationalExceptionsParameter* = 0x0000
    ## The parameter that carries the informational-exception fields.
  InformationalExceptionsCanonicalName* = "informational_exceptions"
    ## The canonical designation of the page.
  InformationalExceptionsLegacyName* = "vendor_page_2f"
    ## The historical internal name of the page, kept only so that reports
    ## that still carry it can be recognised as this same page.

type
  InformationalExceptions* = object
    ## The decoded informational-exceptions page.
    outcome*: DiagnosticOutcome
    parameterPresent*: bool
      ## True when parameter `0x0000` was carried.
    asc*: int
      ## The informational-exception additional sense code, or `-1` when the
      ## parameter length does not establish it.
    ascq*: int
      ## The informational-exception additional sense code qualifier, or `-1`.
      ## The value is always the raw wire byte. Whether it carries a specified
      ## meaning is a separate question, answered by `ascqMeaningEstablished`.
    ascqMeaningEstablished*: bool
      ## True only when the ASCQ qualifies a reported condition. An ASCQ that
      ## accompanies a zero ASC has no specified meaning: it is preserved
      ## verbatim and is not interpreted.
    temperature*: string
      ## The temperature reading as decimal text, or the empty string when no
      ## reading is established. For the saturated zero encoding this is `0`
      ## with `temperatureAtOrBelowZero` set: a bounded observation, not an
      ## exact measurement.
    temperatureUnit*: string
      ## The unit of `temperature`, or the empty string when absent.
    temperatureRawEncoding*: int
      ## The raw wire byte of the temperature field, or `-1` when the parameter
      ## length does not carry it. The encoding this decoder interpreted travels
      ## with the interpretation so that a reader can check it.
    temperatureAtOrBelowZero*: bool
      ## True when the observed encoding is the standard's saturated zero, which
      ## states a temperature at or below zero degrees rather than exactly zero.
    temperatureUnavailableSentinel*: bool
      ## True when the temperature byte carried the standard's `0xFF` encoding
      ## for "unable to detect a valid temperature". No measurement exists.
    noExceptionReported*: bool
      ## True when an observed ASC is `0x00`: this observation reported no
      ## informational exception. It is keyed on the ASC alone, because the
      ## qualifier is unspecified when the ASC is zero. Not a health verdict.
    reportedException*: bool
      ## True when an observed ASC is nonzero: an informational exception
      ## condition exists
    preservedParameters*: seq[LogParameter]
      ## Every parameter of the page, preserved verbatim. A reader can see the
      ## bytes this decoder did not interpret instead of being shown an
      ## invented meaning for them.
    truncated*: bool
    detail*: string
    decoder*: string

proc informationalExceptionsPageName*(name: string): string =
  ## The canonical designation of a planned question that addresses the
  ## informational exceptions page.
  ##
  ## `vendor_page_2f` is the historical name of the same page; both resolve to
  ## the canonical name, so a report that still carries the old name is read
  ## as this page rather than as a page nobody asked about.
  if name == InformationalExceptionsLegacyName:
    return InformationalExceptionsCanonicalName
  name

proc informationalExceptionsAscText*(ex: InformationalExceptions): string =
  ## The ASC as hex text, or the empty string when it was not established.
  if ex.asc < 0: "" else: "0x" & ex.asc.toHex(2)

proc informationalExceptionsAscqText*(ex: InformationalExceptions): string =
  ## The ASCQ as hex text, or the empty string when it was not established.
  if ex.ascq < 0: "" else: "0x" & ex.ascq.toHex(2)

proc informationalExceptionsTemperatureText*(ex: InformationalExceptions): string =
  ## The reading as text a display can render without turning the saturated zero
  ## encoding into an exact measurement and without turning the `0xFF` encoding
  ## into a value. The unit travels in `temperatureUnit`.
  if ex.temperatureUnavailableSentinel or ex.temperature.len == 0:
    return ""
  if ex.temperatureAtOrBelowZero:
    return "≤ 0"
  ex.temperature

proc decodeInformationalExceptions*(body: seq[byte]): InformationalExceptions =
  ## Decode the standard informational exceptions page.
  ##
  ## The page identity is validated first: a response that names a different
  ## page or subpage is not this page's answer and is refused as malformed
  ## rather than decoded. Only the parameter the standard defines is read, and
  ## only the fields its length establishes.
  result.decoder = DecoderIdentity
  result.asc = -1
  result.ascq = -1
  result.temperatureRawEncoding = -1
  result.temperature = ""
  result.temperatureUnit = ""
  result.preservedParameters = @[]
  if body.len < 4:
    result.outcome = doMalformed
    result.detail = "the response is shorter than a log page header"
    return
  let page: LogPage = parseLogPage(body, InformationalExceptionsPageCode, 0x00)
  if page.declaredLength < 0:
    result.outcome = doMalformed
    result.detail = page.problem
    return
  result.truncated = page.truncated
  if page.malformed:
    result.outcome = doMalformed
    result.detail = page.problem
    return
  result.preservedParameters = page.parameters
  if result.preservedParameters.len == 0:
    result.outcome = if page.truncated: doTruncated else: doUnavailable
    result.detail = "the page carries no informational exceptions parameter"
    return
  let found = parameterOf(page, InformationalExceptionsParameter)
  if not found.found:
    result.outcome = if page.truncated: doTruncated else: doUnavailable
    result.detail = "the page does not carry parameter 0x0000"
    return
  result.parameterPresent = true
  let data = found.parameter.data
  # Structural validation - which fields the parameter length establishes - is
  # kept separate from field interpretation, which is what those bytes mean. A
  # short parameter establishes fewer fields; it does not become a complete page
  # merely because one of its fields can be read.
  if data.len >= 1:
    result.asc = int(data[0])
  if data.len >= 2:
    result.ascq = int(data[1])
  if data.len >= 3:
    result.temperatureRawEncoding = int(data[2])
  # The "was an exception reported" decision is keyed on the ASC, exactly as
  # the standard states it. A qualifier that accompanies a zero ASC is preserved
  # but carries no specified meaning, so it cannot turn an absent exception into
  # a reported one.
  if result.asc >= 0:
    result.noExceptionReported = result.asc == 0
    result.reportedException = result.asc != 0
    result.ascqMeaningEstablished = result.reportedException and
      result.ascq >= 0
  # The temperature byte is the MOST RECENT TEMPERATURE READING. 0xFF is the
  # standard encoding for "unable to detect a valid temperature" and
  # establishes no measurement. 0x00 is not a sentinel for absence: it is the
  # saturated encoding for a temperature at or below zero, and it is published
  # as the bounded observation it is rather than as an exact measurement.
  if result.temperatureRawEncoding == 0xff:
    result.temperatureUnavailableSentinel = true
    result.temperature = ""
    result.temperatureUnit = ""
  elif result.temperatureRawEncoding >= 0:
    result.temperature = $result.temperatureRawEncoding
    result.temperatureUnit = "celsius"
    result.temperatureAtOrBelowZero = result.temperatureRawEncoding == 0x00
  if page.truncated:
    result.outcome = doTruncated
    result.detail = page.problem
  else:
    result.outcome = doObserved
  # The detail names the first field this parameter did not establish, and only
  # that: an established reading is never described as missing evidence.
  if result.asc < 0:
    result.detail = "the informational exceptions parameter carries fewer " &
      "than one data byte, so no ASC is established"
  elif result.ascq < 0:
    result.detail = "the informational exceptions parameter carries fewer " &
      "than two data bytes, so no ASCQ is established"
  elif result.temperatureRawEncoding < 0:
    result.detail = "the informational exceptions parameter carries fewer " &
      "than three data bytes, so no temperature is established"
  elif result.temperatureUnavailableSentinel:
    result.detail = "the informational exceptions parameter reports the 0xFF " &
      "temperature encoding, which states that the device could not detect a " &
      "valid temperature, so no measurement is established"
  elif result.temperatureAtOrBelowZero:
    result.detail = "the informational exceptions parameter reports the " &
      "saturated zero temperature encoding, which states a temperature at or " &
      "below zero degrees Celsius rather than an exact measurement"
  elif page.truncated:
    result.detail = page.problem
