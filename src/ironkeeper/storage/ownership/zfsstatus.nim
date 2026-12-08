## The bounded invocation of the ZFS status backend, and what it proved.
##
## A device that belongs to an **imported** ZFS pool is owned by that pool.
## This module establishes that fact from the interface OpenZFS documents and
## ships - `zpool status --json` - through one bounded invocation, and it
## classifies what that invocation proved. Decoding is not this module's work:
## `ironkeeper/storage/ownership/zfsdocument.nim` owns the versioned document
## and `ironkeeper/storage/ownership/zfsmembership.nim` owns the binding of a
## published member to a device.
##
## ## Why the kernel kstat tree is not used
##
## The previous implementation read `<proc>/spl/kstat/zfs/<pool>/vdev-<n>` and
## expected rows naming `path`, `devid` and `state`. That layout came from a
## fixture, not from OpenZFS. A passive observation of a real imported host
## (Proxmox VE with OpenZFS 2.4.2, whose two imported pools are sanitised to
## `ironpool0` and `ironpool1` in the committed fixture) shows that a pool
## directory of the kstat tree contains `guid`, `iostats`, `state`, `txgs`,
## `multihost`, `reads`, `ddt_stats_*` and `objset-*` - and **no `vdev-*` entry
## at all**. The kstat reader enumerated two imported pools, found no member of
## either, and reported the obligation as `complete`: a false negative on
## exactly the hosts this project protects. The obsolete provider and its
## fixtures are retired rather than kept as a fallback behind the qualified one.
##
## ## Capability is observed, not inferred from a version number
##
## A utility major version of two or greater does **not** establish that
## machine-readable status exists: OpenZFS 2.0, 2.1 and 2.2 are 2.x and have no
## JSON status at all. Capability is therefore established by asking the
## backend and by what it answers:
##
##   * the utility rejects the option it was given: **unsupported**, and the
##     obligation stays open;
##   * the utility answers with a document whose version this build qualifies:
##     **capable**, and the qualified document version is recorded as the
##     provenance of every claim that follows;
##   * the utility answers with a document of another version: **unsupported**;
##   * the utility answers with something that is not that document: **invalid**.
##
## The stated utility version is preserved as provenance and never used as the
## evidence of support.
##
## ## The states, kept apart
##
## * the ZFS subsystem is not loaded, and the observation can see that: a
##   **positive observation of absence**;
## * the subsystem is loaded but no status utility exists, or it could not be
##   executed, or it exceeded its bound: **unavailable**;
## * the utility exists but has no machine-readable status: **unsupported**;
## * the document is malformed or truncated: **invalid**;
## * the qualified document published no imported pool: a **qualified empty
##   inventory**, which is a negative answer to the membership question;
## * the qualified document published a topology with gaps: **partial**.
##
## No failure of the backend becomes a complete negative ownership observation.
## Nothing here opens a block device, reads a sector or writes anything.

import std/[os, strutils]

from ironkeeper/storage/ownership.providers import ProviderId, ProviderOutcome,
  ProviderResult, pvZfsActiveMembership, poComplete, poPartial, poNotReported,
  poUnavailable, poUnsupported, poInvalid
from ironkeeper/storage/ownership.zfsmembership import MembershipSource,
  ZfsMembershipObservation
from ironkeeper/storage/ownership.zfsdocument import ZfsStatusDocument,
  decodeStatusDocument, completeCoverage, versionLabel,
  SupportedDocumentCommand, SupportedDocumentMajor, SupportedDocumentMinor
from ironkeeper/storage/documents import nowUtc
from ironkeeper/util/sha256 import sha256
from ironkeeper/storage/procexec import runTool, ExecRequest, ExecLimits,
  ExecResult
from ironkeeper/storage/types import ExecOutcome, eoSucceeded, eoNonZeroExit,
  eoTimedOut, eoLaunchFailed, eoOutputLimit, eoSignalled

