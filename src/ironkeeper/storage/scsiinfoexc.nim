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
## ## What an observed 0x00/0x00 says
##
## An observed ASC `0x00` with ASCQ `0x00` means that this observation
## reported **no informational exception**. It is exactly that - an
## observation of the page at one instant - and it is not a comprehensive
## media-health PASS, not a surface verdict and not evidence about any sector.
## A nonzero ASC or ASCQ is an informational exception and is never rendered as
## normal.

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
    temperature*: string
      ## The current temperature the device reported, as exact decimal text,
      ## or the empty string when the parameter length does not carry it.
    temperatureUnit*: string
      ## The unit of `temperature`, or the empty string when absent.
    noExceptionReported*: bool
      ## True only when an observed ASC/ASCQ pair is `0x00/0x00`: this
      ## observation reported no informational exception. It is not a health
      ## verdict.
    reportedException*: bool
      ## True when an observed ASC/ASCQ names an informational exception.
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
  if data.len >= 1:
    result.asc = int(data[0])
  if data.len >= 2:
    result.ascq = int(data[1])
  if data.len >= 3:
    # A zero temperature is the standard's "not reported" sentinel, not a
    # measurement of zero degrees. Publishing it as `0` would turn an absent
    # observation into a value, so the field stays unestablished and the
    # decoder states why.
    if int(data[2]) != 0:
      result.temperature = $int(data[2])
      result.temperatureUnit = "celsius"
  if result.asc >= 0 and result.ascq >= 0:
    result.noExceptionReported = result.asc == 0 and result.ascq == 0
    result.reportedException = not result.noExceptionReported
  if page.truncated:
    result.outcome = doTruncated
    result.detail = page.problem
  else:
    result.outcome = doObserved
  if result.asc < 0:
    result.detail = "the informational exceptions parameter carries fewer " &
      "than one data byte, so no ASC is established"
  elif result.ascq < 0:
    result.detail = "the informational exceptions parameter carries fewer " &
      "than two data bytes, so no ASCQ is established"
  elif result.temperature.len == 0:
    result.detail = (if data.len >= 3:
      "the informational exceptions parameter reports the zero temperature " &
        "sentinel, so no temperature is established"
    else:
      "the informational exceptions parameter carries fewer " &
        "than three data bytes, so no temperature is established")
