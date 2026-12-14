## The identity of one ownership collection pass.
##
## A guard must be able to tell a **new** collection from a **replay** of an
## old one. A report that only carries a timestamp cannot support that
## distinction: two passes inside the same second are indistinguishable, and
## a caller can write any timestamp it likes into a structure.
##
## This module therefore issues a **collection identity** when a pass starts
## and closes it when the pass finishes. Both instants come from the clock of
## the process that minted the identity, never from a caller. The identity is
## recorded in a bounded registry of finalised identities, and it carries an
## **integrity digest** of the content the pass produced: the identity is
## therefore bound to the evidence it produced and to the interval in which
## it was observed. A report whose content was replaced after the pass
## finished stops matching the identity it carries, and the consumer says so.
##
## The identity is deliberately not a capability a caller can hold: the
## registry is not exported as a writable structure, the issue counter is
## process-local, and the marker distinguishes identities of one process
## from identities of another. The point is not to defeat an adversary who
## controls the process; the point is that **replaying an old report cannot
## satisfy a revalidation requirement by accident**, and that the guard can
## state which collection produced the evidence it acted on. The digest is an
## integrity check computed inside the collection boundary; it authenticates
## nothing about the origin of the data and is never described as doing so.

import std/[os, posix, strutils, times]

from ironkeeper/storage/documents import nowUtc

type
  CollectionIdentity* = object
    ## One issued ownership collection pass.
    ordinal*: int
      ## The issue order of the pass in this process. Zero is never issued.
    marker*: string
      ## The identity of the issuing process.
    startedAt*: string
      ## The RFC 3339 UTC time at which the pass started.
    finishedAt*: string
      ## The RFC 3339 UTC time at which the pass finished. Empty while the
      ## pass is still running, which is why a running pass is not yet
      ## verifiable evidence.
    subjectKey*: string
      ## The device number the pass was run for.
    registration*: string
      ## The registration identity the pass was run for.
    digest*: string
      ## The integrity digest of the finalised content of the pass. Empty
      ## when the pass finalised no content, which means the identity binds
      ## no evidence.
    source*: string
      ## Which boundary minted the identity: `collector` for a pass the
      ## production collection boundary began and finalised, `fixture` for an
      ## identity minted with an explicit window by a qualification witness.
      ## The distinction is not cosmetic: only a `collector` identity seals
      ## evidence, and the ordinals of the two kinds are **separate counters**
      ## so that minting a fixture identity can never move the issue point of
      ## an acquisition.

const
  collectorIdentitySource* = "collector"
    ## The kind of identity the production collection boundary mints.
  fixtureIdentitySource* = "fixture"
    ## The kind of identity a qualification witness mints with an explicit
    ## window. It orders fixtures; it seals nothing.

const
  issuedWindow = 512
    ## How many issued identities are remembered. A guard only ever compares
    ## the identity of the pass it started with with the identity of the pass
    ## it just ran, so a bounded window is sufficient and keeps the registry
    ## from growing without limit in a long-running process.

var
  issuedCounter = 0
    ## The issue point of the **production** collection boundary. A guard
    ## records this value at its acquisition, and a pass that revalidates its
    ## claim has to have been started after it.
  fixtureCounter = 0
    ## The issue counter of the fixture path. It is deliberately separate.
  processMarker = ""
  issued: seq[CollectionIdentity]
    ## The identities of the passes this process **finalised**.
  pending: seq[CollectionIdentity]
    ## The identities of the passes this process started and has not
    ## finalised. A pending identity binds no content and is never
    ## verifiable evidence.

proc hexEncode(data: openArray[char]): string =
  ## The lowercase hexadecimal rendering of a byte sequence.
  const digits = "0123456789abcdef"
  result = newString(data.len * 2)
  for i, byte in data:
    let value = uint8(byte)
    result[i * 2] = digits[int(value div 16)]
    result[i * 2 + 1] = digits[int(value mod 16)]

