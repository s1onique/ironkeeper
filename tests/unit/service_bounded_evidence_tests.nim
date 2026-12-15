## Witnesses for the bounded observation authority and the evidence index.
##
## Two properties are established here, both against the **production** paths:
##
##   BR01–BR15  one observation of one path is a single opened descriptor,
##              verified before it is read, bounded by the bytes actually
##              consumed, digested from exactly the accepted bytes, and never a
##              successful truncated prefix of an oversized document.
##   CA01–CA15  the evidence index conserves what it retains: the occupancy is
##              the sum of the retained versions, every removal goes through one
##              authority, and no disappearance-and-republication cycle leaks
##              accounting or orphans a last-use stamp.
##
## The in-flight growth witness (BR07) does not write a larger file and observe
## it twice: it grows the object **after** the descriptor was inspected and
## **before** its bytes are consumed, through the test-only pre-read seam. That
## is the boundary a "check the size, then read the name" reader cannot see.

import std/[json, os, posix, strutils]

import testkit

from ironkeeper/service/atomic import observeFile, readBounded, readJsonDocument,
  fokAbsent, fokPresent, fokTooLarge, fokUnobservable, setPreReadObserver
from ironkeeper/service/evidenceindex import newEvidenceIndex, beginRefresh,
  receiptDocument, receiptPath, residentBytes, indexReport, EvidenceIndex,
  EvidenceReceiptLimitBytes, IndexedReceiptEntryLimit, IndexedReceiptByteLimit
from ironkeeper/json/boundedread import setOpenObserver
from ironkeeper/service/state import ServiceConfig, initState, attachJobs,
  terminalReceipt, derivedInterpretationDocument
from ironkeeper/service/http import route
from ironkeeper/service/jobs import JobRecord, jsCompleted, publishRecord,
  pathsOf, TerminalReceiptLimitBytes
from ironkeeper/util/sha256 import sha256

const WorkingLimit = 4096
  ## The bound the observation witnesses use, so that "exactly the limit" and
  ## "one byte past the limit" are cheap to construct.

proc digestOf(text: string): string =
  ## The digest of a string, computed the way the observation authority
  ## computes it.
  sha256(text.toOpenArrayByte(0, text.len - 1))

proc signalHandler(signal: cint) {.noconv.} =
  ## A handler that does nothing at all: it lets a delivered signal interrupt a
  ## read instead of terminating the process.
  discard signal

proc installInterruptingHandler() =
  ## Install a `SIGALRM` handler **without** `SA_RESTART`.
  ##
  ## The flag matters: with `SA_RESTART` the kernel restarts an interrupted read
  ## by itself and the reader never sees `EINTR`, so a witness built on the
  ## default `signal()` semantics would pass without the reader handling
  ## anything at all.
  var action: SigAction
  action.sa_handler = signalHandler
  action.sa_flags = 0
  discard posix.sigemptyset(action.sa_mask)
  discard posix.sigaction(SIGALRM, action, nil)

proc makeFifo(path: string) =
  ## Create a FIFO at `path`. The observation witnesses never write to it.
  if posix.mkfifo(path.cstring, posix.Mode(0o600)) != 0:
    raise newException(IOError, "cannot create the FIFO " & path)

proc receiptPathOf(stateDirectory, jobId: string): string =
  ## The production derivation of one job's terminal receipt path.
  receiptPath(stateDirectory, jobId)

proc writeReceipt(stateDirectory, jobId, content: string) =
  ## Publish one terminal receipt for a job, at the path the service derives.
  let path = receiptPathOf(stateDirectory, jobId)
  createDir(parentDir(path))
  writeFile(path, content)

proc removeReceipt(stateDirectory, jobId: string) =
  ## Retire one terminal receipt.
  let path = receiptPathOf(stateDirectory, jobId)
  if fileExists(path):
    removeFile(path)

proc receiptBody(label: string, pad: int = 0): string =
  ## A valid receipt document of a chosen size.
  var document = %*{"job_id": label, "verdict": "incomplete", "padding": ""}
  document["padding"] = %newJString("p".repeat(pad))
  $document


