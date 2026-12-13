## Exact arithmetic for the progress a dashboard presents.
##
## Two rules live here, and both exist because a surface that rounds two
## different ways tells two different stories about one observation:
##
##   * the percentage of an operation is derived from the **exact byte
##     counts of one published observation**, never from a floating point
##     ratio and never from a mix of two snapshots;
##   * a duration is rendered in one form, so that a card and an operation
##     cannot disagree about how long a scan has been running.
##
## Nothing here reads a file, observes a device or decides a verdict: it is
## arithmetic over evidence that was already published. Every function is a
## pure function of its arguments.

import std/strutils

const BasisPointMaximum* = 10000
  ## One hundred percent, in basis points.

const BasisPointCapacityBound* = high(uint64) div uint64(BasisPointMaximum)
  ## The largest capacity whose basis-point conversion is exact in 64 bits.
  ##
  ## Above it the intermediate product could wrap, and a wrapped percentage
  ## is worse than an admitted absence, so the conversion refuses instead of
  ## returning a number it cannot compute.

type
  ExactBytes* = object
    ## The exact value of a published byte count.
    ok*: bool
      ## False when the text is absent or is not an exact decimal count.
    value*: uint64
      ## The value, valid only when `ok`.

func parseExactBytes*(text: string): ExactBytes =
  ## Read an exact byte count.
  ##
  ## The published counts are canonical decimal strings. The reader accepts
  ## only digits: a sign, a unit, a decimal point, a space or an exponent is
  ## not a byte count, and is refused rather than guessed at. Overflow is
  ## refused too, because a wrapped count is a fabricated count.
  result = ExactBytes(ok: false, value: 0)
  if text.len == 0:
    return
  var value: uint64 = 0
  for ch in text:
    if ch < '0' or ch > '9':
      return
    let digit = uint64(ord(ch) - ord('0'))
    if value > (high(uint64) - digit) div 10'u64:
      return
    value = value * 10'u64 + digit
  result.ok = true
  result.value = value

func basisPoints*(bytesRead, capacityBytes: uint64):
                 tuple[ok: bool, basisPoints: int, reason: string] =
  ## The percentage of `bytesRead` of `capacityBytes`, in basis points.
  ##
  ## The conversion is exact integer arithmetic: one basis point is one
  ## hundredth of a percent, so the result is
  ## `floor(bytesRead * 10000 / capacityBytes)`. The product is carried out
  ## as a quotient and a remainder, so it cannot wrap for a capacity within
  ## `BasisPointCapacityBound`. A read count above the capacity is refused:
  ## the two numbers then do not describe one observation, and reporting
  ## either of them as a percentage would report a coverage that was never
  ## measured.
  result = (ok: false, basisPoints: 0, reason: "")
  if capacityBytes == 0:
    result.reason = "the capacity is zero, so no percentage exists"
    return
  if capacityBytes > BasisPointCapacityBound:
    result.reason = "the capacity is outside the exact basis-point bound"
    return
  if bytesRead > capacityBytes:
    result.reason = "the read count exceeds the capacity of the same " &
      "observation"
    return
  let whole = bytesRead div capacityBytes
  let remainder = bytesRead mod capacityBytes
  let scaled = int(whole) * BasisPointMaximum +
               int((remainder * uint64(BasisPointMaximum)) div capacityBytes)
  result.ok = true
  result.basisPoints = min(scaled, BasisPointMaximum)

func basisPointsFromText*(bytesRead, capacityBytes: string):
                          tuple[ok: bool, basisPoints: int, reason: string] =
  ## The percentage of two published exact byte counts of one observation.
  ##
  ## Both counts must belong to the same snapshot; a caller that reads them
  ## from one progress document satisfies that by construction.
  let read = parseExactBytes(bytesRead)
  let capacity = parseExactBytes(capacityBytes)
  if not read.ok:
    return (false, 0, "the read count is not an exact byte count")
  if not capacity.ok:
    return (false, 0, "the capacity is not an exact byte count")
  basisPoints(read.value, capacity.value)

func percentText*(basisPoints: int): string =
  ## The basis points rendered as a percentage, truncated exactly as the
  ## conversion is: `3333` is `33.33%` and `10000` is `100.00%`.
  let clamped = max(0, min(basisPoints, BasisPointMaximum))
  $ (clamped div 100) & "." & align($(clamped mod 100), 2, '0') & "%"

func humanDuration*(seconds: int): string =
  ## A duration in seconds, rendered as a human-readable duration.
  ##
  ## The form is chosen by magnitude and is fixed within a magnitude, so
  ## that two surfaces rendering the same measured seconds render the same
  ## text. A negative duration is not a duration and is reported as the
  ## empty string, which a surface shows as unavailable.
  if seconds < 0:
    return ""
  if seconds < 60:
    return $seconds & "s"
  if seconds < 3600:
    let minutes = seconds div 60
    let rest = seconds mod 60
    if rest == 0:
      return $minutes & "m"
    return $minutes & "m " & align($rest, 2, '0') & "s"
  if seconds < 86400:
    let hours = seconds div 3600
    let minutes = (seconds mod 3600) div 60
    let rest = seconds mod 60
    if rest == 0:
      return $hours & "h " & align($minutes, 2, '0') & "m"
    return $hours & "h " & align($minutes, 2, '0') & "m " &
           align($rest, 2, '0') & "s"
  let days = seconds div 86400
  let hours = (seconds mod 86400) div 3600
  $days & "d " & align($hours, 2, '0') & "h"
