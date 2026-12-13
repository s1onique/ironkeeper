## The Ironkeeper service process.
##
## The service owns one control listener, one dashboard listener and the
## persistent state directory. It discovers the host's block devices
## passively, refreshes that inventory periodically, supervises the workers
## it started and answers both surfaces from a single `poll()` loop.
##
## Startup never launches a storage operation and never opens a device: a
## service that started a scan because it was restarted would perform
## maintenance nobody asked for at a moment nobody chose.
##
## Blocking storage work lives **outside** this loop, in worker processes,
## so the dashboard and the control socket stay responsive for the whole
## duration of a scan.

import std/[json, os, strutils, times, posix]

from ironkeeper/service/atomic import readJsonDocument, ensureDirectory,
  textField
from ironkeeper/service/state import ServiceConfig, ServiceState, initState,
  refreshInventory, attachJobs, DefaultHttpAddress, DefaultHttpPort,
  DefaultRefreshSeconds, MinControlSocketMode
from ironkeeper/service/inventory import serviceRoots
from ironkeeper/service/net import Listener, openUnixListener,
  openTcpListener, closeListener, waitReadable
import ironkeeper/service/control as controlplane
import ironkeeper/service/http as websurface
from ironkeeper/service/operations import recoverJobs, superviseJobs
from ironkeeper/service/workers import WorkerHandle, terminateWorker,
  processAlive
from ironkeeper/service/jobs import isTerminal
from ironkeeper/contracts/validator import newValidator, validateAgainst
from ironkeeper/contracts/schemaregistry import schemaText
from ironkeeper/config/semantics import validateConfigSemantics

const
  ShutdownGraceSeconds* = 5
    ## How long an orderly shutdown waits for a cancelled worker to publish
    ## its receipt before the service leaves.
  TickMilliseconds* = 500
    ## How long the loop waits when nothing is readable.
  SupervisionSeconds* = 1.0
    ## How often the workers are reconciled with their receipts.

var stopping = false

proc requestStop(sig: cint) {.noconv.} =
  ## Record that the service was asked to stop.
  ##
  ## The handler only sets a flag: a signal that arrives in the middle of a
  ## pass must not unwind the loop out of a publication.
  discard sig
  stopping = true

proc installSignalHandlers*() =
  ## Install the stop handler and ignore `SIGPIPE`.
  ##
  ## A closed control connection or dashboard client must never terminate
  ## the service, so `SIGPIPE` is ignored and every write reports its own
  ## failure instead.
  var stopAction: Sigaction
  stopAction.sa_handler = requestStop
  stopAction.sa_flags = 0
  discard sigaction(SIGTERM, stopAction)
  discard sigaction(SIGINT, stopAction)
  var ignoreAction: Sigaction
  ignoreAction.sa_handler = SIG_IGN
  ignoreAction.sa_flags = 0
  discard sigaction(SIGPIPE, ignoreAction)

proc loadServiceConfig*(path: string):
                        tuple[ok: bool, config: ServiceConfig,
                              reason: string] =
  ## Read and validate one service configuration document.
  ##
  ## The document is the incumbent configuration contract
  ## (`schemas/v1/config.schema.json`): it is read through the strict
  ## reader, validated structurally against the embedded schema and then
  ## validated semantically, exactly as `ironkeeper config validate` does. A
  ## document that does not satisfy both layers yields no configuration.
  if path.len == 0:
    return (false, ServiceConfig(), "no configuration path was given")
  let read = readJsonDocument(path, 1024 * 1024)
  if not read.ok:
    return (false, ServiceConfig(), read.reason)
  let validator = newValidator()
  let schema = parseJson(schemaText("config"))
  let structural = validateAgainst(validator, read.node, schema)
  if not structural.ok:
    if structural.error != nil:
      return (false, ServiceConfig(),
        "the configuration could not be validated: " & structural.error.msg)
    return (false, ServiceConfig(),
      "the configuration does not satisfy its contract: " &
        structural.issues[0].message)
  let semantic = validateConfigSemantics(read.node)
  if not semantic.ok:
    return (false, ServiceConfig(),
      "the configuration violates a mandatory rule: " &
        semantic.issues[0].message)
  var config = ServiceConfig(configPath: path,
    httpAddress: DefaultHttpAddress, httpPort: DefaultHttpPort,
    refreshSeconds: DefaultRefreshSeconds,
    controlSocketMode: MinControlSocketMode)
  if read.node.hasKey("daemon") and read.node["daemon"].kind == JObject:
    let daemonNode = read.node["daemon"]
    config.stateDirectory = textField(daemonNode, "state_directory")
    config.socketPath = textField(daemonNode, "socket_path")
  if config.stateDirectory.len == 0:
    config.stateDirectory = "/var/lib/ironkeeper"
  if config.socketPath.len == 0:
    config.socketPath = "/run/ironkeeper/control.sock"
  (true, config, "")

