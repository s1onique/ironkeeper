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
from ironkeeper/service/atomic import observeFile, fokAbsent, fokPresent,
  fokTooLarge, fokUnobservable
from ironkeeper/json/boundedread import ObjectIdentity
from ironkeeper/storage/evidence import sha256Hex

const
  EvidenceReceiptLimitBytes* = 4 * 1024 * 1024
    ## The largest receipt the index will read, matching the incumbent
    ## terminal-receipt bound. A larger file is refused in named terms rather
    ## than parsed.
  IndexedReceiptEntryLimit* = 64
    ## The largest number of parsed receipts the index retains at once.
    ##
    ## Chosen against the evidence the fleet actually produces: the registry
    ## holds a handful of terminal receipts, the largest admissible receipt is
    ## the 4 MiB bound, and the largest witness roster (2,048 events) is a small
    ## fraction of one receipt. Sixty-four entries therefore cover the whole
    ## expected history several times over while bounding the process to a
    ## known multiple of one receipt.
  IndexedReceiptByteLimit* = 64 * 1024 * 1024
    ## The largest number of receipt bytes the index retains at once.
    ##
    ## `IndexedReceiptEntryLimit` multiplied by the receipt bound would allow
    ## 256 MiB, which is more than the retention is worth: the bytes are a
    ## parsed copy of durable evidence, so exceeding this budget costs a re-read,
    ## never a lost receipt. Sixteen maximum-size receipts fit; the expected
    ## history is far smaller.


type
  ReceiptPresence* = enum
    receiptAbsent
      ## The path names no file: a receipt that was never published, as
      ## distinct from a receipt this process merely could not observe.
    receiptUnobservable
      ## The receipt may exist, but its metadata could not be read. This is not
      ## absence: it fails closed rather than serving a possibly stale version.
    receiptPresent
      ## The receipt exists and its metadata was read.
  ReceiptIdentity* = object
    ## What identifies one receipt file version, cheaply but strongly: the
    ## declared size, the inode and the modification time to sub-second
    ## precision. A whole-second modification time cannot distinguish an
    ## in-place rewrite of the same size within the same second, so the
    ## sub-second component is load-bearing.
    presence*: ReceiptPresence
    size*: int64
    modifiedSeconds*: int64
    modifiedNanos*: int32
    inode*: uint64

  CachedReceipt = object
    ## One receipt version and the document parsed from it.
    identity: ReceiptIdentity
    digest: string
    bytes: int
      ## The accepted byte count of this version. It is the **only** record of
      ## what the index retains for this receipt, so the byte occupancy of the
      ## index is the sum of this field over the entries and cannot drift away
      ## from them.
    document: JsonNode

  EvidenceIndex* = ref object
    ## The per-process index of receipts already read.
    ##
    ## The index is owned by the process and never written to disk: it is a
    ## cache of what was read, not a second record of what happened. A restart
    ## therefore rebuilds it from the durable receipts alone, and reconstructs
    ## the same selection because the receipts are the same.
    entries: Table[string, CachedReceipt]
    touched: Table[string, uint64]
      ## The last-use stamp of each retained receipt, used only to choose an
      ## eviction candidate. The stamps are retention metadata, not evidence.
      ##
      ## Its keys are the keys of `entries` and nothing else: a stamp for a
      ## receipt that is no longer retained is an orphan, and an orphan makes the
      ## eviction order describe a history the index does not hold.
    clock: uint64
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
                touched: initTable[string, uint64](),
                clock: 0,
                readsThisRefresh: 0, reusedThisRefresh: 0,
                rebuildComplete: true, findings: @[])

proc residentBytes*(index: EvidenceIndex): int =
  ## The accepted bytes currently retained.
  ##
  ## The value is **derived** from the retained entries rather than maintained
  ## beside them. A counter that is decremented by every removal path is a
  ## counter that some path eventually forgets to decrement, and the drift then
  ## shows up as an index that rejects evidence it has room for. Summing the
  ## entries makes the conservation `occupied == sum(entry.acceptedBytes)` true
  ## by construction.
  result = 0
  for _, entry in index.entries:
    result += entry.bytes

proc forgetReceipt(index: EvidenceIndex, jobId: string): bool =
  ## Forget one retained receipt version, and forget everything retained
  ## *about* it.
  ##
  ## This is the **single removal authority** of the index. Every path that
  ## stops retaining a receipt - absence, unobservability, an invalid document,
  ## an oversized document, a replacement and an eviction - goes through it, so
  ## there is one place where the retained state is retired and no second,
  ## partially independent implementation can leak a stamp or an entry.
  ##
  ## Returns whether anything was retained for `jobId`.
  result = index.entries.hasKey(jobId) or index.touched.hasKey(jobId)
  index.entries.del(jobId)
  index.touched.del(jobId)

