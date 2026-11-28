## The narrowly scoped extraction of the non-medium error count.
##
## ## Why this module exists
##
## `smartctl` prints the non-medium error count of a SCSI device as a
## line of its textual output:
##
## ```text
## Non-medium error count:        0
## ```
##
## The supported upstream versions do **not** publish that quantity in
## the structured part of their JSON document. The count is therefore
## recovered from the **preserved original textual output** of the tool,
## and the recovery is deliberately narrow:
##
##   * only the exact label `Non-medium error count:` is recognised;
##   * only a nonnegative decimal literal is accepted as a value;
##   * no value is ever guessed, defaulted or carried over from another
##     source;
##   * two occurrences that disagree are a **conflict**, not a choice;
##   * two occurrences that agree are reported as an explicit duplicate;
##   * a malformed occurrence is **invalid**, and a missing one is
##     **unavailable**. Neither of them is a zero;
##   * the malformation is recorded by an **explicit flag**, and never by
##     an empty value: an occurrence that carries nothing after the label
##     is a malformed occurrence, not an absent one.
##
## This is not a textual SMART parser: it recognises exactly one label
## and nothing else.
##
## ## The provenance
##
## The source of the value is the original textual output of the tool.
## A structured representation, when the document carries one, is
## compared with the textual one, and a disagreement between the two is
## a conflict.

import std/strutils

from ironkeeper/storage/types import ObservationStatus, osObserved, osUnavailable,
  osInvalid, osConflicting

const
  NonMediumLabel* = "Non-medium error count:"
    ## The exact label that introduces the count in the textual output.

type
  NonMediumCount* = object
    ## The outcome of the extraction of the non-medium error count.
    status*: ObservationStatus
      ## How the count was obtained.
    value*: string
      ## The exact decimal value, when the count was observed.
    reason*: string
      ## Why the count is unavailable, invalid or conflicting.
    occurrences*: int
      ## How many occurrences of the label were found.
    malformed*: bool
      ## True when at least one occurrence did not carry a nonnegative
      ## decimal number.
      ##
      ## The flag is **explicit**: an occurrence that carries nothing after
      ## the label is a malformed occurrence, and it is never reported as
      ## an absent value. The absence of the value is carried by the
      ## status, and the malformation by this flag.

proc isDigits(text: string): bool =
  ## True when the text is a nonempty run of decimal digits.
  if text.len == 0:
    return false
  for c in text:
    if c < '0' or c > '9':
      return false
  true

proc canonicalDecimal(text: string): string =
  ## The canonical decimal form of a nonnegative decimal literal.
  ##
  ## The leading zeros are removed; a zero stays a zero. The value is
  ## never rounded and never changed in any other way.
  var start = 0
  while start + 1 < text.len and text[start] == '0':
    inc start
  text[start .. ^1]

proc extractNonMediumCount*(text: string): NonMediumCount =
  ## Extract the non-medium error count from a preserved textual output.
  ##
  ## An empty text carries no count: the result is **unavailable**.
  result.status = osUnavailable
  result.value = ""
  result.reason = "the original textual output does not carry a non-medium " &
                  "error count"
  result.occurrences = 0
  result.malformed = false

  var values: seq[string] = @[]
  for rawLine in text.splitLines():
    let line = rawLine.strip()
    if not line.startsWith(NonMediumLabel):
      continue
    inc result.occurrences
    let rest = line[NonMediumLabel.len .. ^1].strip()
    if not isDigits(rest):
      # The occurrence carries no nonnegative decimal number. The
      # malformation is recorded by the **explicit flag**, so that an
      # occurrence that carries nothing at all is not mistaken for the
      # absence of a value.
      result.malformed = true
      continue
    values.add canonicalDecimal(rest)

  if result.occurrences == 0:
    return
  if result.malformed:
    # A malformed occurrence is never repaired and never ignored: the
    # quantity could not be interpreted.
    result.status = osInvalid
    result.reason = "the non-medium error count in the original textual " &
                    "output is not a nonnegative decimal number"
    return
  if values.len == 0:
    result.status = osInvalid
    result.reason = "the non-medium error count in the original textual " &
                    "output is not a nonnegative decimal number"
    return
  var agreed = values[0]
  var conflict = false
  for v in values:
    if v != agreed:
      conflict = true
      break
  if conflict:
    result.status = osConflicting
    result.reason = "the original textual output carries " & $values.len &
                    " non-medium error counts that disagree with each other"
    return
  result.status = osObserved
  result.value = agreed
  result.reason = ""
  if values.len > 1:
    result.reason = "the original textual output carries the same " &
                    "non-medium error count " & $values.len & " times"
