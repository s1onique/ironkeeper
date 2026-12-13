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
  MaxLogParameters* = 512
    ## The implementation bound on the number of parameters of one page.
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
      ## True when a parameter runs past the end of the page.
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
  let limit = min(result.declaredLength, result.availableLength)
  var offset = 0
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
  ## Duplicate parameters are not merged: the first one is returned, and the
  ## caller can see the duplicates by inspecting the page.
  for p in page.parameters:
    if p.code == code:
      return (true, p)
  (false, LogParameter())