# ---- the service loop ------------------------------------------------------

proc describe(listener: Listener): string =
  ## One line describing a listener for the journal.
  if listener.fd < 0:
    return "not listening"
  listener.kind & " " & listener.address

proc runService*(config: ServiceConfig, dashboardAddress: string,
                 dashboardPort: int, refreshSeconds: int): int =
  ## Run the service until it is asked to stop.
  var state = initState(config)
  if dashboardAddress.len > 0:
    state.config.httpAddress = dashboardAddress
  if dashboardPort > 0:
    state.config.httpPort = dashboardPort
  if refreshSeconds > 0:
    state.config.refreshSeconds = refreshSeconds
  if not ensureDirectory(state.config.stateDirectory):
    stderr.writeLine("ironkeeper: the state directory could not be created: " &
      state.config.stateDirectory)
    return 70
  let roots = serviceRoots()
  # The first observation happens before the listeners open, so that no
  # client can ask about an inventory that was never observed.
  refreshInventory(state, roots)
  attachJobs(state)
  recoverJobs(state)

  var controlListener = Listener(fd: -1)
  let control = openUnixListener(state.config.socketPath,
                                 state.config.controlSocketMode)
  if not control.ok:
    stderr.writeLine("ironkeeper: " & control.reason)
    return 70
  controlListener = control.listener
  var httpListener = Listener(fd: -1)
  let dashboard = openTcpListener(state.config.httpAddress,
                                  state.config.httpPort)
  if not dashboard.ok:
    # The control plane is the safety-critical surface and the dashboard is
    # the observational one. A dashboard that cannot bind is reported and is
    # visible in the status document; it does not stop the service.
    state.supervisionFindings.add dashboard.reason
    stderr.writeLine("ironkeeper: " & dashboard.reason)
  else:
    httpListener = dashboard.listener
  echo "ironkeeper: listening on " & describe(controlListener) & " and " &
    describe(httpListener)
  echo "ironkeeper: source " & state.sourceCommit & " (" &
    state.sourceVersion & ", " & state.buildVariant & "), executable " &
    state.executableDigest
  echo "ironkeeper: " & $state.inventory.devices.len &
    " physical device(s) observed; no operation is started by the service"

  installSignalHandlers()

  var controlConnections: seq[controlplane.ControlConnection] = @[]
  var httpConnections: seq[websurface.HttpConnection] = @[]
  var lastRefresh = epochTime()
  var lastSupervision = 0.0
  while not stopping:
    var descriptors: seq[cint] = @[]
    if controlListener.fd >= 0:
      descriptors.add controlListener.fd
    if httpListener.fd >= 0:
      descriptors.add httpListener.fd
    discard waitReadable(descriptors, TickMilliseconds)
    if controlListener.fd >= 0:
      controlplane.acceptConnections(state, controlListener,
                                     controlConnections)
    if httpListener.fd >= 0:
      websurface.acceptConnections(httpListener, httpConnections)
    controlplane.pump(state, controlConnections)
    websurface.pump(state, httpConnections)
    if epochTime() - lastSupervision >= SupervisionSeconds:
      superviseJobs(state)
      lastSupervision = epochTime()
    if epochTime() - lastRefresh >= float(state.config.refreshSeconds):
      refreshInventory(state, roots)
      lastRefresh = epochTime()
  # ---- orderly shutdown ----------------------------------------------------
  #
  # A running worker is asked to stop, and the service waits a bounded time
  # for the receipt it publishes. It never kills a worker silently and never
  # writes a completion on a worker's behalf: a worker that does not answer
  # leaves a job whose custody the next start classifies as unresolved.
  for record in state.jobs:
    if record.workerPid <= 0 or record.terminalAt.len > 0:
      continue
    if isTerminal(record.state):
      continue
    let alive = processAlive(record.workerPid, record.workerStartTicks)
    if alive.ok and alive.alive:
      discard terminateWorker(WorkerHandle(pid: record.workerPid,
        startTicks: record.workerStartTicks))
  let deadline = epochTime() + float(ShutdownGraceSeconds)
  while epochTime() < deadline:
    var active = 0
    for record in state.jobs:
      if not isTerminal(record.state) and record.workerPid > 0:
        let alive = processAlive(record.workerPid, record.workerStartTicks)
        if alive.ok and alive.alive:
          inc active
    if active == 0:
      break
    discard waitReadable(@[], 200)
    superviseJobs(state)
  controlplane.closeAll(controlConnections)
  websurface.closeAll(httpConnections)
  closeListener(controlListener)
  closeListener(httpListener)
  echo "ironkeeper: stopped"
  0
