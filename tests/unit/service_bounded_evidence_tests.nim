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

import std/[json, os, posix, strutils, times]

import testkit

from ironkeeper/service/atomic import observeFile, readBounded, readJsonDocument,
  fokAbsent, fokPresent, fokTooLarge, fokUnobservable, setPreReadObserver
from ironkeeper/service/evidenceindex import newEvidenceIndex, beginRefresh,
  receiptDocument, receiptPath, residentBytes, indexReport, EvidenceIndex,
  EvidenceReceiptLimitBytes, IndexedReceiptEntryLimit, IndexedReceiptByteLimit
from ironkeeper/json/boundedread import setOpenObserver, setMidReadObserver,
  setInterruptedReads, setFailedReads, interruptedReadsRemaining
from ironkeeper/service/state import ServiceConfig, initState, attachJobs,
  terminalReceipt, derivedInterpretationDocument
from ironkeeper/service/http import route
from ironkeeper/service/jobs import JobRecord, jsCompleted, publishRecord,
  pathsOf, TerminalReceiptLimitBytes
from ironkeeper/util/sha256 import sha256
from ironkeeper/service/submission import claimRequest
from ironkeeper/service/operations import classifyRequestClaim,
  ReclaimableClaimStates, RequestClaimState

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


proc runMutationWitnesses(t: TestSuite, work: string) =
  ## BR16–BR22: an object mutated *while it was being observed* is not a
  ## consistent version of anything, and an object whose **pathname** was
  ## replaced while the descriptor stayed open still is.
  ##
  ## ## Why the modification instant, and no sleep
  ##
  ## A rewrite that keeps the length identical leaves the byte count in agreement
  ## with the declared size, so the length reconciliation of BR07 cannot see it.
  ## The object's modification instant is what moves. To make that discriminator
  ## deterministic without sleeping, each mutated object has its modification time
  ## pinned to a **historical** instant (2001-01-01) before it is observed: the
  ## mutation then advances the instant by decades rather than by whatever the
  ## filesystem's clock granularity happens to resolve.
  const HistoricalInstant = 978307200

  # --- BR16: an unchanged regular object remains accepted -------------------
  # Two independent observations of one untouched object are both consistent, and
  # reading it does not perturb the metadata that is reconciled - which is why
  # access time is not part of the comparison.
  let stable = work / "mutation-stable.json"
  let stableBytes = "{\"unchanged\": true}"
  writeFile(stable, stableBytes)
  let stableFirst = observeFile(stable, WorkingLimit)
  let stableSecond = observeFile(stable, WorkingLimit)
  t.checkEq("BR16 an unchanged object is accepted", stableFirst.kind, fokPresent)
  t.checkEq("BR16 a repeated observation is accepted", stableSecond.kind,
            fokPresent)
  t.checkEq("BR16 the two observations are the same version",
            stableFirst.digest, stableSecond.digest)

  # --- BR17: a same-size rewrite after the descriptor inspection ------------
  # The object is rewritten with **the same number of bytes** after the
  # descriptor was opened and inspected. The byte count still matches, so a
  # length-only reconciliation accepts it; the modification instant does not, so
  # the corrected observation refuses it.
  let sameSize = work / "mutation-same-size.json"
  writeFile(sameSize, "A".repeat(64))
  setLastModificationTime(sameSize, fromUnix(HistoricalInstant))
  setPreReadObserver(proc (path: string) =
    discard path
    writeFile(sameSize, "B".repeat(64)))
  let sameSizeObserved = observeFile(sameSize, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR17 a same-size rewrite is not a consistent observation",
            sameSizeObserved.kind, fokUnobservable)
  t.checkEq("BR17 the refused observation yields no bytes", sameSizeObserved.text,
            "")
  t.checkEq("BR17 the refused observation yields no digest",
            sameSizeObserved.digest, "")

  # --- BR18: a same-size rewrite during a multi-chunk read ------------------
  # The document is exactly the limit, so the reader consumes one full chunk,
  # asks again and meets end-of-file: two iterations. The rewrite lands between
  # them, after bytes were already accepted.
  let midRead = work / "mutation-mid-read.json"
  writeFile(midRead, "C".repeat(WorkingLimit))
  setLastModificationTime(midRead, fromUnix(HistoricalInstant))
  setMidReadObserver(proc () =
    writeFile(midRead, "D".repeat(WorkingLimit)))
  let midReadObserved = observeFile(midRead, WorkingLimit)
  setMidReadObserver(nil)
  t.checkEq("BR18 a same-size rewrite between two chunks is refused",
            midReadObserved.kind, fokUnobservable)
  t.checkEq("BR18 the refused mid-read observation yields no bytes",
            midReadObserved.text, "")

  # --- BR19: an atomic pathname replacement is not a mutation --------------
  # A different object is renamed over the pathname while the descriptor that was
  # already opened still names the original. That original is unchanged, so its
  # observation is **safe and must be accepted**: refusing it because the pathname
  # now names something else would discard evidence that is intact. This is also
  # why the metadata-change instant is not reconciled: the unlink performed by the
  # rename advances it without touching the bytes.
  let replaced = work / "mutation-replaced.json"
  let originalBytes = "{\"version\": 1}"
  writeFile(replaced, originalBytes)
  setLastModificationTime(replaced, fromUnix(HistoricalInstant))
  let successor = work / "mutation-successor.json"
  writeFile(successor, "{\"version\": 2, \"padding\": \"zzzzzzzz\"}")
  setPreReadObserver(proc (path: string) =
    discard path
    moveFile(successor, replaced))
  let replacedObserved = observeFile(replaced, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR19 a replaced pathname is still a safe observation",
            replacedObserved.kind, fokPresent)
  t.checkEq("BR19 the open descriptor still yields the original version",
            replacedObserved.text, originalBytes)
  t.checkEq("BR19 the accepted bytes are the original version's bytes",
            replacedObserved.acceptedBytes, originalBytes.len)

  # --- BR20: truncation and regrowth during the observation -----------------
  # The object is emptied and then refilled to its former length. The final size
  # agrees with the declared size, so this is BR17's blind spot in its most
  # extreme form: the length reconciliation sees nothing at all.
  let regrown = work / "mutation-regrown.json"
  let regrownBytes = "E".repeat(96)
  writeFile(regrown, regrownBytes)
  setLastModificationTime(regrown, fromUnix(HistoricalInstant))
  setPreReadObserver(proc (path: string) =
    discard path
    writeFile(regrown, "")
    writeFile(regrown, regrownBytes))
  let regrownObserved = observeFile(regrown, WorkingLimit)
  setPreReadObserver(nil)
  t.checkEq("BR20 a truncation and regrowth is not a consistent observation",
            regrownObserved.kind, fokUnobservable)
  t.checkEq("BR20 the refused observation yields no bytes",
            regrownObserved.text, "")

  # --- BR21: the digest is of exactly the accepted bytes --------------------
  let digested = work / "mutation-digested.json"
  let digestedBytes = "{\"digest\": \"exact\"}"
  writeFile(digested, digestedBytes)
  let digestedObserved = observeFile(digested, WorkingLimit)
  t.checkEq("BR21 the digest equals the digest of the accepted bytes",
            digestedObserved.digest, digestOf(digestedBytes))
  t.checkEq("BR21 the accepted bytes are the published bytes",
            digestedObserved.text, digestedBytes)

  # --- BR22: the bound is exactly `limit + 1` -------------------------------
  # The limit belongs to the caller and the reader consumes at most one byte more
  # than it: that one byte is the overflow discriminator. A document of exactly
  # the limit is accepted whole; one byte past it is oversized and yields no
  # truncated prefix.
  let tightLimit = 512
  let atLimit = work / "mutation-at-limit.bin"
  let pastLimit = work / "mutation-past-limit.bin"
  writeFile(atLimit, "L".repeat(tightLimit))
  writeFile(pastLimit, "L".repeat(tightLimit + 1))
  let atLimitObserved = observeFile(atLimit, tightLimit)
  let pastLimitObserved = observeFile(pastLimit, tightLimit)
  t.checkEq("BR22 a document of exactly the limit is accepted whole",
            atLimitObserved.kind, fokPresent)
  t.checkEq("BR22 the accepted byte count is the caller's limit",
            atLimitObserved.acceptedBytes, tightLimit)
  t.checkEq("BR22 one byte past the limit is too large", pastLimitObserved.kind,
            fokTooLarge)
  t.checkEq("BR22 the oversized document yields no prefix",
            pastLimitObserved.acceptedBytes, 0)