const
  ZfsStatusSource* = "zpool_status_json"
    ## The stable source name of this provider's observations.
  ZfsStatusInterface* = "zpool-status-json"
    ## The interface this provider qualifies, recorded with every claim.
  ZpoolCanonicalPaths* = ["/sbin/zpool", "/usr/sbin/zpool"]
    ## The canonical locations of the status utility. Nothing on `PATH` is
    ## consulted: running an unqualified binary is not observing the ZFS
    ## subsystem of this host.
  StatusDeadlineMs* = 10_000
    ## The bound on one status invocation.
  StatusMaxStdoutBytes* = 1024 * 1024
    ## The bound on the accepted bytes. A document that reaches the bound is
    ## truncated, and therefore invalid.
  StatusArguments*: seq[string] = @["status", "--json"]
    ## The exact arguments of the qualified invocation. The flat and integer
    ## variants are deliberately not requested: the qualified contract is the
    ## nested object shape with GUIDs preserved as text.

type
  ZfsStatusObservation* = object
    ## What one bounded invocation of the status backend proved.
    attempted*: bool
      ## True when an invocation of the backend was made.
    outcome*: ProviderOutcome
      ## How completely the obligation was covered.
    toolPath*: string
      ## The executable that was invoked, as an absolute path.
    toolVersion*: string
      ## The version the utility stated, as provenance. Never authority.
    document*: ZfsStatusDocument
      ## The document the backend answered with, when it answered at all.
    pools*: seq[string]
      ## The imported pools the qualified document published.
    reason*: string
      ## Why the coverage is not complete.
    failures*: seq[string]
      ## Every individual failure the observation recorded.
    collectedAt*: string
      ## The instant the observation was taken.
    artifactDigest*: string
      ## The integrity digest of the bytes the qualified invocation actually
      ## produced, empty when no invocation produced a document.
      ##
      ## This is the digest of the **captured artifact** - the stdout of the
      ## bounded invocation, exactly as it was received - and not of a
      ## re-serialisation of the decoded document. A digest over the decoded
      ## form would describe this project's interpretation of the bytes rather
      ## than the bytes themselves, so a reader could not check the claim
      ## against what the producer wrote.
      ##
      ## A digest is an **integrity check** over the preserved bytes. It is not
      ## a proof of provenance: it says that the bytes this pass held are the
      ## bytes this pass digested, not that the producer of those bytes was
      ## the producer this pass intended to invoke.
    artifact*: string
      ## The **captured artifact** itself: the stdout of the bounded
      ## invocation, exactly as it was received.
      ##
      ## The digest above names these bytes, and these bytes are what the
      ## digest is over. Without them the digest is a claim about bytes
      ## nobody can obtain, and a reader cannot check it.
      ##
      ## The artifact is carried in the observation so that it can be
      ## **retained** in the invocation-owned evidence bundle, where it can be
      ## retrieved and hashed independently of this pass. It is not a
      ## content-addressed store: the bundle holds the bytes, and the
      ## manifest names them.

func capabilityUnsupportedText*(text: string): bool =
  ## Whether an invocation failure says the utility does not know the option it
  ## was given. This is how the absence of the interface is observed: the
  ## utility itself refuses it, which no version number has to predict.
  let lowered = text.toLowerAscii()
  lowered.contains("invalid option") or lowered.contains("unrecognized option") or
    lowered.contains("unknown option") or lowered.contains("no such option")

func documentVersionQualified*(document: ZfsStatusDocument): bool =
  ## True when the document states the interface version this build qualifies.
  document.versionStated and document.command == SupportedDocumentCommand and
    document.major == SupportedDocumentMajor and
    document.minor == SupportedDocumentMinor

func classifyDecoding*(document: ZfsStatusDocument): ProviderOutcome =
  ## The provider outcome of a decoded or refused document.
  ##
  ## A document that names a version this build does not qualify is an
  ## interface question: the backend is real and it speaks, but it does not
  ## speak this contract, so the obligation is **unsupported** and stays open.
  ## A document that names no version, or that cannot be parsed at all, is an
  ## **invalid** answer. A decoded document with gaps is **partial**: the
  ## members that were read are kept, and the gap is not forgotten.
  if document.decoded:
    if completeCoverage(document):
      poComplete
    else:
      poPartial
  elif document.versionStated:
    poUnsupported
  else:
    poInvalid

