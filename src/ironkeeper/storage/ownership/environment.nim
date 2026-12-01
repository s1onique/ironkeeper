## The observation environment one collection pass is allowed to read.
##
## A pass reads sysfs, procfs, the device nodes and the udev data of **one**
## environment. Which environment it reads is not a caller decision: a
## production pass reads the host it runs on, because the evidence of that pass
## becomes the authority for an operation on that host. Synthetic roots exist
## only in a build compiled with the isolated test seam of ADR-0011, and they
## are marked as such so that no consumer can mistake a fixture observation for
## host-wide coverage.
##
## ## Why the environment is one object and not four root strings
##
## Roots that are set independently mix environments. A pass that reads a
## synthetic sysfs tree while the persistent identity of its subject comes from
## `/run/udev/data` of the real host has produced evidence about neither: the
## block graph it reconciled is not the graph those udev records describe, and
## the join it performs is a join between a fixture and a host. This module
## therefore treats the environment as one coherent value - either every root of
## the host, or every root of one named fixture - and refuses a partial
## substitution instead of resolving the missing root from the host.
##
## ## What this module does not do
##
## It inspects no container, no namespace and no mount. It states which roots a
## pass reads and whether those roots belong to the host, which is all the
## authority boundary needs. Deciding **what may run** belongs to
## `ironkeeper/storage/safety`.

import std/[strutils]

type
  ObservationEnvironment* = object
    ## The roots one pass reads, and the host those roots belong to.
    sysfsRoot*: string
      ## The sysfs root.
    procRoot*: string
      ## The procfs root.
    devRoot*: string
      ## The device root.
    udevDataRoot*: string
      ## The udev data directory the accepted discovery consults for the
      ## persistent identity of a device.
    hostScope*: bool
      ## True when these roots are the roots of the host this process runs on.
      ## Only a host-scoped environment can be substituted for by nothing: a
      ## production pass is host-scoped, and a pass at a fixture tree is not.
    visibilityScope*: bool
      ## True when the pass enumerated the environment of **the host it runs on**
      ## rather than a tree that only stands in for one. This is what a host-wide
      ## claim needs: a pass at a fixture environment has complete visibility of
      ## the tree it was given and none of the host, so it establishes no
      ## host-wide coverage however completely it read that tree.
    origin*: string
      ## `host` for the host of this process, `test-fixture` for the synthetic
      ## environment of a test-enabled build. Published with the evidence so
      ## that a reader can see which environment a claim was made from.

const
  HostSysfsRoot* = "/sys"
    ## The sysfs root of a Linux host.
  HostProcRoot* = "/proc"
    ## The procfs root of a Linux host.
  HostDevRoot* = "/dev"
    ## The device root of a Linux host.
  HostUdevDataRoot* = "/run/udev/data"
    ## The udev data directory of a Linux host.

proc hostEnvironment*(): ObservationEnvironment =
  ## The environment of the host this process runs on.
  ##
  ## This is the **only** environment a production pass can read, and every root
  ## is named, so a production pass can never read part of its evidence from a
  ## fixture and part of it from the host.
  ObservationEnvironment(sysfsRoot: HostSysfsRoot, procRoot: HostProcRoot,
                         devRoot: HostDevRoot, udevDataRoot: HostUdevDataRoot,
                         hostScope: true, visibilityScope: true, origin: "host")

proc fixtureEnvironment*(sysfsRoot, procRoot, devRoot, udevDataRoot: string;
                         standInForHost: bool = false):
                        ObservationEnvironment =
  ## The **test-enabled** environment of one named fixture.
  ##
  ## All four roots have to be named. A fixture that names some roots and leaves
  ## the others empty would read the missing ones from the host, which is the
  ## mixed authority this module exists to prevent, so an incomplete substitution
  ## is refused rather than completed from the host.
  ##
  ## `standInForHost` is a **witness-only** declaration that the substituted tree
  ## stands for the host of the pass, so that a witness can measure the rule
  ## about *visibility* - whether the block graph, its dependencies and the mount
  ## namespaces were enumerated to the end - separately from the rule about
  ## *which environment was read*. It is set only from a test-enabled build and
  ## it never changes the published origin: the evidence still says `test-fixture`
  ## and remains readable as fixture evidence.
  ObservationEnvironment(sysfsRoot: sysfsRoot, procRoot: procRoot,
                         devRoot: devRoot, udevDataRoot: udevDataRoot,
                         hostScope: false, visibilityScope: standInForHost,
                         origin: "test-fixture")

proc substitutionReason*(environment: ObservationEnvironment): string =
  ## Why a substituted environment is not a coherent observation environment, or
  ## the empty text when it is.
  ##
  ## A host-scoped environment is always coherent: its roots are the fixed roots
  ## of the host. A substituted environment is coherent only when every root it
  ## reads is named by the substitution. A substitution that names the host roots
  ## again is not a substitution but the host, and claiming fixture scope for host
  ## evidence would let a witness downgrade - or upgrade - the scope of a claim it
  ## did not make.
  if environment.hostScope:
    return ""
  var missing: seq[string] = @[]
  if environment.sysfsRoot.len == 0: missing.add "sysfs root"
  if environment.procRoot.len == 0: missing.add "procfs root"
  if environment.devRoot.len == 0: missing.add "device root"
  if environment.udevDataRoot.len == 0: missing.add "udev data root"
  if missing.len > 0:
    return "the substituted observation environment names no " &
      missing.join(", ") & ", so the pass would read part of its evidence from a " &
      "fixture and part of it from the host of this process: a synthetic " &
      "inventory joined with real-host records describes neither"
  if environment.sysfsRoot == HostSysfsRoot and environment.procRoot == HostProcRoot and
      environment.devRoot == HostDevRoot and
      environment.udevDataRoot == HostUdevDataRoot:
    return "the substituted observation environment names the roots of the host " &
      "of this process, so it is no substitution at all: a pass that reads the " &
      "host declares host scope, and a pass that claims fixture scope reads a " &
      "fixture"
  ""

proc establishesHostCoverage*(environment: ObservationEnvironment): bool =
  ## True when the environment of the pass is one whose completeness can be a
  ## statement about **the host**.
  ##
  ## A fixture environment cannot be: it describes the host a fixture imitates,
  ## not the host an operation would run on. Coverage of a mount namespace, of the
  ## imported pool inventory or of the block graph is host-wide only when the pass
  ## enumerated the environment of the host it runs on, and the completeness
  ## evaluation of the pass uses this to refuse a host-wide claim made from a
  ## restricted view.
  environment.visibilityScope

proc scopeName*(environment: ObservationEnvironment): string =
  ## How the environment of a pass is published with its evidence.
  environment.origin