proc runObservationWitnesses(t: TestSuite, work: string) =
  ## BR01–BR15: the bounded observation authority.
  # --- BR01: a path that names no file is absent, and nothing else -----------
  let absent = observeFile(work / "absent.json", WorkingLimit)
  t.checkEq("BR01 an absent path is absent", absent.kind, fokAbsent)
  t.checkEq("BR01 an absent path accepts no bytes", absent.acceptedBytes, 0)
  t.checkEq("BR01 an absent path has no digest", absent.digest, "")

  # --- BR02: an unobservable path is not absence ----------------------------
  # A regular file is used as a directory, so the open fails with `ENOTDIR`.
  # That is an access failure, not a statement that nothing was published.
  let notADirectory = work / "plain-file.json"
  writeFile(notADirectory, "{}")
  let unobservable = observeFile(notADirectory / "receipt.json", WorkingLimit)
  t.checkEq("BR02 an unobservable path is unobservable", unobservable.kind,
            fokUnobservable)
  t.check("BR02 an unobservable path is not reported as absence",
          unobservable.kind != fokAbsent)

  # --- BR03: an empty file is present, with zero accepted bytes -------------
  let empty = work / "empty.json"
  writeFile(empty, "")
  let emptyObserved = observeFile(empty, WorkingLimit)
  t.checkEq("BR03 an empty file is present", emptyObserved.kind, fokPresent)
  t.checkEq("BR03 an empty file accepts no bytes", emptyObserved.acceptedBytes, 0)
  t.checkEq("BR03 the digest of an empty file is the empty digest",
            emptyObserved.digest, digestOf(""))

  # --- BR04: a file of exactly the limit is accepted in full ----------------
  let exactBody = "a".repeat(WorkingLimit)
  let exact = work / "exact.json"
  writeFile(exact, exactBody)
  let exactObserved = observeFile(exact, WorkingLimit)
  t.checkEq("BR04 a file of exactly the limit is present", exactObserved.kind,
            fokPresent)
  t.checkEq("BR04 a file of exactly the limit is accepted in full",
            exactObserved.acceptedBytes, WorkingLimit)
  t.checkEq("BR04 the accepted bytes are the published bytes",
            exactObserved.text, exactBody)

  # --- BR05: one byte past the limit is too large, never a truncated prefix -
  let overLimit = work / "over.json"
  writeFile(overLimit, "b".repeat(WorkingLimit + 1))
  let overObserved = observeFile(overLimit, WorkingLimit)
  t.checkEq("BR05 a file one byte past the limit is too large",
            overObserved.kind, fokTooLarge)
  t.checkEq("BR05 an oversized file yields no truncated prefix",
            overObserved.text, "")
  t.check("BR05 an oversized file is not reported as absent",
          overObserved.kind != fokAbsent)

  # --- BR06: growth between two separate observations ----------------------
  let growing = work / "growing.json"
  writeFile(growing, "c".repeat(100))
  let first = observeFile(growing, WorkingLimit)
  writeFile(growing, "c".repeat(200))
  let second = observeFile(growing, WorkingLimit)
  t.checkEq("BR06 the first observation is the first version",
            first.acceptedBytes, 100)
  t.checkEq("BR06 the second observation is the second version",
            second.acceptedBytes, 200)

  # --- BR07: growth after the metadata inspection, before the read ---------
  # The object is grown past the bound **after** the descriptor has been
  # inspected and **before** its first byte is consumed. A reader that bounded
  # itself with a size taken before the read would accept the grown document;
  # the corrected reader refuses it.
  let inFlight = work / "in-flight.json"
  writeFile(inFlight, "d".repeat(64))
  setPreReadObserver(proc (path: string) =
    discard path
    writeFile(inFlight, "d".repeat(WorkingLimit + 512)))
  let inFlightObserved = observeFile(inFlight, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR07 a file grown in flight past the bound is too large",
            inFlightObserved.kind, fokTooLarge)
  t.checkEq("BR07 the in-flight growth yields no document",
            inFlightObserved.text, "")

  # The same boundary with a growth that stays **inside** the bound: the
  # observation is inconsistent with the object that was inspected, so it is
  # refused rather than accepted as a version of either size.
  let inFlightSmall = work / "in-flight-small.json"
  writeFile(inFlightSmall, "e".repeat(64))
  setPreReadObserver(proc (path: string) =
    discard path
    writeFile(inFlightSmall, "e".repeat(256)))
  let inFlightSmallObserved = observeFile(inFlightSmall, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR07 an in-flight growth inside the bound is not a consistent " &
            "observation", inFlightSmallObserved.kind, fokUnobservable)

  # --- BR08: a short read is not an error -----------------------------------
  # A document shorter than the buffer is the ordinary short-read case: the
  # reader asks for `limit + 1` bytes, receives fewer, meets end-of-file and
  # accepts exactly what was there.
  let shortBody = "f".repeat(37)
  let short = work / "short.json"
  writeFile(short, shortBody)
  let shortObserved = observeFile(short, WorkingLimit)
  t.checkEq("BR08 a short read is accepted", shortObserved.kind, fokPresent)
  t.checkEq("BR08 a short read accepts exactly the bytes that were there",
            shortObserved.acceptedBytes, 37)
  t.checkEq("BR08 a short read conserves the content", shortObserved.text,
            shortBody)

  # --- BR09: an interrupted read is retried, not reported as a failure ------
  # A `SIGALRM` is raised with a handler installed **without** `SA_RESTART`, so
  # the pending signal interrupts the read itself. A reader that treated every
  # negative result as an I/O error would report a document it could not read;
  # the corrected reader retries and accepts the document.
  let interrupted = work / "interrupted.json"
  let interruptedBody = "g".repeat(512)
  writeFile(interrupted, interruptedBody)
  installInterruptingHandler()
  setPreReadObserver(proc (path: string) =
    discard path
    discard posix.kill(posix.getpid(), SIGALRM))
  let interruptedObserved = observeFile(interrupted, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR09 an interrupted read is not a failure", interruptedObserved.kind,
            fokPresent)
  t.checkEq("BR09 the interrupted read is completed in full",
            interruptedObserved.acceptedBytes, interruptedBody.len)

  # --- BR10: a non-regular file is unobservable, not absent -----------------
  let directory = work / "a-directory"
  createDir(directory)
  let directoryObserved = observeFile(directory, WorkingLimit)
  t.checkEq("BR10 a directory is unobservable", directoryObserved.kind,
            fokUnobservable)

  # --- BR11: a final-component symlink is resolved by the descriptor --------
  # A symlink to a regular file is followed (the descriptor it names is the
  # object that is read and verified); a symlink to a non-regular object is
  # refused, because the opened object is not a regular file.
  let linkTarget = work / "link-target.json"
  writeFile(linkTarget, "{\"linked\": true}")
  let link = work / "link.json"
  discard posix.symlink(linkTarget.cstring, link.cstring)
  let linkObserved = observeFile(link, WorkingLimit)
  t.checkEq("BR11 a symlink to a regular file is observed", linkObserved.kind,
            fokPresent)
  t.checkEq("BR11 the symlink target's bytes are the accepted bytes",
            linkObserved.text, "{\"linked\": true}")
  let fifo = work / "fifo"
  makeFifo(fifo)
  let fifoLink = work / "fifo-link.json"
  discard posix.symlink(fifo.cstring, fifoLink.cstring)
  t.checkEq("BR11 a symlink to a FIFO is unobservable",
            observeFile(fifoLink, WorkingLimit).kind, fokUnobservable)
  t.checkEq("BR11 a FIFO itself is unobservable",
            observeFile(fifo, WorkingLimit).kind, fokUnobservable)



  # --- BR12: a pathname replacement cannot substitute a second object -------
  # The path is rewritten between the moment it is named and the moment it is
  # opened. The observation must consist of **one** open: the bytes accepted and
  # the digest published are those of the object that open returned, and no
  # second open of the name can substitute another object into the observation.
  let substituted = work / "substituted.json"
  writeFile(substituted, "first-version")
  var opens = 0
  setOpenObserver(proc (path: string) =
    discard path
    inc opens
    writeFile(substituted, "second-version"))
  let substitutedObserved = observeFile(substituted, WorkingLimit)
  setOpenObserver(nil)
  t.checkEq("BR12 the observation opens the path exactly once", opens, 1)
  t.checkEq("BR12 the accepted bytes are the opened object's bytes",
            substitutedObserved.text, "second-version")
  t.checkEq("BR12 the digest is the digest of the accepted bytes",
            substitutedObserved.digest, digestOf("second-version"))

  # --- BR13: the digest is computed over exactly the accepted bytes ---------
  let digestBody = "{\"receipt\": \"preserved\"}\n"
  let digestFile = work / "digest.json"
  writeFile(digestFile, digestBody)
  let digestObserved = observeFile(digestFile, WorkingLimit)
  t.checkEq("BR13 the accepted byte count is the document size",
            digestObserved.acceptedBytes, digestBody.len)
  t.checkEq("BR13 the digest equals the digest of the accepted bytes",
            digestObserved.digest, digestOf(digestBody))
  t.checkEq("BR13 the accepted byte count matches the digest input",
            digestObserved.text.len, digestObserved.acceptedBytes)

  # --- BR14: invalid JSON inside the bound is refused, not presented --------
  let invalid = work / "invalid.json"
  writeFile(invalid, "{\"a\": ")
  let invalidRead = readJsonDocument(invalid, WorkingLimit)
  t.check("BR14 invalid JSON is refused", not invalidRead.ok)
  t.check("BR14 the refusal names the strict reader",
          invalidRead.reason.contains("strict reader"))
  # The bytes are nevertheless observable: the document was read, and what it
  # says is a separate question from whether it could be read.
  t.checkEq("BR14 the bytes of an invalid document are observable",
            observeFile(invalid, WorkingLimit).kind, fokPresent)

  # --- BR15: a large historical receipt is retained without truncation ------
  let largeBody = receiptBody("large", pad = 1024 * 1024)
  let large = work / "large-receipt.json"
  writeFile(large, largeBody)
  let largeObserved = observeFile(large, EvidenceReceiptLimitBytes)
  t.checkEq("BR15 a megabyte-scale receipt is present", largeObserved.kind,
            fokPresent)
  t.checkEq("BR15 the whole receipt is accepted", largeObserved.acceptedBytes,
            largeBody.len)
  t.checkEq("BR15 the receipt is not truncated", largeObserved.text.len,
            largeBody.len)
  t.checkEq("BR15 the digest is of the whole receipt", largeObserved.digest,
            digestOf(largeBody))
  # The same document through the read-only wrapper the service uses.
  let largeRead = readBounded(large, EvidenceReceiptLimitBytes)
  t.check("BR15 the bounded reader accepts the receipt", largeRead.ok)
  t.checkEq("BR15 the bounded reader conserves the receipt",
            largeRead.text.len, largeBody.len)

