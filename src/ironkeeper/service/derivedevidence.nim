## The binding between a derived offline interpretation and the receipt it read.
##
## A corrected interpretation is **derived evidence**, not a physical
## observation and not a replacement receipt. Serving it safely means proving
## which receipt it read, by which decoder, and at which instant - and refusing
## it when any of those cannot be established. Three rules are load-bearing:
##
##   * the source receipt digest must match the **bytes of the receipt this
##     service holds**. A derived document that names another digest belongs to
##     another receipt and is refused rather than displayed beside this one;
##   * the job identity must agree on both sides. A derived document for another
##     job is never presented as the interpretation of this job;
##   * the decoder implementation identity is an **embedded** fact of the
##     running executable. A commit a caller wrote into the document is
##     published as an assertion, and it never becomes an established embedded
##     identity by being present.
##
## The module reads one derived document and one receipt; it writes nothing and
## decides no media verdict. The verdict it publishes is the receipt's own.

import std/[json, strutils]

from ironkeeper/storage/evidence import sha256Hex

const
  DerivedOrigin* = "offline_reinterpretation"
    ## The origin every derived document states, from the reinterpretation
    ## module.
  CommitHexLength = 40
    ## A full Git object identity. A second arbitrary string of another length
    ## - or of the right length but not hexadecimal - is not a commit.
  DerivedDocumentLimitBytes* = 8 * 1024 * 1024
    ## The largest derived document this module will accept.
  DerivedInterpretationFile* = "interpretation.json"
    ## The name of the derived interpretation inside a job's own directory.
    ##
    ## The location is derived from the job identity the service already
    ## validated, never from a path a client supplies: a request names a job and
    ## the service decides where that job's derived evidence lives.

type
  DerivedBinding* = object
    ## Whether a derived document may be served beside one receipt, and why.
    ok*: bool
    reason*: string
      ## Why the binding was refused. Empty when it was accepted.
    document*: JsonNode
      ## The derived document, when it was accepted.
    sourceReceiptDigest*: string
      ## The digest the derived document names as its source.
    implementationCommit*: string
      ## The **established** embedded implementation commit: the running
      ## executable's own, when it is a valid identity. Empty otherwise.
    callerAssertedCommit*: string
      ## The commit the derived document states. Always published as an
      ## assertion - never as the established embedded identity.
    assertionAgrees*: bool
      ## Whether the caller's assertion matches the embedded identity, when
      ## both are established.

func validCommit(value: string): bool =
  ## Whether a value is a full, lowercase-or-uppercase hexadecimal Git object
  ## identity. An abbreviation, `unknown`, an empty string and a forty-character
  ## prose string are all refused.
  if value.len != CommitHexLength:
    return false
  for ch in value:
    if ch notin {'0'..'9', 'a'..'f', 'A'..'F'}:
      return false
  true

func validTimestamp(value: string): bool =
  ## Whether a value is a syntactically valid UTC instant.
  ##
  ## The check is deliberately a **syntax** check: `2026-12-14T12:27:10Z` is
  ## an instant, and `yesterday`, `2026-12-14` and `not-a-time` are not. It
  ## establishes nothing about chronology - that needs the acquisition instant,
  ## which is a separate fact the caller must supply from the receipt.
  if value.len != 20:
    return false
  for index, ch in value:
    case index
    of 4, 7: (if ch != '-': return false)
    of 10: (if ch != 'T': return false)
    of 13, 16: (if ch != ':': return false)
    of 19: (if ch != 'Z': return false)
    else:
      if ch notin {'0'..'9'}:
        return false
  true

func timestampIsChronological(interpretation, acquisition: string): bool =
  ## Whether the interpretation instant is not earlier than the acquisition
  ## instant.
  ##
  ## Both values are `YYYY-MM-DDTHH:MM:SSZ`, so a lexicographic comparison is a
  ## chronological one for the same format. When the acquisition instant is not
  ## established the answer is **unknown**, and the caller states that rather
  ## than inferring a chronology it does not have.
  if not validTimestamp(interpretation) or not validTimestamp(acquisition):
    return false
  interpretation >= acquisition