proc beginRefresh*(index: EvidenceIndex) =
  ## Start one refresh: the per-refresh counters describe one pass, and the
  ## findings of the previous pass are not carried into this one.
  index.readsThisRefresh = 0
  index.reusedThisRefresh = 0
  index.rebuildComplete = true
  index.findings = @[]

proc receiptIdentity(path: string): ReceiptIdentity =
  ## The cheap but strong identity of a receipt file: size, inode and the
  ## modification time to sub-second precision, or an explicit absence.
  ##
  ## A metadata read that fails for any reason other than "the path names no
  ## file" is reported as `receiptUnobservable`, never as absence: not being
  ## able to look is a different statement from having looked and found nothing.
  result = ReceiptIdentity(presence: receiptAbsent)
  try:
    let info = getFileInfo(path, followSymlink = false)
    result.presence = receiptPresent
    result.size = info.size
    result.modifiedSeconds = toUnix(info.lastWriteTime)
    result.modifiedNanos = int32(nanosecond(info.lastWriteTime))
    result.inode = uint64(info.id.file)
  except OSError as error:
    # ENOENT ("no such file") is absence; every other errno (a permission
    # denial, a read error) is unobservability, not absence.
    result.presence = if int(error.errorCode) == 2: receiptAbsent
                      else: receiptUnobservable
  except IOError:
    result.presence = receiptUnobservable

func sameIdentity(left, right: ReceiptIdentity): bool =
  ## Whether two identities name the same version of the same file. Two
  ## identities that are not both `receiptPresent` never match: an unobservable
  ## receipt must not be satisfied from the index.
  left.presence == receiptPresent and right.presence == receiptPresent and
    left.size == right.size and
    left.modifiedSeconds == right.modifiedSeconds and
    left.modifiedNanos == right.modifiedNanos and left.inode == right.inode

proc receiptPath*(stateDirectory, jobId: string): string =
  ## The path of one job's terminal receipt.
  pathsOf(stateDirectory, jobId).terminal

func identityOfObject(observed: ObjectIdentity): ReceiptIdentity =
  ## The receipt identity of an object this process actually **read**.
  ##
  ## The values come from the descriptor that produced the bytes, not from a
  ## second look at the pathname. That is the whole point: a cached entry built
  ## from the name could describe one object's metadata beside another object's
  ## bytes when a different object is moved onto the former pathname between the
  ## two observations.
  ReceiptIdentity(presence: receiptPresent,
                  size: observed.size,
                  modifiedSeconds: observed.modifiedNanos div 1_000_000_000,
                  modifiedNanos: int32(observed.modifiedNanos mod 1_000_000_000),
                  inode: observed.inode)

proc readBoundedReceipt(path: string, limit: int):
    tuple[ok, oversized, unobservable, absent: bool, bytes, digest: string,
          identity: ObjectIdentity] =
  ## Read one receipt under the incumbent bounded observation.
  ##
  ## The reader is `atomic.observeFile`, not a second implementation: the path is
  ## opened once, the opened descriptor is verified to be a regular file, at most
  ## `limit + 1` bytes are consumed from that descriptor, and the digest the
  ## index records is computed from exactly the bytes that were accepted.
  ##
  ## The four outcomes stay distinct because they are different statements:
  ## the receipt was never published, the receipt could not be observed, the
  ## receipt is larger than the bound, or the receipt's bytes were read.
  ##
  ## The **descriptor-bound identity** of the object that yielded the bytes is
  ## returned with them, so that the caller records the object it read instead of
  ## a separate look at the name.
  result = (false, false, false, false, "", "", ObjectIdentity())
  let observed = observeFile(path, limit)
  case observed.kind
  of fokPresent:
    result.ok = true
    result.bytes = observed.text
    result.digest = observed.digest
    result.identity = observed.identity
  of fokAbsent:
    result.absent = true
  of fokTooLarge:
    result.oversized = true
  of fokUnobservable:
    result.unobservable = true

proc unindexed(index: EvidenceIndex, jobId, finding, reason: string):
    tuple[ok: bool, node: JsonNode, reason: string] =
  ## Record why one receipt was not indexed, in the same terms the caller
  ## receives. The cached version is dropped: a version that could not be
  ## revalidated must not later be served as current.
  discard index.forgetReceipt(jobId)
  index.rebuildComplete = false
  index.findings.add(finding)
  (false, newJNull(), reason)

proc evictToBounds(index: EvidenceIndex, keep: string) =
  ## Forget the least-recently-used receipts until the index is inside both of
  ## its budgets.
  ##
  ## Eviction forgets a parsed copy and nothing else: no durable receipt is
  ## deleted, altered or moved, so the next refresh re-reads it, selects the
  ## same evidence and produces the same projection. The receipt just read is
  ## never a candidate, so a bounded cache can always answer for what it was
  ## asked to serve.
  while index.entries.len > IndexedReceiptEntryLimit or
        index.residentBytes > IndexedReceiptByteLimit:
    var oldestKey = ""
    var oldestStamp = high(uint64)
    for key, stamp in index.touched:
      if key != keep and index.entries.hasKey(key) and stamp < oldestStamp:
        oldestStamp = stamp
        oldestKey = key
    if oldestKey.len == 0:
      break
    discard index.forgetReceipt(oldestKey)


