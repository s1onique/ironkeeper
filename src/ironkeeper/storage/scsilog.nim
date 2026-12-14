## The bounded log-parameter grammar of the SCSI log pages.
##
## ## One parser, many pages
##
## Every read-only log page in the diagnostic vocabulary is the same
## structure: a four-byte header, the page code, the subpage code, a declared
## page length and then a run of parameters, each with a two-byte code, a
## control byte, a one-byte data length and its data. This module parses that
## structure **once**, against the page and subpage that were requested, and
## refuses everything that does not add up.
##
## ## What it refuses
##
##   * a response shorter than the header;
##   * a page code or subpage code that is not the one requested, because a
##     response to a different question is never an answer to this one;
##   * a declared page length that exceeds the bytes actually available,
##     which is reported as **truncated** with the truncation preserved;
##   * a parameter whose data length runs past the end of the page, which is
##     reported as **malformed**;
##   * more parameters than the bound, when the parse stops.
##
## ## What it never does
##
## It never repairs a length, never pads a short parameter and never derives a
## quantity from a truncated run: a caller that needs a count reads the
## defined parameter code, not the number of entries that happened to be
## decodable.

import std/strutils

const
  LogHeaderLength* = 4
    ## The header of every log page response.
  MaxLogParameters* = 16384
    ## The implementation bound on the number of parameters of one page.
    ##
    ## It is derived from the largest response the diagnostic vocabulary may
    ## admit: 65,536 bytes including the four-byte header. A parameter carries
    ## a four-byte header of its own, so at most (65,536 - 4) div 4 = 16,383
    ## parameters fit. The bound is the next power of two above that, so it is
    ## explicit, finite and cannot be reached by any admissible response - a
    ## page that claims more is refused rather than parsed.
    ##
    ## It was 512, which is smaller than a realistic roster: a background-scan
    ## page of the declared 49,172 bytes carries a status parameter and 2,048
    ## twenty-byte events, and a 512-parameter bound would have stopped the
    ## parse inside the ordinary roster and called a complete response
    ## incomplete.
  SubpageSupportedValue* = 0xff
    ## The subpage code a device may echo for a page without a subpage, and
    ## the subpage code that requests the supported-subpage form.


type
  LogParameter* = object
    ## One log parameter, with its exact data.
    code*: int
    control*: int
      ## The parameter control byte: the duplicate, disable-update and
      ## format-and-linking flags are preserved, never interpreted here.
    data*: seq[byte]

  LogPage* = object
    ## One parsed log page.
    pageCode*: int
    subpageCode*: int
      ## The subpage the response claims, or `-1` when the response is too
      ## short to carry one.
    declaredLength*: int
      ## The page length the response declares.
    availableLength*: int
      ## The bytes that were actually available after the header.
    parameters*: seq[LogParameter]
    truncated*: bool
      ## True when the declared length exceeds the available bytes.
    malformed*: bool
      ## True when a parameter runs past the end of the page **and** the
      ## response carried its whole declared payload. A parameter cut off by
      ## the acquisition of a truncated response is not malformed.
    incompleteParameters*: int
      ## How many parameters were cut off by the acquisition of a truncated
      ## response. At most one parameter is ever incomplete, because the
      ## parse stops inside it; the count is carried so a decoder can say
      ## that the roster it read is a prefix by one.
    complete*: bool
      ## True when every declared parameter was parsed and none was truncated
      ## or malformed.
    problem*: string
      ## Why the page is not complete, or the empty string.

proc be16*(data: seq[byte], offset: int): int =
  ## A two-byte big-endian field, or `-1` when it is not available.
  if offset < 0 or offset + 1 >= data.len:
    return -1
  (int(data[offset]) shl 8) or int(data[offset + 1])