proc processIdentity(): string =
  ## The identity of this process, minted once.
  if processMarker.len == 0:
    var entropy = ""
    try:
      let handle = open("/dev/urandom")
      defer: close(handle)
      var bytes = newString(16)
      let got = readBuffer(handle, addr bytes[0], bytes.len)
      if got == 16:
        entropy = hexEncode(bytes.toOpenArray(0, got - 1))
    except IOError, OSError:
      entropy = ""
    if entropy.len == 0:
      # The absence of a strong source is recorded, not hidden: the marker
      # is then a weaker process label, and it is still not something that
      # the replayed report of another pass carries.
      let label = $getpid() & ':' & $getTime().toUnix()
      entropy = hexEncode(label.toOpenArray(0, label.high))
    processMarker = "col-" & entropy.toLowerAscii()
  processMarker

proc beginCollection*(subjectKey: string, registration: string):
                      CollectionIdentity =
  ## Start one collection pass and mint its identity.
  ##
  ## The start instant is read from the clock of this process at the moment
  ## the pass begins, so the interval of a pass is a fact about the run and
  ## never an assertion of a caller. A pass that cannot say what it was run
  ## for is refused: its evidence could not be bound to a subject.
  if subjectKey.len == 0:
    return CollectionIdentity(ordinal: 0, marker: "", startedAt: "",
                              finishedAt: "", subjectKey: subjectKey,
                              registration: registration, digest: "",
                              source: collectorIdentitySource)
  issuedCounter += 1
  result = CollectionIdentity(ordinal: issuedCounter, marker: processIdentity(),
                              startedAt: nowUtc(), finishedAt: "",
                              subjectKey: subjectKey,
                              registration: registration, digest: "",
                              source: collectorIdentitySource)
  pending.add result

proc finalizeCollection*(started: CollectionIdentity, digest: string):
                         CollectionIdentity =
  ## Close a pass this process started, binding its identity to the digest of
  ## the content the pass produced.
  ##
  ## Only a pass this process **started** can be finalised, and only the
  ## clock of this process supplies the finish instant. An empty digest means
  ## there is no content to bind, and such an identity is never verifiable
  ## evidence.
  var index = -1
  for i, record in pending:
    if record.ordinal == started.ordinal and record.marker == started.marker and
        record.subjectKey == started.subjectKey and
        record.registration == started.registration:
      index = i
      break
  if index < 0 or started.ordinal <= 0 or digest.len == 0:
    return CollectionIdentity(ordinal: 0, marker: started.marker,
                              startedAt: started.startedAt, finishedAt: "",
                              subjectKey: started.subjectKey,
                              registration: started.registration, digest: digest,
                              source: collectorIdentitySource)
  let finishedAt = nowUtc()
  pending.delete(index)
  if finishedAt < started.startedAt:
    # A clock that moved backwards makes the ordering of two passes
    # meaningless. The pass is not finalised rather than finalised with an
    # interval that cannot be compared.
    return CollectionIdentity(ordinal: 0, marker: started.marker,
                              startedAt: started.startedAt, finishedAt: "",
                              subjectKey: started.subjectKey,
                              registration: started.registration, digest: digest,
                              source: collectorIdentitySource)
  result = CollectionIdentity(ordinal: started.ordinal, marker: started.marker,
                              startedAt: started.startedAt,
                              finishedAt: finishedAt,
                              subjectKey: started.subjectKey,
                              registration: started.registration, digest: digest,
                              source: collectorIdentitySource)
  issued.add result
  while issued.len > issuedWindow:
    issued.delete(0)

proc isPending*(identity: CollectionIdentity): bool =
  ## True when `identity` names a pass this process started and has not
  ## finalised. A pending pass produced no evidence yet.
  for record in pending:
    if record.ordinal == identity.ordinal and record.marker == identity.marker:
      return true
  false

proc abandonCollection*(started: CollectionIdentity): bool =
  ## Retire the pending identity of a pass that is not going to seal.
  ##
  ## A begun pass owns an identity that says a collection of this process is in
  ## flight. When the pass is refused - a registration that changed inside its
  ## own interval, an expectation of the invocation that its observation
  ## contradicts, an exception inside a provider - that identity describes an
  ## interval whose published state no longer holds. Leaving it pending leaves a
  ## sealable authority behind: a later finalisation that matched it would bind
  ## content to an interval that never contained it. The record is therefore
  ## removed here and **no** identity is issued for it, so a refused pass leaves
  ## neither a sealed authority nor a pending one. Abandoning an identity that
  ## was already finalised, or that this process never began, is reported as
  ## such and changes nothing: retirement is total and never mints evidence.
  for i, record in pending:
    if record.ordinal == started.ordinal and record.marker == started.marker and
        record.subjectKey == started.subjectKey and
        record.registration == started.registration:
      pending.delete(i)
      return true
  false