proc accountingIsConserved(index: EvidenceIndex, expectedEntries: int,
                           expectedBytes: int): bool =
  ## The conservation the index must satisfy, read from its published report.
  let report = indexReport(index)
  report["entries"].getInt == expectedEntries and
    report["tracked_entries"].getInt == expectedEntries and
    report["resident_bytes"].getInt == expectedBytes and
    report["resident_bytes"].getInt == residentBytes(index) and
    report["resident_bytes"].getInt >= 0 and
    report["entries"].getInt <= IndexedReceiptEntryLimit and
    report["resident_bytes"].getInt <= IndexedReceiptByteLimit

proc runIndexWitnesses(t: TestSuite, work: string) =
  ## CA01–CA15: the accounting of the evidence index.
  let stateDirectory = work / "state"
  createDir(stateDirectory)
  let index = newEvidenceIndex()

  # --- CA01: an insertion accounts for exactly the accepted bytes -----------
  let bodyA = receiptBody("job-a", pad = 64)
  writeReceipt(stateDirectory, "job-a", bodyA)
  index.beginRefresh()
  let inserted = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA01 a published receipt is read", inserted.ok)
  t.check("CA01 the insertion accounts for exactly the accepted bytes",
          accountingIsConserved(index, 1, bodyA.len))
  t.checkEq("CA01 the receipt is read once", index.readsThisRefresh, 1)

  # --- CA02: a reuse reads nothing and accounts for nothing new ------------
  index.beginRefresh()
  let reused = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA02 an unchanged receipt is still served", reused.ok)
  t.checkEq("CA02 the reuse reads nothing", index.readsThisRefresh, 0)
  t.checkEq("CA02 the reuse serves the receipt", index.reusedThisRefresh, 1)
  t.check("CA02 the reuse accounts for exactly the accepted bytes",
          accountingIsConserved(index, 1, bodyA.len))

  # --- CA03/CA04: replacement with a larger and then a smaller document ----
  # The replacement is written through a new inode, so the identity changes
  # even when the modification time would not.
  let bodyALarge = receiptBody("job-a-large", pad = 4096)
  removeReceipt(stateDirectory, "job-a")
  writeReceipt(stateDirectory, "job-a", bodyALarge)
  index.beginRefresh()
  let replacedLarger = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA03 the larger replacement is read", replacedLarger.ok)
  t.check("CA03 the larger replacement replaces the accounting",
          accountingIsConserved(index, 1, bodyALarge.len))

  let bodyASmall = receiptBody("job-a-small", pad = 8)
  removeReceipt(stateDirectory, "job-a")
  writeReceipt(stateDirectory, "job-a", bodyASmall)
  index.beginRefresh()
  let replacedSmaller = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA04 the smaller replacement is read", replacedSmaller.ok)
  t.check("CA04 the smaller replacement replaces the accounting",
          accountingIsConserved(index, 1, bodyASmall.len))

  # --- CA05: a cached receipt that becomes absent is retired completely ----
  removeReceipt(stateDirectory, "job-a")
  index.beginRefresh()
  let gone = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA05 an absent receipt is not served", not gone.ok)
  t.check("CA05 absence retires the entry and its stamp",
          accountingIsConserved(index, 0, 0))

  # --- CA06: a cached receipt that becomes unobservable --------------------
  # A directory in the receipt's place is present but is not a document.
  writeReceipt(stateDirectory, "job-a", bodyASmall)
  index.beginRefresh()
  discard index.receiptDocument(stateDirectory, "job-a")
  removeReceipt(stateDirectory, "job-a")
  createDir(receiptPathOf(stateDirectory, "job-a"))
  index.beginRefresh()
  let obscured = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA06 an unobservable receipt is not served", not obscured.ok)
  t.check("CA06 unobservability retires the retained version",
          accountingIsConserved(index, 0, 0))
  removeDir(receiptPathOf(stateDirectory, "job-a"))

  # --- CA07: a cached receipt that becomes invalid JSON --------------------
  writeReceipt(stateDirectory, "job-a", bodyASmall)
  index.beginRefresh()
  discard index.receiptDocument(stateDirectory, "job-a")
  removeReceipt(stateDirectory, "job-a")
  writeReceipt(stateDirectory, "job-a", "{\"broken\": ")
  index.beginRefresh()
  let invalid = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA07 an invalid receipt is not served", not invalid.ok)
  t.check("CA07 an invalid receipt retires the retained version",
          accountingIsConserved(index, 0, 0))

  # --- CA08: a cached receipt that becomes oversized ----------------------
  removeReceipt(stateDirectory, "job-a")
  writeReceipt(stateDirectory, "job-a", bodyASmall)
  index.beginRefresh()
  discard index.receiptDocument(stateDirectory, "job-a")
  removeReceipt(stateDirectory, "job-a")
  let oversizedBody = "{\"padding\": \"" &
    "q".repeat(EvidenceReceiptLimitBytes) & "\"}"
  writeReceipt(stateDirectory, "job-a", oversizedBody)
  index.beginRefresh()
  let oversized = index.receiptDocument(stateDirectory, "job-a")
  t.check("CA08 an oversized receipt is not served", not oversized.ok)
  t.checkEq("CA08 the oversized refusal names the bound", oversized.reason,
            "the terminal receipt is larger than the bound")
  t.check("CA08 an oversized receipt retires the retained version",
          accountingIsConserved(index, 0, 0))
  removeReceipt(stateDirectory, "job-a")

  # --- CA09: repeated disappearance and republication -----------------------
  # This is the cycle the review named: publish, cache, remove, refresh,
  # republish, refresh. Enough cycles are run that a cumulative leak would be
  # unmistakable rather than arguable, and the conservation is asserted after
  # every single step.
  let cycleBody = receiptBody("job-cycle", pad = 2048)
  var cycleConserved = true
  for cycle in 1 .. 40:
    writeReceipt(stateDirectory, "job-cycle", cycleBody)
    index.beginRefresh()
    let published = index.receiptDocument(stateDirectory, "job-cycle")
    if not published.ok or
       not accountingIsConserved(index, 1, cycleBody.len):
      cycleConserved = false
      break
    removeReceipt(stateDirectory, "job-cycle")
    index.beginRefresh()
    let unpublished = index.receiptDocument(stateDirectory, "job-cycle")
    if unpublished.ok or not accountingIsConserved(index, 0, 0):
      cycleConserved = false
      break
    discard cycle
  t.check("CA09 forty disappearance-and-republication cycles leak no accounting",
          cycleConserved)

  # --- CA10: entry-count eviction ------------------------------------------
  let countEntryLimit = IndexedReceiptEntryLimit
  for ordinal in 0 ..< countEntryLimit + 8:
    writeReceipt(stateDirectory, "job-count-" & $ordinal,
                 receiptBody("job-count-" & $ordinal, pad = 16))
  index.beginRefresh()
  for ordinal in 0 ..< countEntryLimit + 8:
    discard index.receiptDocument(stateDirectory, "job-count-" & $ordinal)
  let countReport = indexReport(index)
  t.check("CA10 the entry count stays inside its limit",
          countReport["entries"].getInt <= countEntryLimit)
  t.checkEq("CA10 the stamp count equals the entry count",
            countReport["tracked_entries"].getInt,
            countReport["entries"].getInt)
  t.check("CA10 the entry-count eviction accounts for exactly what it retains",
          countReport["resident_bytes"].getInt == residentBytes(index) and
            countReport["resident_bytes"].getInt >= 0)