proc runInterruptionWitnesses(t: TestSuite, work: string) =
  ## BR23–BR27: the read **attempt** boundary, exercised through the production
  ## observation path.
  ##
  ## BR09 raises a real signal before the read, which establishes that a pending
  ## signal does not lose the document - but a `read` on a regular file does not
  ## block, so it never establishes that the read *itself* returned `EINTR`. These
  ## witnesses inject the attempt result at the syscall boundary, which makes the
  ## interruption an observation instead of an assumption.

  # --- BR23: attempt 1 returns EINTR, attempt 2 consumes the object ---------
  # The sequence the ACT requires: interruption, then successful consumption, with
  # the accepted bytes equal to the exact expected object.
  let interruptedBody = "g".repeat(512)
  let interrupted = work / "interruption-eintr.json"
  writeFile(interrupted, interruptedBody)
  setInterruptedReads(1)
  let interruptedObserved = observeFile(interrupted, WorkingLimit)
  t.checkEq("BR23 an interrupted attempt is not reported as a failure",
            interruptedObserved.kind, fokPresent)
  t.checkEq("BR23 the retry consumed exactly the expected object",
            interruptedObserved.text, interruptedBody)
  t.checkEq("BR23 the accepted byte count is the object size",
            interruptedObserved.acceptedBytes, interruptedBody.len)
  # The injection was really consumed: the witness cannot pass because nothing
  # was ever interrupted.
  t.checkEq("BR23 exactly one attempt was interrupted",
            interruptedReadsRemaining(), 0)

  # --- BR24: an interruption before end-of-file still reaches end-of-file ---
  # An empty object is the end-of-file-only case. It must remain a *present*
  # object with zero bytes after a retry, not an object that could not be read.
  let emptyInterrupted = work / "interruption-empty.json"
  writeFile(emptyInterrupted, "")
  setInterruptedReads(1)
  let emptyObserved = observeFile(emptyInterrupted, WorkingLimit)
  t.checkEq("BR24 end-of-file after an interruption is still present",
            emptyObserved.kind, fokPresent)
  t.checkEq("BR24 the empty object accepts no bytes", emptyObserved.acceptedBytes,
            0)

  # --- BR25: a non-retryable failure is reported, never retried to success --
  let failed = work / "interruption-failed.json"
  writeFile(failed, "h".repeat(128))
  setFailedReads(1)
  let failedObserved = observeFile(failed, WorkingLimit)
  setFailedReads(0)
  t.checkEq("BR25 an I/O failure is not a present object", failedObserved.kind,
            fokUnobservable)
  t.checkEq("BR25 the I/O failure is not misreported as absence",
            failedObserved.kind, fokUnobservable)
  t.checkEq("BR25 a failed read yields no bytes", failedObserved.text, "")

  # --- BR26: the byte budget survives an interruption -----------------------
  # The object is one byte past the bound. An interruption must not let the reader
  # consume more than `limit + 1`: the overflow discriminator still fires, and the
  # observation is oversized rather than a truncated prefix.
  let pastBound = work / "interruption-past-bound.bin"
  writeFile(pastBound, "i".repeat(WorkingLimit + 1))
  setInterruptedReads(1)
  let pastBoundObserved = observeFile(pastBound, WorkingLimit)
  t.checkEq("BR26 an interrupted oversized object is still too large",
            pastBoundObserved.kind, fokTooLarge)
  t.checkEq("BR26 the oversized object yields no prefix",
            pastBoundObserved.acceptedBytes, 0)

  # --- BR27: an interruption between chunks neither drops nor duplicates ----
  # The document is exactly the limit, so one full chunk is consumed before the
  # injection is armed. The retry must resume at the offset the first attempt
  # reached: a byte stream that restarted would duplicate the prefix, and one that
  # skipped a chunk would lose bytes.
  let betweenChunks = work / "interruption-between-chunks.bin"
  let betweenChunksBody = "J".repeat(WorkingLimit)
  writeFile(betweenChunks, betweenChunksBody)
  setMidReadObserver(proc () =
    setInterruptedReads(1))
  let betweenChunksObserved = observeFile(betweenChunks, WorkingLimit)
  setMidReadObserver(nil)
  t.checkEq("BR27 an interruption between chunks conserves the object",
            betweenChunksObserved.kind, fokPresent)
  t.checkEq("BR27 the byte stream is neither duplicated nor truncated",
            betweenChunksObserved.text, betweenChunksBody)
  t.checkEq("BR27 the conserved length is the object length",
            betweenChunksObserved.acceptedBytes, WorkingLimit)