proc parseZpoolVersion*(text: string): tuple[ok: bool, major: int, minor: int,
                                             stated: string] =
  ## The version the status utility states, as `zpool-2.4.2-pve1` does.
  ##
  ## The stated text is preserved even when it parses, because it is the
  ## provenance of the qualified interface. It is **not** the evidence that
  ## the interface exists: that question is answered by invoking the interface.
  var digits = ""
  var sawDigit = false
  var parts: seq[string] = @[]
  for ch in text:
    if ch in {'0' .. '9'}:
      digits.add ch
      sawDigit = true
    else:
      if sawDigit:
        parts.add digits
        digits = ""
        sawDigit = false
      if parts.len >= 3:
        break
  if sawDigit and digits.len > 0 and parts.len < 3:
    parts.add digits
  let stated = text.strip()
  if parts.len < 2:
    return (ok: false, major: -1, minor: -1, stated: stated)
  var major, minor = 0
  try:
    major = parseInt(parts[0])
    minor = parseInt(parts[1])
  except ValueError:
    return (ok: false, major: -1, minor: -1, stated: stated)
  (ok: true, major: major, minor: minor, stated: stated)

when defined(ironkeeperTestSeams):
  var seamToolPath = ""
    ## The **isolated test seam** of the status backend. It names an
    ## executable a witness produced; it never supplies a document, an
    ## outcome or a verdict. Production code never reads or writes it.

  proc installZfsStatusTool*(path: string) =
    ## Point the backend invocation at one fixture executable.
    seamToolPath = path

  proc clearZfsStatusTool*() =
    ## Return to the canonical locations of the host.
    seamToolPath = ""

proc resolveZpool*(): string =
  ## The canonical executable of the status utility, or the empty text.
  when defined(ironkeeperTestSeams):
    if seamToolPath.len > 0:
      if fileExists(seamToolPath):
        return seamToolPath
      return ""
  for candidate in ZpoolCanonicalPaths:
    if fileExists(candidate):
      return candidate
  ""

proc runZpool*(args: seq[string]): tuple[ok: bool, exec: ExecResult,
                                         failure: string] =
  ## Invoke the status utility once, bounded, with its exact arguments.
  let tool = resolveZpool()
  if tool.len == 0:
    return (ok: false, exec: ExecResult(), failure: "no zpool utility exists " &
      "at " & ZpoolCanonicalPaths.join(" or "))
  let exec = runTool(ExecRequest(path: tool, args: args,
    limits: ExecLimits(deadlineMs: StatusDeadlineMs,
                       maxStdoutBytes: StatusMaxStdoutBytes,
                       maxStderrBytes: 64 * 1024)))
  result.exec = exec
  case exec.outcome
  of eoSucceeded:
    if exec.stdoutTruncated:
      result.failure = "the status document exceeded " & $StatusMaxStdoutBytes &
        " bytes and was truncated"
    else:
      result.ok = true
  of eoNonZeroExit:
    result.failure = "the status utility exited with " & $exec.exitCode &
      (if exec.stderr.strip().len > 0: ": " & exec.stderr.strip() else: "")
  of eoTimedOut:
    result.failure = "the status utility exceeded " & $StatusDeadlineMs & " ms"
  of eoLaunchFailed:
    result.failure = "the status utility could not be executed: " & exec.message
  of eoOutputLimit:
    result.failure = "the status utility produced more output than the bound " &
      "allows"
  of eoSignalled:
    result.failure = "the status utility was terminated by signal " & $exec.signal

