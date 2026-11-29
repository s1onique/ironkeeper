## Unit tests of the active ZFS membership provider.
##
## The provider answers one question that an ownership assessment cannot skip:
## does an **imported** ZFS pool hold the subject right now? A pool member is
## an owner, so an assessment that never asked the question is not a complete
## assessment, however well it covered everything else.
##
## The witnesses drive the production observation over synthetic procfs kstat
## trees. They refuse the collapse of three distinct states - a procfs that
## cannot be read, a module that is not loaded, and a loaded module with no
## imported pool - into one another, and they refuse any conclusion drawn from
## a vdev whose stated path this invocation never identified. No test opens a
## device: the binding of a stated path to a device number goes through the
## inventory mapping the invocation built from sysfs.

import std/[os, tables]

import testkit

from ironkeeper/storage/ownership/zfs import observeZfsMembership, providerResult,
  evidenceOf, ZfsObservation
from ironkeeper/storage/ownership.providers import ProviderResult, outcomeName,
  evaluateCompleteness, activeProviders, pvZfsActiveMembership,
  poComplete, poPartial, poUnavailable
from ironkeeper/storage/ownership.types import OwnershipEvidence

const subjectPath = "/dev/disk/by-id/wwn-0x5000c50000d0a2b1"
  ## The path one fixture pool states for the vdev that holds the subject.
const otherPath = "/dev/disk/by-id/wwn-0x5000c50099999999"
  ## The path a fixture pool states for a vdev this invocation did not
  ## identify.

proc witness(what, evidence: string) =
  ## Print one membership witness and the evidence that produced it.
  echo "zfs-membership witness: ", what, " | observed: ", evidence

proc writeFixture(path, content: string) =
  ## Write one fixture file, creating the directory that holds it.
  createDir(path.parentDir())
  writeFile(path, content)

func mapping(pairs: openArray[(string, string)]): Table[string, string] =
  ## The inventory mapping of one invocation, as sysfs discovery built it.
  result = initTable[string, string]()
  for pair in pairs:
    result[pair[0]] = pair[1]

func vdevFile(state, devid, path: string): string =
  ## One published vdev, in the kstat row layout the ZFS module writes.
  "kstat data for instance vdev-0:\n" &
  "name          type    data                          crtime        mtime\n" &
  "state         enum    " & state & "                 0             0\n" &
  "ashift        uint64  12                            0             0\n" &
  "devid         uint64  " & devid & "                 0             0\n" &
  "path          string  \"" & path & "\"              0             0\n"

func summary(observation: ZfsObservation): string =
  ## What one observation states, as the witness prints it.
  outcomeName(observation.outcome) & " pools=" & $observation.pools.len &
    " members=" & $observation.members.len

func assessmentState(providers: seq[ProviderResult]): string =
  ## How the **ownership assessment** stands when these are the only provider
  ## results. The assessment needs every active obligation, so the ZFS state
  ## shows up here as a missing or unresolved obligation.
  let completeness = evaluateCompleteness(providers, activeProviders())
  if completeness.complete: "complete"
  else:
    "incomplete missing=" & $completeness.missing.len &
      " unresolved=" & $completeness.unresolved.len &
      " zfsOpen=" & (if completeness.missing.contains(pvZfsActiveMembership) or
                      completeness.unresolved.contains(pvZfsActiveMembership) or
                      completeness.contradictions.contains(pvZfsActiveMembership):
                        "yes" else: "no")