proc runCacheIdentityWitnesses(t: TestSuite, work: string) =
  ## F09: the index records the **object its bytes came from**, never one object's
  ## metadata beside another object's bytes.
  ##
  ## The hazard is that an identity taken from a pathname and bytes taken from a
  ## descriptor are two different observations of two possibly different objects.
  ## Each witness below puts a different object on the pathname at a different
  ## point relative to the descriptor, and asks what the index publishes.
  let directory = work / "cache-identity-state"
  createDir(directory)
  let jobId = "job-cache-identity"

  # --- F09-01: two immutable versions of the SAME length --------------------
  # The modification instant is pinned so that the second version is guaranteed to
  # advance it: the reuse test cannot be satisfied by clock luck.
  writeReceipt(directory, jobId, "{\"version\": 1, \"marker\": \"aaaaaaaa\"}")
  setLastModificationTime(receiptPathOf(directory, jobId),
                          fromUnix(978307200))
  var index = newEvidenceIndex()
  beginRefresh(index)
  let firstVersion = index.receiptDocument(directory, jobId)
  t.check("F09-01 the first version is served", firstVersion.ok)
  t.checkEq("F09-01 the served document is the first version",
            firstVersion.node["version"].getInt, 1)
  # The retained identity must still match the unchanged object, or every read
  # would be a miss and the cache would be pointless. This is the guard that the
  # descriptor-bound identity is interchangeable with a pathname observation for
  # an object nobody touched.
  beginRefresh(index)
  let reused = index.receiptDocument(directory, jobId)
  t.check("F09-01 an unchanged object is still served", reused.ok)
  t.checkEq("F09-01 an unchanged object is served without a re-read",
            index.readsThisRefresh, 0)
  t.checkEq("F09-01 the reuse is counted", index.reusedThisRefresh, 1)

  writeReceipt(directory, jobId, "{\"version\": 2, \"marker\": \"bbbbbbbb\"}")
  beginRefresh(index)
  let secondVersion = index.receiptDocument(directory, jobId)
  t.check("F09-01 the second version is served", secondVersion.ok)
  t.checkEq("F09-01 the same-size rewrite is re-read, not served stale",
            secondVersion.node["version"].getInt, 2)
  t.checkEq("F09-01 the rewrite was actually read", index.readsThisRefresh, 1)

  # --- F09-02: a replacement AFTER the descriptor is acquired ---------------
  # The object is replaced by a different one while the descriptor that was already
  # opened still names the original. The index must never publish the original's
  # metadata beside the replacement's bytes, or vice versa: here it fails closed.
  writeReceipt(directory, jobId, "{\"version\": 30, \"marker\": \"eeeeeeee\"}")
  setLastModificationTime(receiptPathOf(directory, jobId),
                          fromUnix(978307200))
  # A **fresh** index guarantees the receipt is actually opened and read. With an
  # already-cached version the reuse path would answer before any descriptor
  # existed, the seam would never fire, and this witness would pass while
  # exercising nothing it claims to exercise.
  var midReadIndex = newEvidenceIndex()
  let successorPath = work / "cache-identity-successor.json"
  writeFile(successorPath, "{\"version\": 31, \"marker\": \"ffffffff\"}")
  setPreReadObserver(proc (path: string) =
    discard path
    moveFile(successorPath, receiptPathOf(directory, jobId)))
  beginRefresh(midReadIndex)
  let duringRead = midReadIndex.receiptDocument(directory, jobId)
  setPreReadObserver(nil)
  t.check("F09-02 a mid-read replacement is not published as a version",
          not duringRead.ok)
  t.checkContains("F09-02 the refusal names the change",
                  duringRead.reason, "changed while it was being read")
  t.check("F09-02 the rebuild is reported as incomplete",
          not midReadIndex.rebuildComplete)

  # --- F09-03: a replacement BEFORE the descriptor is acquired --------------
  # The name is moved to a different object between the metadata observation and
  # the open, so the bytes come from an object the identity never described.
  writeReceipt(directory, jobId, "{\"version\": 40, \"marker\": \"gggggggg\"}")
  let beforeOpenPath = work / "cache-identity-before-open.json"
  writeFile(beforeOpenPath, "{\"version\": 41, \"marker\": \"hhhhhhhh\"}")
  setOpenObserver(proc (path: string) =
    discard path
    moveFile(beforeOpenPath, receiptPathOf(directory, jobId)))
  beginRefresh(index)
  let beforeOpen = index.receiptDocument(directory, jobId)
  setOpenObserver(nil)
  t.check("F09-03 a pre-open replacement is not published as a version",
          not beforeOpen.ok)
  t.checkContains("F09-03 the refusal names the change",
                  beforeOpen.reason, "changed while it was being read")

  # --- F09-04: the published version is the one the bytes describe ----------
  # After the replacements, a settled object must be served, and the document must
  # be the document of the bytes on disk - not a leftover binding from any earlier
  # object that occupied the name.
  writeReceipt(directory, jobId, "{\"version\": 50, \"marker\": \"iiiiiiii\"}")
  beginRefresh(index)
  let settled = index.receiptDocument(directory, jobId)
  t.check("F09-04 a settled object is served", settled.ok)
  t.checkEq("F09-04 the served document is the object on disk",
            settled.node["version"].getInt, 50)
  beginRefresh(index)
  let settledAgain = index.receiptDocument(directory, jobId)
  t.check("F09-04 the settled object is still served", settledAgain.ok)
  t.checkEq("F09-04 the settled object is served from the index afterwards",
            index.reusedThisRefresh, 1)

  # --- F09-05: the cached identity is the object the bytes came from --------
  # The name is moved to a different object **before the descriptor is opened**, and
  # the original object is moved back **before the read finishes**. The two
  # pathname observations therefore agree with each other while the bytes came from
  # the other object. That is precisely the case a pathname-derived cache identity
  # cannot see: it would record the original object's identity beside the other
  # object's bytes, and the next call would then be satisfied from the index while
  # the name holds a different document.
  writeReceipt(directory, jobId, "{\"version\": 60, \"marker\": \"AAAA\"}")
  setLastModificationTime(receiptPathOf(directory, jobId),
                          fromUnix(978307200))
  var danceIndex = newEvidenceIndex()
  let asidePath = work / "cache-identity-aside.json"
  let otherPath = work / "cache-identity-other.json"
  writeFile(otherPath, "{\"version\": 61, \"marker\": \"BBBB\"}")
  setOpenObserver(proc (path: string) =
    discard path
    moveFile(receiptPathOf(directory, jobId), asidePath)
    moveFile(otherPath, receiptPathOf(directory, jobId)))
  setMidReadObserver(proc () =
    moveFile(asidePath, receiptPathOf(directory, jobId)))
  beginRefresh(danceIndex)
  discard danceIndex.receiptDocument(directory, jobId)
  setOpenObserver(nil)
  setMidReadObserver(nil)
  # Whatever the first call published, the *record* must describe the object whose
  # bytes were retained. A later call must therefore notice that the name now holds
  # the version-60 object and serve that document - not the retained version-61 one.
  beginRefresh(danceIndex)
  let afterDance = danceIndex.receiptDocument(directory, jobId)
  t.check("F09-05 the object now on the path is served after the dance",
          afterDance.ok)
  t.checkEq("F09-05 the served document is the object the path names",
            afterDance.node["version"].getInt, 60)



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
  # F12: a receipt that establishes a derived document must be a *diagnostic*
  # receipt, not merely a JSON object. The fixture states the operation, its
  # execution block, the identity members and the report members the projection
  # reads, and it names the job actually requested, so the states exercised below
  # are the derived-document states and not a receipt-validity refusal.
  writeFile(paths.terminal, "{\"schema_version\": 1, " &
    "\"operation\": \"sas_diagnostics\", \"job_id\": \"" & jobId & "\", " &
    "\"subject\": {\"wwn\": \"naa.6000\"}, " &
    "\"observed_at\": \"2026-12-15T01:00:00Z\", " &
    "\"execution\": {\"state\": \"completed\"}, " &
    "\"plan\": {}, \"observations\": [], \"assessment\": {}, " &
    "\"evidence_bytes\": 0, \"evidence_complete\": false}\n")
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

