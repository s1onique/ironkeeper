## The bounded retrieval index over the durable terminal receipts.
##
## Selection correctness and retrieval cost are two different problems, and
## this module exists so that neither is solved by compromising the other. The
## durable evidence in the state directory stays the only source of truth; what
## this module adds is a record of **which receipts it has already read**, so
## that a refresh does not re-parse the whole history on every tick.
##
## Three properties are load-bearing:
##
##   * **Bounded per-refresh work.** A receipt is re-read only when its own
##     file identity changes. Revalidation is a `stat` comparison of size,
##     modification time and inode, so an unchanged history costs one `stat`
##     per attempt and no parsing at all.
##   * **No stale projection.** A receipt whose identity changed - a
##     replacement, a truncation, a rewrite - is re-read and re-parsed before
##     its projection is reused, so a cached established observation can never
##     outlive the receipt that established it.
##   * **Explicit incompleteness.** An unreadable or oversized receipt is
##     recorded as a finding rather than silently omitted, because "this
##     receipt could not be read" and "this attempt established nothing" are
##     different statements.
##
## The module performs the file reads and owns no assessment: it hands the
## parsed document to the caller's evaluator and caches only what it read.

import std/[json, os, strutils, tables, times]

from ironkeeper/service/jobs import pathsOf
from ironkeeper/storage/evidence import sha256Hex

const
  EvidenceReceiptLimitBytes* = 4 * 1024 * 1024
    ## The largest receipt the index will read, matching the incumbent
    ## terminal-receipt bound. A larger file is refused in named terms rather
    ## than parsed.

type
  ReceiptIdentity* = object
    ## What identifies one receipt file version, cheaply.
    present*: bool
    size*: int64
    modified*: int64
    inode*: uint64

  CachedReceipt = object
    ## One receipt version and the document parsed from it.
    identity: ReceiptIdentity
    digest: string
    document: JsonNode

  EvidenceIndex* = ref object
    ## The per-process index of receipts already read.
    ##
    ## The index is owned by the process and never written to disk: it is a
    ## cache of what was read, not a second record of what happened. A restart
    ## therefore rebuilds it from the durable receipts alone, and reconstructs
    ## the same selection because the receipts are the same.
    entries: Table[string, CachedReceipt]
    readsThisRefresh*: int
      ## Receipts actually read and parsed during the last refresh.
    reusedThisRefresh*: int
      ## Receipts served from the index during the last refresh.
    rebuildComplete*: bool
      ## False when at least one receipt could not be read this refresh.
    findings*: seq[string]
      ## The explicit reasons a receipt could not be indexed.

proc newEvidenceIndex*(): EvidenceIndex =
  ## A fresh index, empty of receipts.
  EvidenceIndex(entries: initTable[string, CachedReceipt](),
                readsThisRefresh: 0, reusedThisRefresh: 0,
                rebuildComplete: true, findings: @[])

proc beginRefresh*(index: EvidenceIndex) =
  ## Start one refresh: the per-refresh counters describe one pass, and the
  ## findings of the previous pass are not carried into this one.
  index.readsThisRefresh = 0
  index.reusedThisRefresh = 0
  index.rebuildComplete = true
  index.findings = @[]

proc receiptIdentity(path: string): ReceiptIdentity =
  ## The cheap identity of a receipt file, or an absent identity.
  result = ReceiptIdentity(present: false, size: 0, modified: 0, inode: 0)
  try:
    let info = getFileInfo(path, followSymlink = false)
    result.present = true
    result.size = info.size
    result.modified = toUnix(info.lastWriteTime)
    result.inode = uint64(info.id.file)
  except OSError, IOError:
    result.present = false

func sameIdentity(left, right: ReceiptIdentity): bool =
  ## Whether two identities name the same version of the same file.
  left.present == right.present and left.size == right.size and
    left.modified == right.modified and left.inode == right.inode

proc receiptPath*(stateDirectory, jobId: string): string =
  ## The path of one job's terminal receipt.
  pathsOf(stateDirectory, jobId).terminal

proc receiptDocument*(index: EvidenceIndex, stateDirectory, jobId: string):
                      tuple[ok: bool, node: JsonNode, reason: string] =
  ## The parsed terminal receipt of one job, read at most once per version.
  ##
  ## A receipt already read at its current identity is served from the index,
  ## so a repeated refresh of an unchanged history performs no parsing. A
  ## receipt whose identity changed is re-read: a projection is never reused
  ## across a replacement, so a cached established observation cannot outlive
  ## the receipt that established it.
  let path = receiptPath(stateDirectory, jobId)
  let identity = receiptIdentity(path)
  if not identity.present:
    index.entries.del(jobId)
    return (false, newJNull(), "no terminal receipt was published")
  let cached = index.entries.getOrDefault(jobId)
  if cached.identity.sameIdentity(identity) and not cached.document.isNil:
    inc index.reusedThisRefresh
    return (true, cached.document, "")
  if identity.size > int64(EvidenceReceiptLimitBytes):
    index.entries.del(jobId)
    index.rebuildComplete = false
    index.findings.add("the terminal receipt of " & jobId & " is larger than " &
      "the " & $EvidenceReceiptLimitBytes & "-byte bound, so it was not read")
    return (false, newJNull(), "the terminal receipt is larger than the bound")
  var bytes = ""
  try:
    bytes = readFile(path)
  except CatchableError, OSError, IOError:
    index.entries.del(jobId)
    index.rebuildComplete = false
    index.findings.add("the terminal receipt of " & jobId &
      " could not be read, so it was not indexed")
    return (false, newJNull(), "the terminal receipt could not be read")
  var document: JsonNode
  try:
    document = parseJson(bytes)
  except JsonParsingError:
    index.entries.del(jobId)
    index.rebuildComplete = false
    index.findings.add("the terminal receipt of " & jobId &
      " is not valid JSON, so it was not indexed")
    return (false, newJNull(), "the terminal receipt is not valid JSON")
  inc index.readsThisRefresh
  index.entries[jobId] = CachedReceipt(identity: identity,
    digest: sha256Hex(bytes), document: document)
  (true, document, "")

proc indexReport*(index: EvidenceIndex): JsonNode =
  ## What the index did during the last refresh, stated explicitly.
  ##
  ## The two counters are the measurement the retrieval bound rests on: an
  ## unchanged history reads nothing, and a refresh that had to read receipts
  ## says how many.
  result = newJObject()
  result["entries"] = newJInt(index.entries.len)
  result["receipts_read"] = newJInt(index.readsThisRefresh)
  result["receipts_reused"] = newJInt(index.reusedThisRefresh)
  result["reconstruction_complete"] = newJBool(index.rebuildComplete)
  var findings = newJArray()
  for finding in index.findings:
    findings.add newJString(finding)
  result["findings"] = findings
  result["scope"] = newJString("a per-process index of the receipts already " &
    "read; it is never written to disk, so a restart reconstructs it from the " &
    "durable receipts and selects the same evidence")
