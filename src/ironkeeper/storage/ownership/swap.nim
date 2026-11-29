## The swap ownership provider.
##
## This module reads the kernel's swap inventory through `/proc/swaps`. It
## never calls `swapoff`, never changes a priority and never modifies the
## swap configuration.
##
## ## The record format
##
## ```text
## Filename                                Type            Size        Used        Priority
## /dev/sda2                               partition       4194300     0           -2
## /swapfile                               file            1048576     0           -3
## ```
##
## The first column is the source. A source that begins with `/dev/` names
## a block device; anything else is a file, and the file's backing
## filesystem is resolved separately.

import std/[strutils]

type
  SwapEntry* = object
    ## One swap area.
    source*: string
      ## The source, exactly as the kernel reported it.
    kind*: string
      ## The kind of the swap area: `partition`, `file` or `unknown`.
    size*: string
      ## The size in bytes, as reported.
    used*: string
      ## The used size in bytes, as reported.
    priority*: string
      ## The priority, as reported.
    deviceKey*: string
      ## The device number of the backing block device, when the source
      ## names one.
    resolved*: bool
      ## True when the source was resolved to a block device.
    reason*: string
      ## Why the source could not be resolved.

proc parseSwapLine*(line: string): tuple[ok: bool, entry: SwapEntry] =
  ## Parse one line of `/proc/swaps`.
  result.ok = false
  let fields = line.splitWhitespace()
  if fields.len == 0:
    # An empty line carries no record and is not a malformed one.
    return
  if fields[0] == "Filename":
    # The header line is a valid part of the document. It carries no
    # swap area, and it is **not** a malformed record.
    result.ok = true
    return
  if fields.len < 5:
    return
  var entry = SwapEntry(source: fields[0], kind: fields[1], size: fields[2],
                        used: fields[3], priority: fields[4])
  result.ok = true
  result.entry = entry

proc parseSwaps*(text: string): tuple[ok: bool, entries: seq[SwapEntry],
                                        malformed: int] =
  ## Parse a whole `/proc/swaps` document.
  result.entries = @[]
  result.malformed = 0
  result.ok = true
  for line in text.splitLines():
    if line.strip().len == 0:
      continue
    let parsed = parseSwapLine(line)
    if parsed.ok:
      if parsed.entry.source.len > 0:
        result.entries.add parsed.entry
    else:
      inc result.malformed