proc runForensicVersusParsedWitnesses(t: TestSuite, work: string) =
  ## F04 / RV01–RV09: exact raw forensic bytes, a valid parsed receipt, an
  ## established diagnostic projection and a validly bound interpretation are four
  ## **separate** statements, and a retrieval success is not a validation success.
  let directory = work / "state-forensic"
  createDir(directory)
  let jobId = "job-20261215T010000Z-0001"
  doAssert publishRecord(directory, JobRecord(jobId: jobId, state: jsCompleted))
  var service = initState(ServiceConfig(stateDirectory: directory))
  attachJobs(service)
  let paths = pathsOf(directory, jobId)

  # --- RV01: a valid original receipt is retrievable byte for byte ----------
  let validBody = "{\"job_id\": \"" & jobId &
    "\", \"verdict\": \"incomplete\", \"observed_at\": " &
    "\"2026-12-15T01:00:00Z\"}\n"
  writeFile(paths.terminal, validBody)
  let validReceipt = service.terminalReceipt(jobId)
  t.check("RV01 a valid receipt is retrievable", validReceipt.ok)
  t.checkEq("RV01 the retrieval is the exact preserved bytes", validReceipt.body,
            validBody)

  # --- RV02 / RV09: malformed JSON stays raw evidence, never a receipt ------
  # The raw boundary still hands these bytes back: they are the preserved evidence
  # and a reader must be able to compare a projection against them. Succeeding here
  # means "the bytes were retrieved", and it does **not** mean "the bytes are a
  # receipt".
  let malformedBody = "{\"job_id\": \"" & jobId & "\", \"truncated\": "
  writeFile(paths.terminal, malformedBody)
  let malformedReceipt = service.terminalReceipt(jobId)
  t.check("RV02 malformed bytes remain retrievable as raw evidence",
          malformedReceipt.ok)
  t.checkEq("RV09 the exact malformed bytes are conserved",
            malformedReceipt.body, malformedBody)
  t.checkEq("RV09 the conserved bytes digest to the preserved evidence",
            digestOf(malformedReceipt.body), digestOf(malformedBody))
  # The stronger claim needs the stronger basis: these bytes establish nothing.
  let malformedDerived = service.derivedInterpretationDocument(jobId)
  t.check("RV07 no interpretation is applicable over invalid original evidence",
          not malformedDerived.ok)
  t.checkEq("RV07 the refusal names the malformed receipt",
            malformedDerived.reason, "receipt_malformed")
  t.checkEq("RV07 the refusal presents no document",
            malformedDerived.document.kind, JNull)

  # --- RV03: valid JSON that is not a receipt -------------------------------
  writeFile(paths.terminal, "[1, 2, 3]\n")
  t.check("RV03 a non-receipt document is still raw-retrievable",
          service.terminalReceipt(jobId).ok)
  t.checkEq("RV03 a non-receipt document establishes no interpretation",
            service.derivedInterpretationDocument(jobId).reason, "receipt_invalid")

  # --- RV04: an empty original is its own state -----------------------------
  writeFile(paths.terminal, "")
  t.checkEq("RV04 an empty original is named empty",
            service.terminalReceipt(jobId).reason, "receipt_empty")
  t.checkEq("RV04 an empty original establishes no interpretation",
            service.derivedInterpretationDocument(jobId).reason, "receipt_empty")

  # --- RV06: an inaccessible original is not an absent one ------------------
  removeFile(paths.terminal)
  createDir(paths.terminal)
  t.checkEq("RV06 an inaccessible original is named unobservable",
            service.terminalReceipt(jobId).reason, "receipt_unobservable")
  t.checkEq("RV06 an inaccessible original establishes no interpretation",
            service.derivedInterpretationDocument(jobId).reason,
            "receipt_unobservable")
  removeDir(paths.terminal)

  # --- RV05: an oversized original is bounded, not absent -------------------
  writeFile(paths.terminal, "{\"padding\": \"" & "z".repeat(TerminalReceiptLimitBytes) & "\"}")
  t.checkEq("RV05 an oversized original is named too large",
            service.terminalReceipt(jobId).reason, "receipt_too_large")
  t.checkEq("RV05 an oversized original establishes no interpretation",
            service.derivedInterpretationDocument(jobId).reason,
            "receipt_too_large")

  # --- RV08: a valid original with a correctly bound interpretation ---------
  # The converse of RV07. The binding is verified against authority the service
  # holds - the digest of the exact receipt bytes - not against anything the derived
  # document asserts about its own provenance.
  let boundReceipt = "{\"schema_version\": 1, " &
    "\"operation\": \"sas_diagnostics\", \"job_id\": \"" & jobId & "\", " &
    "\"subject\": {\"wwn\": \"naa.6000\"}, " &
    "\"observed_at\": \"2026-12-15T01:00:00Z\", " &
    "\"execution\": {\"state\": \"completed\"}, " &
    "\"plan\": {}, \"observations\": [], \"assessment\": {}, " &
    "\"evidence_bytes\": 0, \"evidence_complete\": false}\n"
  writeFile(paths.terminal, boundReceipt)
  var interpretation = newJObject()
  interpretation["origin"] = newJString("offline_reinterpretation")
  interpretation["original"] = newJObject()
  interpretation["original"]["receipt_sha256"] = newJString(digestOf(boundReceipt))
  interpretation["original"]["job_id"] = newJString(jobId)
  writeFile(paths.root / "interpretation.json", $interpretation)
  let bound = service.derivedInterpretationDocument(jobId)
  t.check("RV08 a correctly bound interpretation is applicable", bound.ok)
  t.checkEq("RV08 the served interpretation is bound",
            bound.document["state"].getStr, "bound")
  t.checkEq("RV08 the bound interpretation names the receipt it was verified against",
            bound.document["binding"]["source_receipt_sha256"].getStr,
            digestOf(boundReceipt))

  # --- RV07 converse: a binding to a DIFFERENT receipt is refused -----------
  # The same document, but the receipt it names is not the one this service holds.
  interpretation["original"]["receipt_sha256"] = newJString(digestOf("other"))
  writeFile(paths.root / "interpretation.json", $interpretation)
  let misbound = service.derivedInterpretationDocument(jobId)
  t.checkEq("RV07 an interpretation bound to another receipt is refused",
            misbound.reason, "derived_refused")
  t.checkEq("RV07 the refused interpretation is not applicable",
            misbound.document["state"].getStr, "refused")