proc receiptDocument*(index: EvidenceIndex, stateDirectory, jobId: string):
                      tuple[ok: bool, node: JsonNode, reason: string] =
  ## The parsed terminal receipt of one job, read at most once per version.
  ##
  ## A receipt is served from the index only when its file identity still
  ## matches, and the identity includes the sub-second modification time, so an
  ## in-place rewrite of the same size within the same second is re-read rather
  ## than served stale. A receipt whose metadata cannot be observed is never
  ## served from the index: unobservability fails closed instead of presenting a
  ## possibly stale projection as current.
  let path = receiptPath(stateDirectory, jobId)
  let identity = receiptIdentity(path)
  case identity.presence
  of receiptAbsent:
    # A receipt that is no longer there retires everything the index retained
    # for it, through the single removal authority. Deleting the entry alone
    # would leave its stamp behind and its bytes counted, so a
    # disappearance-and-republication cycle would drift upwards for ever.
    discard index.forgetReceipt(jobId)
    return (false, newJNull(), "no terminal receipt was published")
  of receiptUnobservable:
    return index.unindexed(jobId,
      "the metadata of the terminal receipt of " & jobId &
        " could not be observed, so it was not served from the index",
      "the terminal receipt metadata could not be observed")
  of receiptPresent:
    discard
  let cached = index.entries.getOrDefault(jobId)
  if cached.identity.sameIdentity(identity) and not cached.document.isNil:
    inc index.reusedThisRefresh
    # A reuse is a use: it moves the entry to the most-recently-used end, so the
    # eviction order reflects what the service actually serves.
    inc index.clock
    index.touched[jobId] = index.clock
    return (true, cached.document, "")
  if identity.size > int64(EvidenceReceiptLimitBytes):
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId & " is larger than the " &
        $EvidenceReceiptLimitBytes & "-byte bound, so it was not read",
      "the terminal receipt is larger than the bound")
  let read = readBoundedReceipt(path, EvidenceReceiptLimitBytes)
  if read.absent:
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId &
        " disappeared while it was being read, so it was not indexed",
      "no terminal receipt was published")
  if read.unobservable:
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId &
        " could not be read, so it was not indexed",
      "the terminal receipt could not be read")
  if read.oversized:
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId & " grew past the " &
        $EvidenceReceiptLimitBytes & "-byte bound while it was read, so it " &
        "was not indexed",
      "the terminal receipt is larger than the bound")
  # Reconcile what was read against the object it was read from. The size is taken
  # from the **descriptor** that produced the bytes, not from the pathname, so a
  # replacement that moved the name between the two observations cannot make this
  # read look consistent when it is not.
  let accepted = identityOfObject(read.identity)
  let after = receiptIdentity(path)
  if not after.sameIdentity(identity) or
     int64(read.bytes.len) != accepted.size:
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId &
        " changed while it was being read, so it was not indexed this refresh",
      "the terminal receipt changed while it was being read")
  var document: JsonNode
  try:
    document = parseJson(read.bytes)
  except JsonParsingError:
    return index.unindexed(jobId,
      "the terminal receipt of " & jobId &
        " is not valid JSON, so it was not indexed",
      "the terminal receipt is not valid JSON")
  inc index.readsThisRefresh
  # A replacement passes through the removal authority first, so the retained
  # state of the previous version is retired before the new one is recorded. The
  # digest is the one computed from exactly the bytes that were accepted.
  discard index.forgetReceipt(jobId)
  inc index.clock
  index.touched[jobId] = index.clock
  index.entries[jobId] = CachedReceipt(identity: accepted,
    digest: read.digest, document: document, bytes: read.bytes.len)
  index.evictToBounds(jobId)
  (true, document, "")

proc indexReport*(index: EvidenceIndex): JsonNode =
  ## What the index did during the last refresh, stated explicitly.
  ##
  ## The two counters are the measurement the retrieval bound rests on: an
  ## unchanged history reads nothing, and a refresh that had to read receipts
  ## says how many.
  result = newJObject()
  result["entries"] = newJInt(index.entries.len)
  result["entry_limit"] = newJInt(IndexedReceiptEntryLimit)
  result["resident_bytes"] = newJInt(index.residentBytes)
  result["byte_limit"] = newJInt(IndexedReceiptByteLimit)
  # The number of retained last-use stamps. It is published because the eviction
  # order is derived from them: a stamp that outlives its entry is an orphan, and
  # an orphan is exactly what makes a cache appear fuller than it is. Publishing
  # both counts lets a reader see the conservation instead of trusting it.
  result["tracked_entries"] = newJInt(index.touched.len)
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
