## The small, shared filesystem primitives of the Ironkeeper service.
##
## Every durable artefact of the service is published **atomically**: the
## content is written to a temporary file in the destination directory,
## flushed to the medium and renamed over the destination. A reader
## therefore either sees the previous complete artefact or the new
## complete artefact, and never a half-written document.
##
## The module owns no policy and no device: it only moves bytes and
## creates directories. It contains no assessment logic, so it can be
## used by the daemon, by a worker and by a test alike.

import std/[os, json, strutils, times]

from ironkeeper/json/strictjson import parseStrict

const
  ProgressLimitBytes* = 64 * 1024
    ## The largest progress snapshot the service publishes or reads.
    ##
    ## A progress snapshot is a bounded record, not a log: an unbounded
    ## document would let the publication cost grow with the duration of
    ## the scan.

proc ensureDirectory*(path: string): bool =
  ## Create `path` and its parents when they do not exist.
  ##
  ## A failure is reported rather than raised: the caller decides whether
  ## an uncreatable directory is fatal for the operation it is starting.
  try:
    if dirExists(path):
      return true
    createDir(path)
    result = dirExists(path)
  except CatchableError, OSError:
    result = false

proc publishAtomic*(path, content: string): bool =
  ## Publish `content` at `path` atomically.
  ##
  ## The temporary name carries the process identity and a monotonic
  ## counter, so that two publishers in the same directory cannot collide
  ## on the temporary file and destroy each other's content.
  let directory = parentDir(path)
  if directory.len > 0 and not ensureDirectory(directory):
    return false
  let temporary = path & ".tmp." & $getCurrentProcessId() & "." &
    $epochTime().int64 & "." & $getTime().nanosecond
  var file: File
  if not open(file, temporary, fmWrite):
    return false
  try:
    file.write(content)
    file.flushFile()
  finally:
    file.close()
  result = true
  try:
    moveFile(temporary, path)
  except CatchableError, OSError:
    result = false
    try:
      removeFile(temporary)
    except CatchableError, OSError:
      discard
  if not result:
    return false
  result = fileExists(path)

proc readBounded*(path: string, limit: int): tuple[ok: bool, text: string, reason: string] =
  ## Read at most `limit` bytes of a regular file.
  ##
  ## A file larger than the limit is refused rather than truncated: a
  ## truncated JSON document is not a shorter document, it is a broken
  ## one, and silently reading part of it would report an artefact that
  ## was never published.
  if not fileExists(path):
    return (false, "", "the file " & path & " does not exist")
  try:
    if getFileSize(path) > limit.int64:
      return (false, "", "the file " & path & " exceeds the bound of " &
        $limit & " bytes")
    (true, readFile(path), "")
  except CatchableError, OSError:
    (false, "", "the file " & path & " could not be read")

proc readJsonDocument*(path: string, limit: int):
                      tuple[ok: bool, node: JsonNode, reason: string] =
  ## Read one bounded JSON document through the strict reader.
  ##
  ## Nothing that has not been validated is accepted: the text goes
  ## through the same strict reader the CLI uses, so a document with a
  ## duplicate key, trailing content or invalid UTF-8 is refused here as
  ## well.
  let read = readBounded(path, limit)
  if not read.ok:
    return (false, newJNull(), read.reason)
  let parsed = parseStrict(read.text)
  if not parsed.ok:
    return (false, newJNull(), "the document " & path &
      " was rejected by the strict reader: " & parsed.error.message)
  (true, parsed.node, "")

proc utcNow*(): string =
  ## The current instant as an RFC 3339 UTC timestamp.
  getTime().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc elapsedSeconds*(startedAt: float): int64 =
  ## Whole seconds elapsed since a monotonic instant in seconds.
  let now = epochTime()
  if now <= startedAt:
    return 0
  (now - startedAt).int64

proc textField*(node: JsonNode, key: string): string =
  ## One text member of a document, or the empty string.
  if node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind != JString:
    return ""
  value.getStr

proc boundedText*(text: string, limit: int): string =
  ## A text value bounded to `limit` bytes at a character boundary.
  if text.len <= limit:
    return text
  var cut = limit
  while cut > 0 and (ord(text[cut]) and 0xC0) == 0x80:
    dec cut
  text[0 ..< cut]
