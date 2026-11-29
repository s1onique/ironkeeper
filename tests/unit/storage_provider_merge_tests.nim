## Unit tests of the additional-provider merge path.
##
## The merge path is the branch of the ownership reconciliation that folds the
## results of providers which ran outside the passive sysfs/procfs observation
## - a bounded metadata probe, for example - into the manifest the same pass
## produced. The witnesses here exercise that production branch directly and
## refuse anything that would let an additional result **displace** what the
## pass itself observed: a caller must not be able to turn a `partial`
## observation into a `complete` one by supplying a second result, and a
## contradiction must not be resolved by preferring whichever entry arrived
## later.
##
## The fixtures are synthetic sysfs and procfs trees. No test opens a device.

import std/[os, strutils]

import testkit

from ironkeeper/storage/ownership.graph import buildGraph
from ironkeeper/storage/ownership.mounts import enumerateNamespaces
from ironkeeper/storage/ownership.reconcile import collectOwnership, OwnershipReport
from ironkeeper/storage/ownership.providers import ProviderId, ProviderOutcome,
  ProviderResult, providerName, outcomeName, requiredProviders, resultFor,
  outcomeCounts, evaluateCompleteness, pvBlockGraph, pvBlockDependencies, pvSwap,
  pvRawConsumers, pvResidualSignature, pvLvmResidual,
  poComplete, poPartial, poUnavailable, poNotReported

proc witness(what, evidence: string) =
  ## Print one provider-merge witness and its observed evidence.
  echo "provider-merge witness: ", what, " | observed: ", evidence

proc outcomesOf(report: OwnershipReport, id: ProviderId): string =
  ## The outcomes the manifest carries for one provider, in manifest order.
  var parts: seq[string] = @[]
  for entry in report.providers:
    if entry.provider == id:
      parts.add outcomeName(entry.outcome) & '@' & entry.source
  parts.join(",")

proc writeFixture(path: string, content: string) =
  ## Write one fixture file, creating the directory that holds it.
  createDir(path.parentDir())
  writeFile(path, content)

proc buildSysfs(root: string) =
  ## A synthetic sysfs tree holding one whole disk.
  ##
  ## The tree is complete, so the pass **establishes** the block-graph
  ## obligation itself: whatever an additional result later claims about that
  ## provider is a claim about an obligation this pass already observed.
  let devices = root / "devices/pci0/block"
  let blockDir = root / "class/block"
  let numbers = root / "dev/block"
  createDir(devices)
  createDir(blockDir)
  createDir(numbers)
  writeFixture(devices / "sdb/dev", "8:16\n")
  writeFixture(devices / "sdb/size", "2097152\n")
  writeFixture(devices / "sdb/diskseq", "42\n")
  createSymlink("../../devices/pci0/block/sdb", blockDir / "sdb")
  createSymlink("../../devices/pci0/block/sdb", numbers / "8:16")

proc buildProcfs(root: string) =
  ## A synthetic procfs tree with one namespace and no mount of the subject.
  createDir(root / "1/ns")
  createSymlink("mnt:[4026531840]", root / "1/ns/mnt")
  writeFixture(root / "1/mountinfo",
    "36 35 253:0 / /srv rw,relatime shared:1 - ext4 /dev/vdb1 rw\n")

func passResult(provider: ProviderId, outcome: ProviderOutcome,
                reason = "", source = "synthetic-probe"): ProviderResult =
  ## One additional-provider result, as a real bounded probe reports it.
  ProviderResult(provider: provider, outcome: outcome, reason: reason,
                 source: source)