proc be32*(data: seq[byte], offset: int): int64 =
  ## A four-byte big-endian field, or `-1` when it is not available.
  ##
  ## The value is carried as a 64-bit integer so that a counter that fills the
  ## field keeps every bit.
  if offset < 0 or offset + 3 >= data.len:
    return -1
  (int64(data[offset]) shl 24) or (int64(data[offset + 1]) shl 16) or
    (int64(data[offset + 2]) shl 8) or int64(data[offset + 3])

proc be64*(data: seq[byte], offset: int): string =
  ## An eight-byte big-endian field as an exact decimal string.
  ##
  ## The value is rendered from its bytes, so a 64-bit counter beyond 2^53
  ## keeps every digit. The empty string means that the field is not
  ## available.
  if offset < 0 or offset + 7 >= data.len:
    return ""
  var value: uint64 = 0
  for i in 0 ..< 8:
    value = (value shl 8) or uint64(data[offset + i])
  $value

proc parseLogPage*(body: seq[byte], pageCode, subpageCode: int): LogPage =
  ## Parse one log page response against the page that was requested.
  ##
  ## The identity of the response is checked first: a response that names a
  ## different page or subpage is not this page's answer, and it is refused
  ## as a page mismatch rather than decoded.
  result.pageCode = pageCode
  result.subpageCode = -1
  result.declaredLength = -1
  result.availableLength = 0
  result.parameters = @[]
  if body.len < LogHeaderLength:
    result.problem = "the response is shorter than a log page header"
    return
  let declaredPage = int(body[0] and 0x3f)
  let declaredSubpage = int(body[1])
  result.subpageCode = declaredSubpage
  if declaredPage != pageCode:
    result.problem = "the response reports page 0x" &
      declaredPage.toHex(2) & " instead of 0x" & pageCode.toHex(2)
    return
  if subpageCode == 0:
    # A page without a subpage is answered with subpage zero. Some devices
    # echo 0xff in that position when the subpage form was not requested;
    # that is the same page, and every other value is a mismatch.
    if declaredSubpage != 0 and declaredSubpage != SubpageSupportedValue:
      result.problem = "the response reports subpage 0x" &
        declaredSubpage.toHex(2) & " for a page without a subpage"
      return
  elif declaredSubpage != subpageCode:
    result.problem = "the response reports subpage 0x" &
      declaredSubpage.toHex(2) & " instead of 0x" & subpageCode.toHex(2)
    return

  result.declaredLength = be16(body, 2)
  result.availableLength = body.len - LogHeaderLength
  if result.declaredLength < 0:
    result.problem = "the declared page length is not available"
    return
  if result.declaredLength > result.availableLength:
    result.truncated = true
    result.problem = "the response declares " & $result.declaredLength &
      " bytes but carries " & $result.availableLength

  # The parse never reads past the smaller of the declared length and the
  # bytes that are present: an over-declared page is truncated, not
  # over-read.
  #
  # A trailing parameter that runs past the **available** bytes of a
  # truncated response is not malformed device data: the acquisition stopped
  # inside it, so its tail was never retrieved. The parameter is preserved as
  # incomplete and the page stays `truncated`. Malformation is therefore only
  # established against a response that carries its whole declared payload -
  # a complete response whose parameter list does not add up is malformed,
  # while an allocation-limited response whose last parameter is cut off is
  # exactly what an acquisition limit looks like.
  let limit = min(result.declaredLength, result.availableLength)
  var offset = 0
  result.incompleteParameters = 0
  while offset + LogHeaderLength <= limit:
    if result.parameters.len >= MaxLogParameters:
      result.problem = "the response carries more parameters than the bound"
      return
    let code = be16(body, LogHeaderLength + offset)
    if code < 0:
      result.malformed = true
      result.problem = "a parameter code could not be read"
      return
    let control = int(body[LogHeaderLength + offset + 2])
    let length = int(body[LogHeaderLength + offset + 3])
    if offset + LogHeaderLength + length > limit:
      if result.truncated:
        # The acquisition stopped inside this parameter. Its header was read
        # and its data is a prefix of the bytes the device declared, so the
        # parameter is recorded as incomplete rather than as a malformed one,
        # and the parse stops here with the parameters it fully carries.
        result.incompleteParameters += 1
        result.problem = "the response is truncated inside parameter 0x" &
          code.toHex(4) & ": its declared data was not fully retrieved"
        return
      result.malformed = true
      result.problem = "parameter 0x" & code.toHex(4) &
        " runs past the end of the page"
      return
    var data = newSeq[byte](length)
    for i in 0 ..< length:
      data[i] = body[LogHeaderLength + offset + LogHeaderLength + i]
    result.parameters.add LogParameter(code: code, control: control,
                                       data: data)
    offset += LogHeaderLength + length

  if not result.truncated and not result.malformed and offset != limit:
    result.malformed = true
    result.problem = "the parameter run does not end at the page boundary"
  result.complete = not result.truncated and not result.malformed

