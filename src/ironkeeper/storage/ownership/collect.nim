## The passive collection of the ownership evidence.
##
## This module runs the providers and hands their observations to the
## reconciliation. It owns the **roots** of the observation, so that the
## providers stay free of any knowledge about where they read from.
##
## The collection is passive: it reads sysfs and procfs and it runs no
## tool. It opens no block device and it never writes anything.

import std/[os, strutils, tables]

from ironkeeper/storage/ownership.types import OwnershipEvidence
from ironkeeper/storage/ownership.providers import ProviderResult, ProviderOutcome,
  pvSwap, poComplete, poPartial, poUnavailable
from ironkeeper/storage/ownership/graph import BlockGraph, buildGraph, nodeOf
from ironkeeper/storage/ownership/mounts import MountRecord, NamespaceCoverage,
  enumerateNamespaces
from ironkeeper/storage/ownership/swap import SwapEntry, parseSwaps
from ironkeeper/storage/ownership/reconcile import OwnershipReport, collectOwnership
from ironkeeper/storage/documents import nowUtc

type
  OwnershipRoots* = object
    ## The roots the passive ownership collection reads.
    sysfsRoot*: string
      ## The sysfs root. Defaults to `/sys`.
    procRoot*: string
      ## The procfs root. Defaults to `/proc`.
    devRoot*: string
      ## The device root, used to resolve a swap source. Defaults to `/dev`.

proc defaultOwnershipRoots*(): OwnershipRoots =
  ## The roots of a real Linux host.
  OwnershipRoots(sysfsRoot: "/sys", procRoot: "/proc", devRoot: "/dev")

proc readSwaps*(roots: OwnershipRoots,
                pathToKey: Table[string, string]): tuple[ok: bool,
                                                          entries: seq[SwapEntry],
                                                          reason: string,
                                                          provider: ProviderResult] =
  ## Read the swap inventory and resolve its sources.
  ##
  ## A source that names a block device is resolved through the device
  ## numbers of the inventory. A source that is a file is recorded as
  ## **unresolved**: the backing filesystem of a swap file is not established
  ## by the swap inventory alone, and an unresolved mapping is preserved as
  ## incomplete coverage rather than dropped.
  ##
  ## The outcome of the provider is **preserved**: `ok` and `reason` say
  ## what happened, and the `provider` result carries the classification.
  ## An unreadable inventory is **unavailable**, an empty successful
  ## inventory is **complete**, and a malformed inventory is **partial**.
  ## The three are distinct.
  result.entries = @[]
  result.provider = ProviderResult(provider: pvSwap, outcome: poUnavailable,
                                   reason: "the swap inventory was not read",
                                   source: "procfs")
  let path = roots.procRoot / "swaps"
  if not fileExists(path):
    result.reason = "the swap inventory is unavailable: " & path
    result.provider.reason = result.reason
    return
  var text = ""
  try:
    text = readFile(path)
  except IOError, OSError:
    result.reason = "the swap inventory could not be read: " & path
    result.provider.reason = result.reason
    return
  let parsed = parseSwaps(text)
  result.ok = true
  if parsed.malformed > 0:
    result.reason = "the swap inventory contains " & $parsed.malformed &
      " malformed record(s)"
    result.provider.outcome = poPartial
    result.provider.reason = result.reason
  else:
    result.provider.outcome = poComplete
    result.provider.reason = ""
  for entry in parsed.entries:
    var e = entry
    if e.source.startsWith("/dev/"):
      # The source is resolved by the **kernel name** of its last path
      # component: the device root of the invocation may be a synthetic
      # tree, and the source of the kernel is an absolute path of the
      # host. The join is by the device identity, never by the path.
      let name = e.source.split('/')[^1]
      if pathToKey.hasKey(name):
        e.deviceKey = pathToKey[name]
        e.resolved = true
      elif pathToKey.hasKey(e.source):
        e.deviceKey = pathToKey[e.source]
        e.resolved = true
      else:
        e.resolved = false
        e.reason = "the device " & e.source & " is not in the inventory"
    else:
      e.resolved = false
      e.reason = "the swap source is a file and its backing filesystem was " &
        "not established"
    result.entries.add e

proc collectPassiveOwnership*(deviceKey: string, kernelName: string,
                              identityConfidence: string, registration: string,
                              roots: OwnershipRoots,
                              pathToKey: Table[string, string],
                              extraProviders: seq[ProviderResult] = @[]): OwnershipReport =
  ## Collect the ownership evidence of one device, passively.
  let startedAt = nowUtc()
  let graph = buildGraph(roots.sysfsRoot, startedAt, nowUtc())
  let namespaces = enumerateNamespaces(roots.procRoot)
  let swaps = readSwaps(roots, pathToKey)
  collectOwnership(deviceKey, kernelName, identityConfidence, registration,
                   graph, namespaces.records, namespaces.coverage,
                   swaps.entries, swaps.provider, extraProviders, nowUtc())