proc runByteBudgetWitnesses(t: TestSuite, work: string) =
  ## CA11–CA15: the byte budget, the recency policy, reconstruction and the
  ## absence of stale accounting.
  let stateDirectory = work / "state-byte"
  createDir(stateDirectory)
  let index = newEvidenceIndex()

  # Each receipt is nearly the whole per-receipt bound, so eighteen of them
  # cannot all be retained inside the byte budget: the budget is reached before
  # the roster is read.
  let perReceipt = EvidenceReceiptLimitBytes - 8192
  let roster = 18
  for ordinal in 0 ..< roster:
    writeReceipt(stateDirectory, "job-byte-" & $ordinal,
                 receiptBody("job-byte-" & $ordinal, pad = perReceipt))
  index.beginRefresh()
  for ordinal in 0 ..< roster:
    discard index.receiptDocument(stateDirectory, "job-byte-" & $ordinal)
  let byteReport = indexReport(index)
  t.check("CA11 the retained bytes stay inside the byte budget",
          byteReport["resident_bytes"].getInt <= IndexedReceiptByteLimit)
  t.check("CA11 the byte eviction accounts for exactly what it retains",
          byteReport["resident_bytes"].getInt == residentBytes(index))
  t.checkEq("CA11 the stamp count equals the entry count after byte eviction",
            byteReport["tracked_entries"].getInt,
            byteReport["entries"].getInt)
  t.check("CA11 the byte budget evicted something",
          byteReport["entries"].getInt < roster)

  # --- CA12: a recently reused entry survives the next eviction ------------
  # The last receipt inserted is the most recently used, so it must still be
  # served from the index (no read) while an older one is re-read.
  index.beginRefresh()
  let servedFromIndex = index.receiptDocument(stateDirectory,
                                              "job-byte-" & $(roster - 1))
  t.check("CA12 the most recently used entry is still served",
          servedFromIndex.ok)
  t.checkEq("CA12 the reuse is a cache hit, not a read", index.readsThisRefresh, 0)
  t.checkEq("CA12 the reuse is counted", index.reusedThisRefresh, 1)

  # --- CA13: historical selection stays correct after eviction -------------
  # An evicted receipt is re-read from the durable evidence and produces the
  # same selection: eviction costs a read, never an answer.
  index.beginRefresh()
  let evictedAgain = index.receiptDocument(stateDirectory, "job-byte-0")
  t.check("CA13 an evicted receipt is still selectable", evictedAgain.ok)
  t.checkEq("CA13 the evicted receipt is re-read rather than remembered",
            index.readsThisRefresh, 1)
  t.check("CA13 the re-read document is the published one",
          evictedAgain.ok and evictedAgain.node.kind == JObject and
            evictedAgain.node["job_id"].getStr == "job-byte-0")

  # --- CA14: reconstruction after a control-plane restart ------------------
  # A new index has no memory of the process that read before it, and rebuilds
  # the same selection from the same durable receipts.
  let rebuilt = newEvidenceIndex()
  rebuilt.beginRefresh()
  let reconstructed = rebuilt.receiptDocument(stateDirectory, "job-byte-3")
  t.check("CA14 a fresh index reconstructs the selection", reconstructed.ok)
  t.checkEq("CA14 the reconstruction reads the receipt", rebuilt.readsThisRefresh,
            1)
  t.check("CA14 the reconstruction accounts for exactly what it retains",
          residentBytes(rebuilt) > 0 and
            indexReport(rebuilt)["resident_bytes"].getInt ==
              residentBytes(rebuilt))
  t.checkEq("CA14 the reconstruction conserves the stamp count",
            indexReport(rebuilt)["tracked_entries"].getInt,
            indexReport(rebuilt)["entries"].getInt)

  # --- CA15: no stale accounting and no orphaned stamp --------------------
  let finalReport = indexReport(index)
  t.check("CA15 the retained bytes equal the sum of the retained versions",
          finalReport["resident_bytes"].getInt == residentBytes(index))
  t.checkEq("CA15 no stamp outlives its entry",
            finalReport["tracked_entries"].getInt,
            finalReport["entries"].getInt)
  t.check("CA15 the retained bytes are not negative",
          finalReport["resident_bytes"].getInt >= 0)