proc zfsSubsystemObserved*(sysfsRoot, procRoot: string):
    tuple[present: bool, source: string, observable: bool, failure: string] =
  ## Whether the ZFS subsystem states that it is loaded.
  ##
  ## This is what separates "no pool can be imported" from "the state of the
  ## subsystem could not be observed". An unobservable subsystem is never
  ## reported as absent, and an absent subsystem is a **positive** observation
  ## that no imported pool can hold a device.
  let module = sysfsRoot / "module" / "zfs"
  if dirExists(module) or fileExists(module):
    return (present: true, source: module, observable: true, failure: "")
  let filesystems = procRoot / "filesystems"
  if fileExists(filesystems):
    try:
      for line in readFile(filesystems).splitLines:
        let entry = line.strip()
        if entry == "zfs" or entry.endsWith("\tzfs") or entry.endsWith(" zfs"):
          return (present: true, source: filesystems, observable: true,
                  failure: "")
      return (present: false, source: filesystems, observable: true, failure: "")
    except CatchableError as error:
      return (present: false, source: "", observable: false, failure: "the " &
        "filesystem list could not be read: " & error.msg)
  # No `filesystems` list. The procfs directory itself is the next authority:
  # the ZFS module creates a `spl` entry the moment it is loaded, and a procfs
  # that can be listed and names no such entry has positively reported that the
  # module is not loaded. A procfs that cannot be listed has reported nothing,
  # and nothing is never reported as absence.
  var entries: seq[string] = @[]
  var failure = ""
  var listed = true
  if not dirExists(procRoot):
    return (present: false, source: "", observable: false, failure: "the " &
      "procfs root " & procRoot & " does not exist in this observation, so the " &
      "state of the ZFS subsystem cannot be observed")
  try:
    for kind, path in walkDir(procRoot):
      entries.add path.lastPathPart
  except CatchableError as error:
    listed = false
    failure = "the procfs root " & procRoot & " cannot be listed: " & error.msg
  if not listed:
    return (present: false, source: "", observable: false,
            failure: failure & ", so the state of the ZFS subsystem cannot " &
              "be observed")
  if entries.contains("spl") or entries.contains("zfs"):
    return (present: true, source: procRoot, observable: true, failure: "")
  (present: false, source: procRoot, observable: true, failure: "")

proc observeZfsStatus*(sysfsRoot, procRoot: string,
                       collectedAt: string = ""): ZfsStatusObservation =
  ## Ask the ZFS backend of this host which pools it has imported: once,
  ## bounded, through the qualified interface.
  ##
  ## The observation belongs to the pass that runs it - the instant is the
  ## instant of the pass - and no part of the answer is a value the caller
  ## supplied. Every failure mode is named, and an observation that could not
  ## be made leaves the provider unavailable, unsupported or invalid: the
  ## absence of a successful observation is never the absence of a pool.
  let taken = (if collectedAt.len > 0: collectedAt else: nowUtc())
  result = ZfsStatusObservation(outcome: poUnavailable, collectedAt: taken)
  let subsystem = zfsSubsystemObserved(sysfsRoot, procRoot)
  if not subsystem.observable:
    result.outcome = poUnavailable
    result.reason = subsystem.failure
    result.failures.add result.reason
    return
  if not subsystem.present:
    result.outcome = poComplete
    result.reason = subsystem.source & " states no ZFS subsystem, so no " &
      "imported pool holds a device"
    return
  let tool = resolveZpool()
  if tool.len == 0:
    result.outcome = poUnavailable
    result.reason = "the ZFS subsystem is loaded but no zpool utility exists " &
      "at " & ZpoolCanonicalPaths.join(" or ") & ", so the imported pools " &
      "cannot be enumerated"
    result.failures.add result.reason
    return
  result.toolPath = tool
  let version = runZpool(@["--version"])
  if version.ok:
    result.toolVersion = parseZpoolVersion(version.exec.stdout &
      version.exec.stderr).stated
  else:
    # The version is provenance, not the answer to any obligation. Its absence
    # is recorded, and the qualified invocation still runs, because capability
    # is decided by what that invocation produces.
    result.toolVersion = "unstated"
    result.failures.add "the status utility at " & tool & " did not state a " &
      "version: " & version.failure
  let status = runZpool(StatusArguments)
  result.attempted = true
  if not status.ok:
    if capabilityUnsupportedText(status.failure):
      result.outcome = poUnsupported
      result.reason = "the status utility at " & tool & " rejects the " &
        "machine-readable status interface: " & status.failure & "; the " &
        "membership obligation is left open rather than guessed at"
    else:
      result.outcome = poUnavailable
      result.reason = status.failure
    result.failures.add result.reason
    return
  result.document = decodeStatusDocument(status.exec.stdout)
  # The digest is taken over the bytes the invocation actually produced, before
  # anything of this project's own interpretation enters. A digest over the
  # decoded document would describe the interpretation rather than the artifact.
  #
  # The **bytes themselves** are kept with the digest. A digest over bytes
  # that are not retained is a claim nobody can check, so the artifact
  # travels with the observation and can be written into the
  # invocation-owned evidence bundle, where it is retrieved and hashed
  # independently of this pass.
  result.artifact = status.exec.stdout
  result.artifactDigest = sha256(status.exec.stdout.toOpenArrayByte(0,
    status.exec.stdout.high))
  result.outcome = classifyDecoding(result.document)
  if not result.document.decoded:
    for issue in result.document.issues:
      result.failures.add issue
    result.reason = (if result.document.issues.len > 0:
        result.document.issues[0]
      else:
        "the status document of " & tool & " was refused")
    return
  for pool in result.document.pools:
    result.pools.add pool.name
  if result.outcome == poPartial:
    for issue in result.document.issues:
      result.failures.add issue
    result.reason = (if result.document.issues.len > 0:
        result.document.issues[0]
      elif result.document.unknownVdevTypes.len > 0:
        "the status document publishes the vdev class(es) " &
        result.document.unknownVdevTypes.join(", ") & ", which this contract " &
        "does not qualify, so their members are not coverage"
      elif result.document.unknownContainers.len > 0:
        "the status document publishes the container(s) " &
        result.document.unknownContainers.join(", ") & ", which this contract " &
        "does not qualify"
      else:
        "the status document reached a bound, so its topology was not read " &
        "completely")
  elif result.outcome == poComplete and result.document.emptyInventory:
    result.reason = "the ZFS subsystem is loaded and the qualified status " &
      "interface published no imported pool, so no imported pool holds a device"