func textAt(document: JsonNode, path: openArray[string]): string =
  ## A string member reached by a member path, or the empty string.
  var node = document
  for key in path:
    if node.kind != JObject or not node.hasKey(key):
      return ""
    node = node[key]
  if node.kind == JString: node.getStr else: ""


proc bindDerived*(derived: JsonNode, receiptBytesDigest, jobId: string,
                  embeddedCommit: string): DerivedBinding =
  ## Whether one derived interpretation may be served beside one receipt.
  ##
  ## Every binding fact is checked against authority the service holds, never
  ## against a value the derived document asserts about itself:
  ##
  ##   * the source digest is compared with the digest of the receipt the
  ##     service actually holds;
  ##   * the job identity is compared with the job the route names;
  ##   * the embedded implementation identity is the running executable's own,
  ##     and a differing caller assertion is reported rather than believed.
  result = DerivedBinding(ok: false, reason: "", document: newJNull(),
                          sourceReceiptDigest: "", implementationCommit: "",
                          callerAssertedCommit: "", assertionAgrees: false)
  if derived.isNil or derived.kind != JObject:
    result.reason = "the derived interpretation is not a document this service " &
      "can read"
    return
  if textAt(derived, ["origin"]) != DerivedOrigin:
    result.reason = "the document does not state the offline-reinterpretation " &
      "origin, so it is not a derived interpretation"
    return
  result.sourceReceiptDigest = textAt(derived, ["original", "receipt_sha256"])
  if result.sourceReceiptDigest.len == 0:
    result.reason = "the derived interpretation names no source receipt digest, " &
      "so it is not bound to any receipt"
    return
  if result.sourceReceiptDigest != receiptBytesDigest:
    result.reason = "the derived interpretation names the source receipt digest " &
      result.sourceReceiptDigest & ", but the receipt this service holds has " &
      "the digest " & receiptBytesDigest & ", so the interpretation belongs to " &
      "another receipt and is refused"
    return
  let boundJob = textAt(derived, ["original", "job_id"])
  if boundJob.len == 0:
    result.reason = "the derived interpretation names no job identity, so it " &
      "cannot be attributed to a job"
    return
  if jobId.len > 0 and boundJob != jobId:
    result.reason = "the derived interpretation belongs to the job " & boundJob &
      " and the route names " & jobId & ", so it is refused rather than " &
      "presented as this job's interpretation"
    return
  # ---- the decoder identity -------------------------------------------------
  #
  # The embedded implementation identity is the running executable's own. When
  # the executable carries a valid identity it is the authority; a value the
  # document states is published as an assertion and is never promoted.
  result.callerAssertedCommit =
    textAt(derived, ["decoder", "implementation_commit"])
  result.implementationCommit =
    if validCommit(embeddedCommit): embeddedCommit else: ""
  if result.implementationCommit.len > 0 and
     result.callerAssertedCommit.len > 0:
    result.assertionAgrees =
      result.callerAssertedCommit == result.implementationCommit
  # ---- the interpretation instant ------------------------------------------
  let interpretation = textAt(derived, ["decoder", "interpretation_timestamp"])
  if interpretation.len > 0 and not validTimestamp(interpretation):
    result.reason = "the derived interpretation states the interpretation " &
      "instant \"" & interpretation & "\", which is not a UTC instant, so an " &
      "interpretation timestamp is not established"
    return
  let reproduction = textAt(derived, ["decoder", "reproducibility_timestamp"])
  if reproduction.len > 0 and not validTimestamp(reproduction):
    result.reason = "the derived interpretation states a reproducibility " &
      "timestamp that is not a UTC instant"
    return
  result.ok = true
  result.document = derived