proc parameterOf*(page: LogPage, code: int): tuple[found: bool,
                                                   parameter: LogParameter] =
  ## The first parameter with the given code.
  ##
  ## This is a **lookup**, not a selection: a caller that reads a singleton
  ## value must use `selectParameter`, which refuses a parameter the device
  ## published twice instead of silently taking the first occurrence.
  for p in page.parameters:
    if p.code == code:
      return (true, p)
  (false, LogParameter())

type
  ParameterSelection* = object
    ## The result of selecting one **singleton** parameter.
    ##
    ## A log parameter code that denotes one quantity is a singleton: the
    ## page either carries it once or the page does not establish it. A
    ## device that publishes the code twice has published something this
    ## decoder cannot read as one value, and the selection therefore reports
    ## the duplicate instead of choosing one of the occurrences. Choosing the
    ## first would turn an ambiguous page into a confident measurement.
    found*: bool
      ## True when at least one parameter carries the code.
    usable*: bool
      ## True when exactly one usable parameter carries the code. The value
      ## fields below are only meaningful when this is true.
    parameter*: LogParameter
    occurrences*: int
      ## How many parameters carry the code.
    duplicate*: bool
      ## True when the code occurs more than once with identical data.
    conflicting*: bool
      ## True when the code occurs more than once with different data.
    detail*: string
      ## Why the selection is not usable, or the empty string.

proc selectParameter*(page: LogPage, code: int): ParameterSelection =
  ## Select the singleton parameter `code`, or say why it cannot be selected.
  ##
  ## A duplicate is not resolved by precedence, by position or by magnitude:
  ## the page is reported as ambiguous, and the caller records that fact
  ## instead of a value. That is the difference between "the device reported
  ## the count" and "the decoder picked one of two counts".
  result.occurrences = 0
  var first = LogParameter()
  for p in page.parameters:
    if p.code != code:
      continue
    if result.occurrences == 0:
      first = p
    elif p.control != first.control or p.data != first.data:
      result.conflicting = true
    else:
      result.duplicate = true
    inc result.occurrences
  result.found = result.occurrences > 0
  if not result.found:
    return
  result.parameter = first
  if result.occurrences > 1:
    result.detail = "parameter 0x" & code.toHex(4) & " occurs " &
      $result.occurrences & " times" &
      (if result.conflicting: " with different data"
       else: " with identical data") &
      "; one value cannot be established from it"
    return
  result.usable = true

proc duplicateCodes*(page: LogPage): seq[int] =
  ## Every parameter code the page publishes more than once, in first-seen
  ## order.
  ##
  ## The list is what a decoder reports when it cannot tell which occurrence
  ## is the answer: it names the codes rather than a count, so that a reader
  ## can see exactly which quantities became ambiguous.
  result = @[]
  var seen: seq[int] = @[]
  var reported: seq[int] = @[]
  for p in page.parameters:
    if p.code in seen:
      if p.code notin reported:
        reported.add p.code
        result.add p.code
    else:
      seen.add p.code