proc runClaimAbsenceWitnesses(t: TestSuite, work: string) =
  ## F03 / SY01–SY07: positive absence, symlink semantics and the **fail-closed**
  ## claim-recovery invariant.
  ##
  ## The invariant: an ambiguous, inaccessible or dangling durable successor must
  ## never become positive proof that a claim is reclaimable. Only a name that
  ## carries no entry at all, in a claim whose durable evidence excludes a launched
  ## worker, is reclaimable. Drivers are the production `claimRequest` and
  ## `classifyRequestClaim`, the same entry points the durability suite uses.
  let requestIdentity = "req-20261215T020000Z-0001"
  let jobId = "job-20261215T020000Z-0001"

  proc freshClaim(label: string): string =
    ## A state root holding one claim, with the job directory created and no
    ## record, submission or successor published.
    let directory = work / ("claim-" & label)
    createDir(directory)
    doAssert claimRequest(directory, requestIdentity, jobId, "8:144").ok
    createDir(pathsOf(directory, jobId).root)
    directory

  # --- SY01: a genuinely absent successor set is positive absence -----------
  # Nothing was written at any successor name, so the record was never published
  # and no worker can exist. This is the one case that may be reclaimed.
  let absent = freshClaim("absent")
  let absentState = classifyRequestClaim(absent, requestIdentity, jobId)
  t.checkEq("SY01 a genuinely absent successor set is unpublished",
            absentState.state, rcsUnpublished)
  t.check("SY01 positive absence is the only reclaimable verdict here",
          absentState.state in ReclaimableClaimStates)

  # --- SY02: a dangling final-component symlink is not absence --------------
  # `open` fails with `ENOENT` on the *target*, but the directory entry exists and
  # something deliberately created it. Reading that as "never written" would
  # reclaim a claim on the strength of a failed resolution.
  let dangling = freshClaim("dangling")
  discard posix.symlink((dangling / "no-such-target").cstring,
                        pathsOf(dangling, jobId).workerIdentity.cstring)
  let danglingState = classifyRequestClaim(dangling, requestIdentity, jobId)
  t.check("SY02 a dangling successor symlink prevents reclamation",
          danglingState.state notin ReclaimableClaimStates)

  # --- SY03: a successor symlink resolving outside the state root -----------
  let outside = freshClaim("outside")
  discard posix.symlink("/etc/hostname".cstring,
                        pathsOf(outside, jobId).workerIdentity.cstring)
  let outsideState = classifyRequestClaim(outside, requestIdentity, jobId)
  t.check("SY03 a successor resolving outside the state root prevents reclamation",
          outsideState.state notin ReclaimableClaimStates)

  # --- SY04: an unexpected intermediate-component symlink -------------------
  # The job directory itself is replaced by a link to somewhere else, so every
  # successor name is reachable only through a link *between* the state root and
  # the name. Nothing that resolves such a path can say whether the evidence was
  # never written or merely written elsewhere, so the claim is preserved.
  let intermediate = freshClaim("intermediate")
  let intermediatePaths = pathsOf(intermediate, jobId)
  let elsewhere = work / "claim-intermediate-elsewhere"
  createDir(elsewhere)
  removeDir(intermediatePaths.root)
  discard posix.symlink(elsewhere.cstring, intermediatePaths.root.cstring)
  let intermediateState = classifyRequestClaim(intermediate, requestIdentity, jobId)
  t.check("SY04 an unexpected intermediate symlink prevents reclamation",
          intermediateState.state notin ReclaimableClaimStates)

  # --- SY05: a legitimate successor symlink to a regular file ---------------
  # A documented final-component symlink to a regular file inside the root is
  # followed by the descriptor and observed as present, so it survives and the
  # claim is preserved - the legitimate case keeps its behaviour.
  let legit = freshClaim("legit")
  let legitTarget = legit / "legit-worker.json"
  writeFile(legitTarget, "{}")
  discard posix.symlink(legitTarget.cstring,
                        pathsOf(legit, jobId).workerIdentity.cstring)
  let legitState = classifyRequestClaim(legit, requestIdentity, jobId)
  t.check("SY05 a legitimate successor symlink is observed and prevents reclamation",
          legitState.state notin ReclaimableClaimStates)

  # --- SY06: an unobservable successor prevents reclamation -----------------
  let unobservable = freshClaim("unobservable")
  createDir(pathsOf(unobservable, jobId).workerIdentity)
  let unobservableState = classifyRequestClaim(unobservable, requestIdentity, jobId)
  t.check("SY06 an unobservable successor prevents reclamation",
          unobservableState.state notin ReclaimableClaimStates)

  # --- SY07: a replacement successor survives reconciliation ----------------
  let replacement = freshClaim("replacement")
  writeFile(pathsOf(replacement, jobId).terminal,
            "{\"job_id\": \"" & jobId & "\", \"verdict\": \"incomplete\"}\n")
  let replacementState = classifyRequestClaim(replacement, requestIdentity, jobId)
  t.check("SY07 a surviving terminal successor prevents reclamation",
          replacementState.state notin ReclaimableClaimStates)

proc runSuite*(): int =
  ## The suite of bounded-observation and index-accounting witnesses.
  var t = newTestSuite("service-bounded-evidence")
  let work = uniqueTempDir("ironkeeper-bounded-evidence")
  runObservationWitnesses(t, work)
  runMutationWitnesses(t, work)
  runInterruptionWitnesses(t, work)
  runCacheIdentityWitnesses(t, work)
  runForensicVersusParsedWitnesses(t, work)
  runClaimAbsenceWitnesses(t, work)
  runIndexWitnesses(t, work)
  runByteBudgetWitnesses(t, work)
  runServiceBoundaryWitnesses(t, work)
  t.finish()

when isMainModule:
  quit(runSuite())