func providerResult*(observation: ZfsStatusObservation): ProviderResult =
  ## The provider result of one status observation.
  ##
  ## The outcome is the **observation's** outcome, and the source version names
  ## both the backend that was invoked and the document version that was
  ## actually read. An unavailable or unsupported interface is reported as such
  ## and never as "no pool": the coverage of the obligation stays open until
  ## the membership was actually observed.
  var reason = observation.reason
  if reason.len == 0:
    reason = $observation.pools.len & " imported pool(s) and " &
      $observation.document.nodeCount & " vdev node(s) published their " &
      "topology through " & ZfsStatusInterface
  ProviderResult(provider: pvZfsActiveMembership, outcome: observation.outcome,
    reason: reason, source: ZfsStatusInterface,
    sourceVersion: observation.toolVersion & " / " &
      versionLabel(observation.document))

func worstOutcome*(a, b: ProviderOutcome): ProviderOutcome =
  ## The more severe of two outcomes.
  ##
  ## A pass reports the worst thing it actually established, never the more
  ## favourable of two half-observations.
  func severity(outcome: ProviderOutcome): int =
    case outcome
    of poComplete: 0
    of poPartial: 1
    of poUnsupported: 2
    of poInvalid: 3
    of poUnavailable: 4
    of poNotReported: 5
  if severity(b) > severity(a): b else: a

func providerResult*(status: ZfsStatusObservation,
                     membership: ZfsMembershipObservation): ProviderResult =
  ## The one provider result of the status invocation **and** the binding of the
  ## members that invocation published.
  ##
  ## One obligation, one result: `providers.nim` counts a second result for the
  ## same provider as a contradiction, so the document and the binding of that
  ## document are merged here instead of being reported side by side. The merged
  ## outcome is the worse of the two and the reason names which half left the
  ## coverage open. A qualified document that published no imported pool leaves
  ## the membership observation complete with no member, so a qualified empty
  ## inventory stays a negative answer to the membership question rather than an
  ## unavailable provider.
  # The binding only speaks when there was a document to bind. A status
  # observation that never produced a decodable document left the membership
  # observation unperformed, and an unperformed observation is not an outcome:
  # treating its empty default as `not_reported` would hide the failure mode
  # that actually happened - the backend was not reached, refused the interface
  # or answered nothing decodable.
  var outcome = status.outcome
  var reason = status.reason
  if status.document.decoded:
    outcome = worstOutcome(outcome, membership.outcome)
    if membership.reason.len > 0 and
        (reason.len == 0 or status.outcome == poComplete):
      reason = membership.reason
  var source = ZfsStatusInterface
  if membership.bindings.len > 0:
    source = MembershipSource
  var version = status.toolVersion & " / " & versionLabel(status.document)
  if status.artifactDigest.len > 0:
    # The digest of the captured artifact travels with the version label, so
    # that a reader of the result can name the exact bytes the claim rests on.
    # It is an integrity check over those bytes and never a proof of provenance.
    version = version & " sha256:" & status.artifactDigest
  ProviderResult(provider: pvZfsActiveMembership, outcome: outcome, reason: reason,
    source: source, sourceVersion: version)




