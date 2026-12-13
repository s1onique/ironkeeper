## The worker supervision of the Ironkeeper service.
##
## A storage operation runs in a **worker subprocess** that the service
## itself starts: the same executable, started with the internal
## `service-worker` command and the path of one service-owned job
## directory. No shell is involved, no caller chooses the executable, and
## no authorization travels through a command string: the worker reads the
## frozen manifest of its own job directory and re-establishes every
## authority itself.
##
## The identity of a worker is its pid **and** the kernel start time of
## that pid. A pid alone is not an identity: the kernel reuses pids, and a
## service that mistook a later process for its worker would either
## supervise a stranger or report custody it does not have.
##
## This module owns process descriptors and signals. It decides nothing
## about a device.

import std/[os, posix, strutils]

type
  WorkerHandle* = object
    ## The identity of one worker subprocess.
    pid*: int
    startTicks*: string
      ## The kernel start time of the process, in clock ticks since boot.

const
  WorkerExitFailure* = 127
    ## The exit status of a worker that could not execute at all.

proc processStartTicks*(pid: int): string =
  ## The kernel start time of a process, or the empty string.
  ##
  ## The field is read from `/proc/<pid>/stat`. The command name in that
  ## record may contain spaces and parentheses, so the record is split
  ## **after the last closing parenthesis**: the fields that follow are
  ## fixed and the start time is the twentieth of them.
  if pid <= 0:
    return ""
  var text = ""
  try:
    text = readFile("/proc/" & $pid & "/stat")
  except CatchableError, OSError:
    return ""
  let closing = text.rfind(')')
  if closing < 0 or closing + 1 >= text.len:
    return ""
  let fields = text[closing + 1 .. ^1].splitWhitespace()
  # fields[0] is the state (field 3 of the record), so the start time
  # (field 22) is fields[19].
  if fields.len < 20:
    return ""
  fields[19]

proc processAlive*(pid: int, startTicks: string):
                   tuple[ok: bool, alive: bool, reason: string] =
  ## Whether the process of this identity is still the same process.
  ##
  ## A pid that now belongs to a different start time is **not** this
  ## worker: the kernel reused the number, and the earlier worker is gone.
  if pid <= 0:
    return (true, false, "no worker was recorded")
  if not fileExists("/proc/" & $pid & "/stat"):
    return (true, false, "the worker process no longer exists")
  let ticks = processStartTicks(pid)
  if ticks.len == 0:
    return (false, false, "the state of the worker process could not be read")
  if startTicks.len > 0 and ticks != startTicks:
    return (true, false, "the pid now belongs to a different process: the " &
      "worker was recorded with the start time " & startTicks &
      " and the process carries " & ticks)
  (true, true, "")

proc spawnWorker*(executable, jobDirectory, stdoutPath, stderrPath: string):
                  tuple[ok: bool, worker: WorkerHandle, reason: string] =
  ## Start one worker subprocess for one job directory.
  ##
  ## The child is placed in its own session, so that a signal sent to the
  ## service's process group does not reach the worker's own supervision
  ## by accident, and its standard streams are redirected to the job
  ## directory, so that nothing a worker prints can corrupt the service
  ## output.
  if executable.len == 0 or not fileExists(executable):
    return (false, WorkerHandle(), "the service executable is not available")
  if jobDirectory.len == 0 or not dirExists(jobDirectory):
    return (false, WorkerHandle(), "the job directory does not exist")
  try:
    createDir(parentDir(stdoutPath))
  except CatchableError, OSError:
    discard
  let pid = fork()
  if pid < 0:
    return (false, WorkerHandle(), "the worker process could not be created")
  if pid == 0:
    # ---- the child ----
    discard setsid()
    let nullFd = open("/dev/null", O_RDONLY)
    if nullFd >= 0:
      discard dup2(nullFd, 0)
      if nullFd > 2:
        discard close(nullFd)
    let outFd = open(stdoutPath, O_WRONLY or O_CREAT or O_APPEND, 0o600)
    if outFd >= 0:
      discard dup2(outFd, 1)
      discard dup2(outFd, 2)
      if outFd > 2:
        discard close(outFd)
    let arguments = allocCStringArray([executable, "service-worker",
                                       "--job", jobDirectory])
    discard execv(executable.cstring, arguments)
    deallocCStringArray(arguments)
    quit(WorkerExitFailure)
  var handle = WorkerHandle(pid: pid)
  # The start time is read from the child that now exists. A short bounded
  # retry covers the moment between the return of `fork` and the creation
  # of the child's `/proc` entry.
  for attempt in 0 ..< 20:
    handle.startTicks = processStartTicks(pid)
    if handle.startTicks.len > 0:
      break
    discard usleep(5_000)
  (true, handle, "")

proc terminateWorker*(worker: WorkerHandle): bool =
  ## Ask a worker to stop.
  ##
  ## The request is a `SIGTERM`, which the incumbent attestation
  ## implementation observes as a cancellation at its next transfer
  ## boundary: the reader stops cleanly and keeps the coverage it really
  ## achieved. The service never writes to the worker's state on its behalf.
  if worker.pid <= 0:
    return false
  kill(Pid(worker.pid), SIGTERM) == 0

proc reapWorker*(worker: WorkerHandle): tuple[reaped: bool, exitCode: int] =
  ## Collect a worker that has terminated, without blocking.
  if worker.pid <= 0:
    return (false, 0)
  var status: cint = 0
  let collected = waitpid(Pid(worker.pid), status, WNOHANG)
  if collected != Pid(worker.pid):
    return (false, 0)
  if WIFEXITED(status):
    return (true, int(WEXITSTATUS(status)))
  # A worker that was terminated by a signal did not report a status of its
  # own; the negative of the signal is reported, so that a crash is
  # distinguishable from an ordinary failure.
  (true, -int(WTERMSIG(status)))