proc runSuite*(): int =
  var t = newTestSuite("storage-provider-merge")
  let temp = uniqueTempDir("ironkeeper-provider-merge")
  let sysRoot = temp / "sys"
  let procRoot = temp / "proc"
  buildSysfs(sysRoot)
  buildProcfs(procRoot)

  let graph = buildGraph(sysRoot, "2026-01-01T00:00:00Z", "2026-01-01T00:00:01Z")
  let namespaces = enumerateNamespaces(procRoot)
  let swapProvider = ProviderResult(provider: pvSwap, outcome: poComplete,
                                    source: "procfs")
  proc pass(extra: seq[ProviderResult]): OwnershipReport =
    collectOwnership("8:16", "sdb", "authoritative", "42", graph,
                     namespaces.records, namespaces.coverage, @[],
                     swapProvider, extra, "2026-01-01T00:00:01Z")

  # The pass establishes the core providers itself, so an additional result
  # aimed at one of them meets an established observation.
  let baseline = pass(@[])
  t.checkEq("the pass establishes the block-graph obligation completely",
            outcomesOf(baseline, pvBlockGraph), "complete@sysfs")
  witness("the pass establishes block_graph", outcomesOf(baseline, pvBlockGraph))

  # ---- 1. an additional result fills an obligation nobody observed ---------
  let gapFilled = pass(@[passResult(pvResidualSignature, poComplete)])
  t.checkEq("the additional result of an unobserved obligation is carried once",
            outcomeCounts(gapFilled.providers, pvResidualSignature), 1)
  t.checkEq("the additional result covers that obligation",
            outcomesOf(gapFilled, pvResidualSignature),
            "complete@synthetic-probe")
  witness("an additional result fills the residual-signature obligation",
          outcomesOf(gapFilled, pvResidualSignature))
  # A placeholder is the statement that nobody looked. It is a gap, not an
  # established observation, so it must not survive next to the result that
  # closes it.
  var placeholders = 0
  for entry in gapFilled.providers:
    if entry.provider == pvResidualSignature and entry.outcome == poNotReported:
      placeholders += 1
  t.checkEq("the placeholder of a closed obligation does not survive",
            placeholders, 0)
  let baselineOpen = resultFor(baseline.providers, pvResidualSignature)
  t.checkEq("the same obligation stays open when nothing covered it",
            outcomeName(baselineOpen.outcome), "not_reported")
  witness("the residual-signature obligation without an additional result",
          outcomeName(baselineOpen.outcome))

  # ---- 2. no-replace: an established core observation is retained ----------
  let challenged = pass(@[passResult(pvBlockGraph, poPartial,
    "the probe claims the graph was only partly readable")])
  t.checkEq("the established observation of the block graph is still carried",
            outcomesOf(challenged, pvBlockGraph), "complete@sysfs,partial@synthetic-probe")
  t.checkEq("the additional result did not displace the established one",
            $resultFor(challenged.providers, pvBlockGraph).outcome, $poComplete)
  let challengedCompleteness = evaluateCompleteness(challenged.providers,
    requiredProviders(true))
  var graphContradictory = false
  for id in challengedCompleteness.contradictions:
    if id == pvBlockGraph:
      graphContradictory = true
  t.check("the challenged obligation is contradictory, not complete",
          graphContradictory)
  t.check("the challenged manifest is not complete", not challengedCompleteness.complete)
  var namedContradiction = false
  for finding in challenged.findings:
    if finding.contains("while this collection observed") and
        finding.contains("obligation stays contradictory"):
      namedContradiction = true
  t.check("the manifest names which outcome the collection observed",
          namedContradiction)
  witness("an additional partial result against the established complete one",
          outcomesOf(challenged, pvBlockGraph))
  # The same attack aimed at an obligation the pass derived from the graph:
  # the additional result cannot retire the observation the pass made.
  let derivedChallenged = pass(@[passResult(pvLvmResidual, poComplete),
                                 passResult(pvBlockDependencies, poComplete),
                                 passResult(pvBlockDependencies, poUnavailable,
                                   "a second claim about the same obligation")])
  # The doubling is itself recorded: the manifest carries the collection's own
  # `not_reported` placeholder for an obligation that answered twice, so an
  # obligation that contradicts itself is never counted as covered.
  t.checkEq("every claim about the transitive consumers is preserved",
            outcomesOf(derivedChallenged, pvBlockDependencies),
            "complete@sysfs,complete@synthetic-probe,unavailable@synthetic-probe," &
            "not_reported@collection")
  witness("three claims about block_dependencies are all preserved",
          outcomesOf(derivedChallenged, pvBlockDependencies))

  # ---- 3. a contradiction is never resolved by the later entry -------------
  let contradictory = pass(@[passResult(pvRawConsumers, poComplete),
                             passResult(pvRawConsumers, poUnavailable,
                               "the second read of the same obligation failed")])
  let carried = outcomeCounts(contradictory.providers, pvRawConsumers)
  t.check("both contradictory results are carried", carried >= 2)
  var sawComplete, sawUnavailable = false
  for entry in contradictory.providers:
    if entry.provider == pvRawConsumers:
      if entry.outcome == poComplete: sawComplete = true
      if entry.outcome == poUnavailable: sawUnavailable = true
  t.check("the earlier complete result is not dropped by the later failure",
          sawComplete and sawUnavailable)
  let contradictoryCompleteness = evaluateCompleteness(contradictory.providers,
    requiredProviders(true))
  var rawContradictory = false
  for id in contradictoryCompleteness.contradictions:
    if id == pvRawConsumers:
      rawContradictory = true
  t.check("the doubled obligation is contradictory", rawContradictory)
  witness("two contradictory results of raw_consumers",
          outcomesOf(contradictory, pvRawConsumers))

  # ---- 4. an agreeing duplicate is refused rather than silently merged -----
  let duplicated = pass(@[passResult(pvLvmResidual, poComplete),
                          passResult(pvLvmResidual, poComplete)])
  var agreeing = 0
  for entry in duplicated.providers:
    if entry.provider == pvLvmResidual and entry.outcome == poComplete:
      agreeing += 1
  t.checkEq("the agreeing duplicate is not carried twice", agreeing, 1)
  let duplicatedCompleteness = evaluateCompleteness(duplicated.providers,
    requiredProviders(true))
  var residualContradictory = false
  for id in duplicatedCompleteness.contradictions:
    if id == pvLvmResidual:
      residualContradictory = true
  t.check("a provider that reported twice still leaves the obligation open",
          residualContradictory)
  witness("the duplicated lvm_residual obligation is left open",
          outcomesOf(duplicated, pvLvmResidual))

  # ---- 5. the pass stays complete when nothing contradicts it --------------
  let coherent = pass(@[passResult(pvZfsActiveMembership, poComplete),
                        passResult(pvZfsResidualLabel, poComplete),
                        passResult(pvLvmResidual, poComplete),
                        passResult(pvMdResidual, poComplete),
                        passResult(pvRawConsumers, poComplete),
                        passResult(pvResidualSignature, poComplete)])
  let coherentCompleteness = evaluateCompleteness(coherent.providers,
    requiredProviders(true))
  t.check("a pass whose additional results close the open obligations is " &
          "complete", coherentCompleteness.complete)
  witness("the coherent pass is complete",
          $coherentCompleteness.missing.len & " missing, " &
          $coherentCompleteness.unresolved.len & " unresolved")

  removeDir(temp)
  t.finish()

when isMainModule:
  quit(runSuite())