proc runSuite*(): int =
  var t = newTestSuite("storage-zfs-membership")
  let temp = uniqueTempDir("ironkeeper-zfs")

  # ---- 1. procfs that cannot be read is not an absence of pools -----------
  let missing = observeZfsMembership(temp / "absent-proc", mapping(@[]))
  t.checkEq("an unreadable procfs leaves the provider unavailable",
            outcomeName(missing.outcome), "unavailable")
  t.checkContains("the refusal says the ZFS state cannot be observed",
                  missing.reason, "cannot be observed")
  t.checkEq("the provider result carries that state",
            outcomeName(providerResult(missing).outcome), "unavailable")
  t.checkContains("an unobserved membership leaves the assessment incomplete",
                  assessmentState(@[providerResult(missing)]), "zfsOpen=yes")
  witness("an unreadable procfs is not an absence of pools", summary(missing))

  # ---- 2. a module that is not loaded is an observed absence --------------
  let bareProc = temp / "proc-bare"
  createDir(bareProc / "1")
  let unloaded = observeZfsMembership(bareProc, mapping(@[]))
  t.checkEq("a procfs with no spl entry states the module is not loaded",
            outcomeName(unloaded.outcome), "complete")
  t.checkContains("the reason names the entry procfs does not state",
                  unloaded.reason, "spl")
  witness("a module that is not loaded is an observed absence",
          summary(unloaded))

  # ---- 3. a loaded module that imports no pool ----------------------------
  let loadedProc = temp / "proc-loaded"
  createDir(loadedProc / "spl")
  let noPool = observeZfsMembership(loadedProc, mapping(@[]))
  t.checkEq("a loaded module that imports no pool is a complete observation",
            outcomeName(noPool.outcome), "complete")
  t.checkContains("the reason says no pool is imported", noPool.reason,
                  "no pool is imported")
  witness("a loaded module with no imported pool", summary(noPool))
  # ---- 4. an imported pool holding the subject ----------------------------
  const poolDir = "spl/kstat/zfs/tank"
    ## The kstat directory of one imported pool, relative to the procfs root.
  const vdevPath = poolDir / "vdev-0"
    ## The published vdev row of that pool.
  let holdProc = temp / "proc-holding"
  writeFixture(holdProc / vdevPath,
               vdevFile("ONLINE", "14953472681121734567", subjectPath))
  let holding = observeZfsMembership(holdProc, mapping(@[(subjectPath, "8:16")]))
  t.checkEq("an imported pool holding the subject is observed completely",
            outcomeName(holding.outcome), "complete")
  t.checkEq("the pool is enumerated", holding.pools.len, 1)
  t.checkEq("the published vdev is enumerated", holding.members.len, 1)
  t.checkEq("the stated path is bound through the inventory mapping",
            holding.members[0].subjectKey, "8:16")
  t.checkEq("the vdev state the kernel stated is preserved",
            holding.members[0].state, "ONLINE")
  let membership = evidenceOf(holding, "42", holding.collectedAt)
  t.checkEq("the membership becomes evidence", membership.len, 1)
  t.checkEq("the evidence is about the bound device", membership[0].subject, "8:16")
  t.checkEq("the evidence carries the selected registration",
            membership[0].registration, "42")
  t.checkContains("the claim names the pool that holds the device",
                  membership[0].claim, "tank")
  t.check("the relationships carry the vdev identity the kernel stated",
          membership[0].relationships.contains("devid:14953472681121734567"))
  witness("an imported pool holds the subject",
          summary(holding) & " | claim: " & membership[0].claim)


  # ---- 5. a member this invocation never identified -----------------------
  let ambiguousProc = temp / "proc-ambiguous"
  writeFixture(ambiguousProc / vdevPath, vdevFile("ONLINE", "7", otherPath))
  let ambiguous = observeZfsMembership(ambiguousProc, mapping(@[]))
  t.checkEq("a member whose path was never identified leaves the observation " &
            "partial", outcomeName(ambiguous.outcome), "partial")
  t.checkEq("the unresolved member is reported, never dropped",
            ambiguous.members.len, 1)
  t.checkContains("the failure says the path belongs to no identified device",
                  ambiguous.members[0].failure, "not a device this invocation")
  t.checkEq("an unresolved member becomes no evidence about any device",
            evidenceOf(ambiguous, "42", ambiguous.collectedAt).len, 0)
  t.checkContains("an unresolved member leaves the assessment incomplete",
                  assessmentState(@[providerResult(ambiguous)]), "zfsOpen=yes")
  witness("a member whose path was never identified stays unresolved",
          summary(ambiguous))

  # ---- 6. a published vdev that cannot be read ----------------------------
  let unreadableProc = temp / "proc-unreadable"
  createDir(unreadableProc / vdevPath)
  let unreadable = observeZfsMembership(unreadableProc, mapping(@[]))
  t.checkEq("a published vdev that cannot be read is not an absent vdev",
            outcomeName(unreadable.outcome), "partial")
  t.checkEq("the vdev that could not be read is reported", unreadable.members.len, 1)
  witness("a vdev that cannot be read is not an absent vdev", summary(unreadable))

  # ---- 7. the assessment cannot be complete without this provider ---------
  let withoutZfs = evaluateCompleteness(@[], activeProviders())
  t.check("an assessment that never observed membership is incomplete",
          not withoutZfs.complete)
  t.check("membership is one of the obligations it lacks",
          withoutZfs.missing.contains(pvZfsActiveMembership))
  let withZfs = evaluateCompleteness(@[providerResult(holding)], activeProviders())
  t.check("an observed membership closes that obligation",
          not withZfs.missing.contains(pvZfsActiveMembership))

  removeDir(temp)
  t.finish()

when isMainModule:
  quit(runSuite())