when defined(ironkeeperTestSeams):
  proc pendingPasses*(): int =
    ## How many passes of this process are begun and not yet retired.
    ##
    ## A witness needs to see the pending registry to show that a refused pass
    ## left no reusable authority behind, and from outside this module that state
    ## is otherwise invisible. This read is compiled only into a build with the
    ## isolated test seam, reads a counter, and changes no behaviour: a production
    ## binary contains neither this procedure nor the seam that installs one.
    pending.len

proc issueCollection*(subjectKey: string, registration: string,
                      startedAt: string, finishedAt: string):
                      CollectionIdentity =
  ## Mint the identity of one collection pass with an **explicit** window.
  ##
  ## This is the **fixture** path, not the production path. The production
  ## collector begins and finalises a pass through the two procedures above,
  ## which read the clock themselves. The explicit-window variant exists so
  ## that a report-level witness can describe a pass at fixed instants; the
  ## identity it mints binds no content digest, and a consumer refuses
  ## evidence whose identity binds nothing.
  if startedAt.len == 0 or finishedAt.len == 0 or finishedAt < startedAt or
      subjectKey.len == 0:
    return CollectionIdentity(ordinal: 0, marker: "", startedAt: startedAt,
                              finishedAt: finishedAt, subjectKey: subjectKey,
                              registration: registration,
                              source: fixtureIdentitySource)
  fixtureCounter += 1
  result = CollectionIdentity(ordinal: fixtureCounter, marker: processIdentity(),
                              startedAt: startedAt, finishedAt: finishedAt,
                              subjectKey: subjectKey, registration: registration,
                              source: fixtureIdentitySource)
  issued.add result
  while issued.len > issuedWindow:
    issued.delete(0)

proc isIssued*(identity: CollectionIdentity): bool =
  ## True when this process minted **and finalised** this identity.
  ##
  ## Every field is compared, the digest included. A report that carries the
  ## ordinal and the marker of a real pass but different content is **not**
  ## that pass: it is a structure someone wrote, and the digest together with
  ## the window is what makes the identity mean "the evidence of this pass".
  if identity.ordinal <= 0 or identity.marker.len == 0 or
      identity.finishedAt.len == 0:
    return false
  # A collector identity is only verifiable when it binds content. A fixture
  # identity binds nothing by construction, and `verifyCollected` refuses it
  # for that reason: the two kinds are never interchangeable.
  if identity.source == collectorIdentitySource and identity.digest.len == 0:
    return false
  for record in issued:
    if record.ordinal == identity.ordinal and record.marker == identity.marker and
        record.startedAt == identity.startedAt and
        record.finishedAt == identity.finishedAt and
        record.subjectKey == identity.subjectKey and
        record.registration == identity.registration and
        record.digest == identity.digest and
        record.source == identity.source:
      return true
  false

proc fixtureIssuedCount*(): int =
  ## How many identities the **fixture** path has minted. It is reported
  ## separately so that a witness that mints fixture identities cannot move
  ## the production issue point a guard compares against.
  fixtureCounter

proc issuedCount*(): int =
  ## How many identities this process has started. A qualification witness
  ## uses this to show that a revalidation really did run a second pass, and
  ## the guard uses it as the **issue point** of its acquisition: a pass that
  ## revalidates a claim on the device has to have been started after that
  ## point, or it observed the device before the claim existed.
  issuedCounter

proc isAfter*(earlier: CollectionIdentity, later: CollectionIdentity): bool =
  ## True when `later` is a pass that was issued after `earlier`.
  ##
  ## Both orders are required: a larger issue order without a later start
  ## time means a clock that was moved, and a later start time without a
  ## larger issue order means a report that was written by hand.
  if earlier.ordinal <= 0 or later.ordinal <= 0:
    return false
  # Ordinals of the two minting boundaries come from separate counters and so
  # order nothing relative to one another.
  if earlier.source != later.source:
    return false
  if later.ordinal <= earlier.ordinal:
    return false
  later.startedAt.len > 0 and earlier.startedAt.len > 0 and
    later.startedAt >= earlier.finishedAt