proc runServiceBoundaryWitnesses(t: TestSuite, work: string) =
  ## The same observation states, taken through the **service retrieval
  ## boundary** rather than through the helpers: `terminalReceipt` and
  ## `derivedInterpretationDocument` are what the HTTP and RPC routes call.
  let directory = work / "state-service"
  createDir(directory)
  let jobId = "job-20261215T000000Z-0001"
  doAssert publishRecord(directory, JobRecord(jobId: jobId, state: jsCompleted))
  var service = initState(ServiceConfig(stateDirectory: directory))
  attachJobs(service)
  let paths = pathsOf(directory, jobId)

  # --- absent ---------------------------------------------------------------
  let absent = service.terminalReceipt(jobId)
  t.check("SB01 an absent receipt is not served", not absent.ok)
  t.checkEq("SB01 an absent receipt is named absent", absent.reason,
            "no_terminal_receipt")

  # --- empty ----------------------------------------------------------------
  writeFile(paths.terminal, "")
  t.checkEq("SB02 an empty receipt is not reported as never published",
            service.terminalReceipt(jobId).reason, "receipt_empty")

  # --- unobservable ---------------------------------------------------------
  removeFile(paths.terminal)
  createDir(paths.terminal)
  t.checkEq("SB03 an unobservable receipt is not reported as absent",
            service.terminalReceipt(jobId).reason, "receipt_unobservable")
  removeDir(paths.terminal)

  # --- too large ------------------------------------------------------------
  writeFile(paths.terminal, "{\"padding\": \"" &
    "z".repeat(TerminalReceiptLimitBytes) & "\"}")
  t.checkEq("SB04 an oversized receipt is named too large",
            service.terminalReceipt(jobId).reason, "receipt_too_large")
  t.checkEq("SB05 an oversized receipt never establishes a derived binding",
            service.derivedInterpretationDocument(jobId).reason,
            "receipt_too_large")

  # --- present --------------------------------------------------------------
  writeFile(paths.terminal, "{\"job_id\": \"x\", \"verdict\": \"incomplete\"}\n")
  t.check("SB06 a present receipt is served", service.terminalReceipt(jobId).ok)
  let derivedAbsent = service.derivedInterpretationDocument(jobId)
  t.checkEq("SB07 an unpublished interpretation is reported as absent",
            derivedAbsent.document["state"].getStr, "absent")

  # --- an unobservable interpretation is not an absent one ------------------
  let derivedPath = paths.root / "interpretation.json"
  createDir(derivedPath)
  t.checkEq("SB08 an unobservable interpretation is not reported as absent",
            service.derivedInterpretationDocument(jobId).document["state"].getStr,
            "unobservable")
  removeDir(derivedPath)

  # --- a malformed interpretation is not an absent one ---------------------
  writeFile(derivedPath, "{\"broken\": ")
  t.checkEq("SB09 a malformed interpretation is not reported as absent",
            service.derivedInterpretationDocument(jobId).document["state"].getStr,
            "malformed")

  # --- an unobservable receipt never establishes a binding -----------------
  removeFile(paths.terminal)
  createDir(paths.terminal)
  t.checkEq("SB10 an unobservable receipt never establishes a derived binding",
            service.derivedInterpretationDocument(jobId).reason,
            "receipt_unobservable")
  removeDir(paths.terminal)

  # --- the same states, at the HTTP route that renders them ----------------
  # `route` is the function the listener calls for every dashboard request, so
  # these are the responses an operator's browser would receive.
  writeFile(paths.terminal, "{\"padding\": \"" &
    "z".repeat(TerminalReceiptLimitBytes) & "\"}")
  let oversizedReceipt = route(service, "/api/v1/diagnostics/" & jobId & "/receipt")
  t.checkEq("SB11 the receipt route refuses an oversized receipt", 
            oversizedReceipt.status, 404)
  t.checkContains("SB11 the receipt route names the oversized state",
                  oversizedReceipt.body, "receipt_too_large")
  let oversizedDerived =
    route(service, "/api/v1/diagnostics/" & jobId & "/interpretation")
  t.checkEq("SB12 the interpretation route refuses an unreadable receipt",
            oversizedDerived.status, 404)
  t.checkContains("SB12 the interpretation route names the unreadable receipt",
                  oversizedDerived.body, "receipt_too_large")

  removeReceipt(directory, jobId)
  let absentReceipt = route(service, "/api/v1/diagnostics/" & jobId & "/receipt")
  t.checkEq("SB13 the receipt route refuses an absent receipt",
            absentReceipt.status, 404)
  t.checkContains("SB13 the receipt route names the absence",
                  absentReceipt.body, "no_terminal_receipt")

  # A successful receipt projection is served byte for byte, so a reader can
  # compare the bounded dashboard excerpt with the evidence it summarised.
  let receiptBody = "{\"job_id\": \"" & jobId & "\", \"verdict\": \"incomplete\"}\n"
  writeFile(paths.terminal, receiptBody)
  let servedReceipt = route(service, "/api/v1/diagnostics/" & jobId & "/receipt")
  t.checkEq("SB14 a present receipt is served with 200", servedReceipt.status, 200)
  t.checkEq("SB14 the served receipt is the preserved bytes", servedReceipt.body,
            receiptBody)

proc runSuite*(): int =
  ## The suite of bounded-observation and index-accounting witnesses.
  var t = newTestSuite("service-bounded-evidence")
  let work = uniqueTempDir("ironkeeper-bounded-evidence")
  runObservationWitnesses(t, work)
  runIndexWitnesses(t, work)
  runByteBudgetWitnesses(t, work)
  runServiceBoundaryWitnesses(t, work)
  t.finish()

when isMainModule:
  quit(runSuite())
