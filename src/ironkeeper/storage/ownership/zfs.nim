## The active ZFS membership provider.
##
## A device that is a member of an **imported** ZFS pool is owned by that
## pool, and an ownership assessment that cannot say whether the subject is a
## pool member is not a complete assessment. This module establishes that
## fact from an **established** ZFS interface rather than by reading device
## sectors: the ZFS kernel module publishes the state of every imported pool
## through its kstat tree,
##
## ```text
## <proc>/spl/kstat/zfs/<pool>/vdev-<n>
## ```
##
## whose rows name the vdev's current `path`, its `devid` and its `state`.
## Reading that tree is what the ZFS event daemon and the distribution tooling
## do; Ironkeeper does not reimplement ZFS label parsing and does not probe a
## device to answer an active-membership question.
##
## ## Absence is observed, not assumed
##
## Three states are distinct and are never collapsed into one another:
##
##   * the procfs root **cannot be listed**: the provider is unavailable, and
##     nothing is concluded;
##   * procfs lists no `spl` entry: the ZFS module is not loaded, so no
##     imported pool can hold a device - a positive observation of absence;
##   * `spl` exists but `spl/kstat/zfs` does not: the module is loaded and no
##     pool is imported - again a positive observation of absence.
##
## A vdev whose `path` cannot be resolved to a block device is reported, never
## dropped: an unresolved member leaves the coverage partial.

import std/[os, strutils, tables]

from ironkeeper/storage/ownership.types import OwnershipEvidence, EvidenceCategory,
  EvidenceStatus, ecZfsLabel, esPresent
from ironkeeper/storage/ownership.providers import ProviderId, ProviderOutcome,
  ProviderResult, pvZfsActiveMembership, poComplete, poPartial, poUnavailable
from ironkeeper/storage/documents import nowUtc

const ZfsKstatSource* = "procfs_zfs_kstat"
  ## The stable source name of this provider's observations.
const zfsKstatRelativeRoot = "spl/kstat/zfs"
  ## The kstat directory of the imported pools, relative to the procfs root.
const zfsModuleRelativeEntry = "spl"
  ## The procfs entry the ZFS module creates when it is loaded.

type
  ZfsMember* = object
    ## One vdev of one imported pool, as the kernel published it.
    pool*: string
      ## The name of the imported pool.
    vdev*: string
      ## The kstat name of the vdev, for example `vdev-0`.
    state*: string
      ## The state of the vdev, as the kernel stated it.
    devid*: string
      ## The vdev identifier the kernel stated.
    path*: string
      ## The device path the kernel stated for the vdev.
    subjectKey*: string
      ## The resolved device number as `major:minor`, or empty when the path
      ## did not resolve to a block device.
    sourcePath*: string
      ## The kstat file this member was read from.
    unresolved*: bool
      ## True when the stated path did not resolve to a block device.
    failure*: string
      ## Why the member could not be resolved.

  ZfsObservation* = object
    ## The outcome of one active-membership observation.
    performed*: bool
      ## True when the observation ran.
    outcome*: ProviderOutcome
      ## The provider outcome: complete, partial or unavailable.
    pools*: seq[string]
      ## The imported pools the kernel published.
    members*: seq[ZfsMember]
      ## The vdevs of those pools.
    reason*: string
      ## Why the observation is partial or unavailable.
    collectedAt*: string
      ## The instant the observation was taken.

func unquote(value: string): string =
  ## The kstat rows quote a string value; the quotes are not part of it.
  if value.len >= 2 and value[0] == '"' and value[^1] == '"':
    value[1 .. ^2]
  else:
    value

func rowValue(line, key: string): string =
  ## The value of one named row of a kstat vdev file.
  ##
  ## A kstat row is `<name> <type> <data> ...`; the name is the first field
  ## and the data is the third. Only the fields the provider needs are read,
  ## and nothing is inferred from a missing row.
  var fields: seq[string] = @[]
  for field in line.splitWhitespace:
    if field.len > 0:
      fields.add field
  if fields.len < 1 or fields[0] != key:
    return ""
  if fields.len >= 3:
    unquote(fields[2])
  elif fields.len == 2:
    unquote(fields[1])
  else:
    ""

proc parseVdev(text, pool, vdev, sourcePath: string): ZfsMember =
  ## Read the membership rows of one published vdev.
  result = ZfsMember(pool: pool, vdev: vdev, sourcePath: sourcePath)
  for line in text.splitLines:
    let path = rowValue(line, "path")
    if path.len > 0 and result.path.len == 0:
      result.path = path
    let devid = rowValue(line, "devid")
    if devid.len > 0 and result.devid.len == 0:
      result.devid = devid
    let state = rowValue(line, "state")
    if state.len > 0 and result.state.len == 0:
      result.state = state
  if result.path.len == 0:
    result.unresolved = true
    result.failure = "the kstat vdev file " & sourcePath & " states no path"

func bindPath(path: string, pathToKey: Table[string, string]):
    tuple[ok: bool, key: string, failure: string] =
  ## The device number a stated kstat path belongs to.
  ##
  ## The binding uses the **inventory mapping** this invocation already built
  ## from sysfs: the mapping is how every other provider in this project names
  ## a device, so the ZFS provider does not invent a second identity path. A
  ## path that the inventory does not name is **reported**, never dropped and
  ## never guessed at: an ownership answer built on an unresolved member would
  ## be a guess about a device this invocation has not identified.
  if path.len == 0:
    return (false, "", "the kstat vdev states no path")
  if pathToKey.contains(path):
    return (true, pathToKey[path], "")
  (false, "", "the kstat vdev path " & path & " is not a device this " &
    "invocation identified, so its membership is not bound")

proc listEntries(root: string): tuple[ok: bool, names: seq[string], failure: string] =
  ## The entries of one procfs directory.
  if not dirExists(root):
    return (false, @[], "the directory " & root & " does not exist")
  try:
    for kind, path in walkDir(root):
      if kind in {pcDir, pcFile}:
        # `walkDir` yields the full path; the provider needs the entry name,
        # because that is what it compares against (`spl`, a pool name, a
        # `vdev-<n>` row) and what it joins back onto the root.
        result.names.add path.lastPathPart
    (true, result.names, "")
  except CatchableError as error:
    (false, @[], "the directory " & root & " cannot be listed: " & error.msg)

proc observeZfsMembership*(procRoot: string, pathToKey: Table[string, string],
                           collectedAt: string = ""): ZfsObservation =
  ## Observe which devices the **imported** ZFS pools currently hold.
  ##
  ## The three states of the kstat tree are distinguished explicitly, and an
  ## observation that could not be made leaves the provider unavailable: the
  ## absence of a successful observation is never the absence of a pool.
  let taken = (if collectedAt.len > 0: collectedAt else: nowUtc())
  result = ZfsObservation(performed: true, outcome: poComplete, collectedAt: taken)
  let procListing = listEntries(procRoot)
  if not procListing.ok:
    result.outcome = poUnavailable
    result.reason = procListing.failure & ", so the state of the ZFS module " &
      "cannot be observed"
    return
  if not procListing.names.contains(zfsModuleRelativeEntry):
    result.reason = "procfs states no " & zfsModuleRelativeEntry & " entry, so " &
      "the ZFS module is not loaded and no imported pool holds a device"
    return
  let kstatRoot = procRoot / zfsKstatRelativeRoot
  if not dirExists(kstatRoot):
    result.reason = "the ZFS module is loaded but " & kstatRoot & " does not " &
      "exist, so no pool is imported"
    return
  let poolListing = listEntries(kstatRoot)
  if not poolListing.ok:
    result.outcome = poUnavailable
    result.reason = poolListing.failure & ", so the imported pools cannot be " &
      "enumerated"
    return
  for pool in poolListing.names:
    if pool.startsWith("vdev") or pool.startsWith("all-vdevs"):
      continue
    let poolDir = kstatRoot / pool
    let poolListing2 = listEntries(poolDir)
    if not poolListing2.ok:
      result.outcome = poPartial
      result.reason = poolListing2.failure
      continue
    result.pools.add pool
    for entry in poolListing2.names:
      if not entry.startsWith("vdev-"):
        continue
      let sourcePath = poolDir / entry
      var text = ""
      try:
        text = readFile(sourcePath)
      except CatchableError as error:
        result.outcome = poPartial
        result.members.add ZfsMember(pool: pool, vdev: entry, sourcePath: sourcePath,
          unresolved: true, failure: "the kstat vdev file cannot be read: " &
            error.msg)
        continue
      var member = parseVdev(text, pool, entry, sourcePath)
      if not member.unresolved:
        let resolved = bindPath(member.path, pathToKey)
        if not resolved.ok:
          member.unresolved = true
          member.failure = resolved.failure
        else:
          member.subjectKey = resolved.key
      if member.unresolved and result.outcome == poComplete:
        result.outcome = poPartial
        if result.reason.len == 0:
          result.reason = member.failure
      result.members.add member
  if result.pools.len == 0 and result.reason.len == 0:
    result.reason = kstatRoot & " publishes no imported pool"

func providerResult*(observation: ZfsObservation): ProviderResult =
  ## The provider result of one observation.
  ##
  ## The outcome is the **observation's** outcome. An unavailable kstat tree
  ## is reported as unavailable, never as "no pool": the assessment of a
  ## consumer stays incomplete until the membership was actually observed.
  var reason = observation.reason
  if reason.len == 0:
    reason = $observation.pools.len & " imported pool(s) and " &
      $observation.members.len & " vdev(s) published their membership"
  ProviderResult(provider: pvZfsActiveMembership, outcome: observation.outcome,
    reason: reason, source: ZfsKstatSource, sourceVersion: "kstat-v1")

func evidenceOf*(observation: ZfsObservation, registration: string,
                 collectedAt: string): seq[OwnershipEvidence] =
  ## The membership evidence of one observation.
  ##
  ## Only a member whose stated path resolved to a **block device** becomes
  ## evidence about that device: the claim names the pool, the vdev and the
  ## state the kernel published, and the relationship carries the pool and the
  ## vdev identity so that a consumer can bind the claim to the pool it came
  ## from. An unresolved member is deliberately absent from this list; it is
  ## carried by the provider result instead, so that it leaves the coverage
  ## partial rather than silently disappearing.
  for member in observation.members:
    if member.unresolved or member.subjectKey.len == 0:
      continue
    result.add OwnershipEvidence(
      evidenceId: "zfs-" & member.pool & "-" & member.vdev,
      subject: member.subjectKey, registration: registration,
      source: ZfsKstatSource, sourceVersion: "kstat-v1",
      scope: member.sourcePath, collectedAt: collectedAt,
      category: ecZfsLabel, status: esPresent,
      claim: "the imported ZFS pool " & member.pool & " holds " & member.path &
        " as " & member.vdev & " in state " &
        (if member.state.len > 0: member.state else: "unstated"),
      relationships: @["pool:" & member.pool, "vdev:" & member.vdev,
        "devid:" & (if member.devid.len > 0: member.devid else: "unstated"),
        "state:" & (if member.state.len > 0: member.state else: "unstated")],
      rawReference: member.sourcePath)
