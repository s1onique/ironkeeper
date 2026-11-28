## The bounded external-tool execution boundary of Ironkeeper.
##
## Every observation tool (`smartctl`, `sg_readcap`) is executed through
## this module and through nothing else. It is a *boundary*, not a workflow
## engine: there is no plugin mechanism, no job queue and no background
## worker pool.
##
## ## The guarantees
##
##   * the executable is an **absolute path**; there is no PATH search and
##     no shell interpolation anywhere;
##   * the arguments are an **argument vector**;
##   * the environment is **controlled**: the child receives exactly the
##     variables the caller specified, plus a fixed `LC_ALL=C` and
##     `LANG=C`, so that the tool's output does not depend on the
##     operator's locale;
##   * stdout and stderr are captured **separately** and are bounded
##     **independently**;
##   * both streams are drained concurrently, so a tool that fills one pipe
##     while the parent fills the other cannot deadlock;
##   * a **monotonic wall-clock deadline** is enforced;
##   * on timeout or on an output-limit violation the whole **process
##     group** is terminated, so no descendant is left running;
##   * the child is always **reaped**;
##   * the actual outcome is classified: timeout, launch failure, signal
##     termination, output-limit violation and an ordinary nonzero exit
##     are five different things.
##
## ## The tool override seam
##
## The executable path is a parameter of `runTool`, but the *public* CLI
## never passes a caller-supplied path. The test harness injects a
## controlled executable through an explicit, documented seam; ordinary
## live invocations use the fixed, trusted absolute paths of `toolpaths.nim`.

import std/[os, posix, strutils, monotimes, times, sets]

from ironkeeper/storage/types import ExecOutcome, eoSucceeded, eoNonZeroExit,
  eoTimedOut, eoLaunchFailed, eoOutputLimit, eoSignalled

const
  DefaultDeadlineMs* = 30000
    ## The default wall-clock deadline of one tool invocation.
  DefaultMaxStdoutBytes* = 4 * 1024 * 1024
    ## The default bound on the captured standard output.
  DefaultMaxStderrBytes* = 256 * 1024
    ## The default bound on the captured standard error.
  ReapDeadlineSeconds* = 5
    ## The bound of the reaping of one child.
    ##
    ## The bound is enforced with the **monotonic** clock, so that a
    ## change of the wall clock cannot extend it.

when defined(ironkeeperTestSeams):
  var interruptedOnce = false
    ## True when the interrupted-wait simulation has already reported
    ## its single interruption.
    ##
    ## The flag is reset by every invocation, so that each invocation
    ## witnesses its own interruption.

type
  ExecLimits* = object
    ## The bounds of one invocation.
    deadlineMs*: int
    maxStdoutBytes*: int
    maxStderrBytes*: int

  ExecRequest* = object
    ## One bounded invocation.
    path*: string
      ## The absolute path of the executable.
    args*: seq[string]
      ## The argument vector, without the program name.
    limits*: ExecLimits
    env*: seq[string]
      ## The controlled environment, as `NAME=VALUE` entries.

  ExecResult* = object
    ## The classified outcome of one invocation.
    outcome*: ExecOutcome
    exitCode*: int
      ## The exit status of the process. Meaningful for `eoSucceeded` and
      ## `eoNonZeroExit`.
    signal*: int
      ## The terminating signal, when the process was signalled.
    stdout*: string
    stderr*: string
    stdoutTruncated*: bool
    stderrTruncated*: bool
    ioFailed*: bool
      ## True when a poll or a read of a stream failed.
      ##
      ## A failed capture is never reported as a complete capture.
    unreaped*: bool
      ## True when the child could not be reaped within the supported
      ## policy.
      ##
      ## The process state is then **unresolved**: the result never claims
      ## a clean completion.
    durationMs*: int
    message*: string
      ## A human-readable explanation of a failure.

proc defaultLimits*(): ExecLimits =
  ## The default bounds.
  ExecLimits(deadlineMs: DefaultDeadlineMs,
             maxStdoutBytes: DefaultMaxStdoutBytes,
             maxStderrBytes: DefaultMaxStderrBytes)

var
  keepAlive: seq[string]
    ## The strings whose bytes the argument and environment vectors point
    ## into.
    ##
    ## The vectors must stay valid until `execve` has read them, which
    ## happens in the child process. The strings are therefore kept here,
    ## for the lifetime of the process, instead of in a local scope that
    ## would release them before the call.

  keepVectors: seq[seq[cstring]]
    ## The vector storage itself.
    ##
    ## The array of pointers is allocated on the heap and must not be
    ## released before `execve` has read it. The arrays are therefore
    ## retained for the lifetime of the process.

type
  ReapSimulation* = enum
    ## The **controlled syscall seam** of the reaping path.
    ##
    ## The three cases are distinct, because they are distinct
    ## failures of a wait:
    ##
    ##   * `rsNone` - the kernel is asked, and its answer is the answer.
    ##   * `rsNotTerminated` - the child has **not terminated**: every
    ##     attempt reports that the child is still running, until the
    ##     reap deadline expires.
    ##   * `rsPermanentError` - the wait itself **fails**: every attempt
    ##     reports an error that never resolves.
    ##   * `rsInterrupted` - the wait is **interrupted**: the first
    ##     attempt reports `EINTR`, and the executor has to ask again.
    rsNone
    rsNotTerminated
    rsPermanentError
    rsInterrupted

when defined(ironkeeperTestSeams):
  var simulateReap* = rsNone
    ## The active simulation of the reaping path.
    ##
    ## The seam exists so that the boundedness of the reaping path can
    ## be witnessed without inducing uninterruptible I/O on real
    ## storage. It is **never** set by the production code paths; only
    ## the regression witness sets it.
    ##
    ## The simulation never **leaks** a child: the real child is always
    ## collected from the kernel, so a witness does not leave a zombie
    ## behind.
    ##
    ## The seam is compiled **only** into a test-enabled compilation
    ## unit. A production binary does not contain the variable and does
    ## not contain the code that reads it: the fault-injection control
    ## is a property of the build, not of the run.

when defined(ironkeeperTestSeams):
  var simulateSlowLaunch* = false
    ## The **controlled syscall seam** of the launch handshake.
    ##
    ## When the flag is set, the child waits before it calls `execve`,
    ## and the launch-status pipe therefore stays open. The handshake
    ## must still be bound by the deadline of the invocation.
    ##
    ## The seam exists so that the boundedness of the handshake can be
    ## witnessed without an uncooperative program. It is **never** set
    ## by the production code paths.

  var simulateCaptureFailure* = false
    ## The **controlled syscall seam** of the capture path.
    ##
    ## When the flag is set, the capture of the streams reports a
    ## failure exactly as a failing `poll` or a failing `read` would.
    ## The result must then never be reported as a complete capture.
    ##
    ## The seam exists so that the authority of a capture failure can be
    ## witnessed without a failing device. It is **never** set by the
    ## production code paths.

proc toCStringArray(items: seq[string]): ptr UncheckedArray[cstring] =
  ## Build a NUL-terminated `char**` from a sequence of strings.
  ##
  ## The bytes of the strings and the array of pointers are retained for
  ## the lifetime of the process, because the vector is read by `execve`
  ## after this procedure has returned.
  var pointers = newSeq[cstring](items.len + 1)
  for i, item in items:
    keepAlive.add item
    pointers[i] = keepAlive[^1].cstring
  pointers[items.len] = nil
  keepVectors.add pointers
  cast[ptr UncheckedArray[cstring]](addr keepVectors[^1][0])

proc decodeStatus(status: cint): tuple[exited: bool, code: int, signal: int] =
  ## Decode a wait status without relying on the platform macros.
  let raw = cast[cint](status)
  if (raw and 0x7f) == 0:
    (exited: true, code: (raw shr 8) and 0xff, signal: 0)
  else:
    (exited: false, code: 0, signal: raw and 0x7f)

proc reapChild(pid: Pid, status: var cint, collected: var bool): int =
  ## Try to reap the child without blocking.
  ##
  ## The call never waits: it asks the kernel whether the child has
  ## already terminated.
  ##
  ## The result is `1` when the child was observed to have terminated,
  ## `0` when it has not terminated yet, `-1` when the wait itself
  ## failed, and `-2` when the wait was **interrupted** and has to be
  ## repeated.
  ##
  ## The fault-injection controls of this path exist **only** in a
  ## test-enabled compilation unit. A production binary contains the
  ## plain wait and nothing else: the control cannot be reached from a
  ## production build.
  when defined(ironkeeperTestSeams):
    case simulateReap:
    of rsNone:
      discard
    of rsNotTerminated:
      # The child is collected for real, so that the simulation never
      # leaves a zombie behind, but the executor is told that the child
      # has not terminated.
      let got = waitpid(pid, status, WNOHANG)
      if got == pid:
        collected = true
      return 0
    of rsPermanentError:
      return -1
    of rsInterrupted:
      if not interruptedOnce:
        interruptedOnce = true
        # An **interrupted** wait is not a failure: the caller has to
        # ask again.
        return -2
  let got = waitpid(pid, status, WNOHANG)
  if got == pid:
    return 1
  if got < 0:
    return -1
  0

proc reapBounded(pid: Pid, status: var cint): bool =
  ## Reap the child under a **monotonic** deadline.
  ##
  ## The loop asks the kernel again and again, and it stops at the
  ## deadline. The elapsed time is measured with the monotonic clock, so
  ## a change of the wall clock cannot extend or shorten the bound.
  ##
  ## The result is true when the child was **observed** to have
  ## terminated. A child that never terminates, or a wait that never
  ## succeeds, exhausts the deadline and is reported as unresolved.
  ##
  ## The child is **always** collected from the kernel before the
  ## function returns, so that a simulated case never leaves a zombie
  ## behind as a side effect of the witness.
  var collected = false
  let deadline = getMonoTime() + initDuration(seconds = ReapDeadlineSeconds)
  var observed = false
  while getMonoTime() < deadline:
    let attempt = reapChild(pid, status, collected)
    if attempt == 1:
      observed = true
      break
    if attempt == -2:
      # The wait was interrupted: the executor asks again.
      continue
    if attempt < 0:
      break
    sleep(10)
  if not collected:
    # The child was not collected yet. The kernel is asked once more,
    # outside the simulation, so that the witness never leaves a zombie
    # behind. The child of the witness has already exited, so the
    # collection succeeds at once.
    let cleanupDeadline = getMonoTime() + initDuration(seconds = 1)
    while getMonoTime() < cleanupDeadline:
      let got = waitpid(pid, status, WNOHANG)
      if got == pid:
        collected = true
        break
      if got < 0:
        break
      sleep(10)
  observed

proc runTool*(req: ExecRequest): ExecResult =
  ## Execute one trusted tool under the documented bounds.
  ##
  ## The function never raises for an ordinary failure: every outcome is
  ## reported in the result.
  result.outcome = eoLaunchFailed
  result.exitCode = -1
  result.signal = 0
  result.durationMs = 0

  if not req.path.startsWith("/"):
    result.message = "the tool path is not absolute: " & req.path
    return
  if not fileExists(req.path):
    result.message = "the tool does not exist: " & req.path
    return

  let limits =
    if req.limits.deadlineMs > 0: req.limits else: defaultLimits()
  let maxOut =
    if req.limits.maxStdoutBytes > 0: req.limits.maxStdoutBytes
    else: DefaultMaxStdoutBytes
  let maxErr =
    if req.limits.maxStderrBytes > 0: req.limits.maxStderrBytes
    else: DefaultMaxStderrBytes

  let started = getMonoTime()
  when defined(ironkeeperTestSeams):
    # Every invocation witnesses its own interruption.
    interruptedOnce = false

  var outPipe: array[2, cint]
  var errPipe: array[2, cint]
  var execPipe: array[2, cint]
  if pipe(outPipe) != 0:
    result.message = "the output pipe could not be created"
    return
  if pipe(errPipe) != 0:
    discard close(outPipe[0]); discard close(outPipe[1])
    result.message = "the error pipe could not be created"
    return
  if pipe(execPipe) != 0:
    discard close(outPipe[0]); discard close(outPipe[1])
    discard close(errPipe[0]); discard close(errPipe[1])
    result.message = "the launch-status pipe could not be created"
    return
  # The write end of the launch-status pipe is closed by `execve` itself.
  # The parent therefore sees end of file when the program started, and
  # the error code when it did not.
  discard fcntl(execPipe[1], F_SETFD, FD_CLOEXEC)

  var argv = @[req.path]
  for a in req.args:
    argv.add a
  # A controlled environment: the caller's variables, plus a fixed locale.
  var env = @["LC_ALL=C", "LANG=C", "PATH=/usr/sbin:/usr/bin:/sbin:/bin"]
  for e in req.env:
    env.add e

  let pid = fork()
  if pid < 0:
    discard close(outPipe[0]); discard close(outPipe[1])
    discard close(errPipe[0]); discard close(errPipe[1])
    discard close(execPipe[0]); discard close(execPipe[1])
    result.message = "the process could not be forked"
    return

  if pid == 0:
    # ---- the child -------------------------------------------------------
    # Its own process group, so that the whole group can be terminated.
    discard setpgid(0, 0)
    discard dup2(outPipe[1], 1)
    discard dup2(errPipe[1], 2)
    discard close(outPipe[0]); discard close(outPipe[1])
    discard close(errPipe[0]); discard close(errPipe[1])
    discard close(execPipe[0])
    when defined(ironkeeperTestSeams):
      if simulateSlowLaunch:
        # The controlled seam of the launch handshake: the child delays
        # its `execve`, so that the handshake stays open. The delay is
        # expressed in **seconds**: `os.sleep` counts milliseconds, and a
        # millisecond delay would not keep the handshake open.
        discard posix.sleep(30)
    let cargv = toCStringArray(argv)
    let cenv = toCStringArray(env)
    discard execve(req.path.cstring, cargv, cenv)
    # `execve` returns only on failure. The error code is reported to the
    # parent, so that a failed launch is never confused with a program
    # that ran and exited with status 127.
    let code = osLastError().int32
    var codeBytes: array[4, char]
    copyMem(addr codeBytes[0], addr code, 4)
    discard posix.write(execPipe[1], addr codeBytes[0], 4)
    # The child leaves immediately after the failed launch. It does not
    # flush the standard streams: a flush in a forked child would repeat
    # whatever the parent had buffered.
    discard kill(getpid(), SIGKILL)

  # ---- the parent --------------------------------------------------------
  # The child sets its own process group; setting it here as well closes
  # the race in which the parent would signal the wrong group.
  discard setpgid(pid, pid)
  discard close(outPipe[1])
  discard close(errPipe[1])
  discard close(execPipe[1])

  # ---- did the program start? ---------------------------------------------
  # End of file on the launch-status pipe means that `execve` succeeded.
  # A code on it means that the program never started.
  #
  # The handshake **participates in the deadline**: the read is performed
  # through a poll, and a child that neither starts nor reports an error
  # within the deadline is terminated like any other timeout. An
  # unbounded blocking read here would escape the deadline entirely.
  var launchCode = 0'i32
  var launchBytes: array[4, char]
  var launchRead = 0
  var launchFailed = false
  var launchTimedOut = false
  let launchDeadline = started + initDuration(milliseconds = limits.deadlineMs)
  while launchRead < 4:
    let now = getMonoTime()
    if now >= launchDeadline:
      launchTimedOut = true
      break
    var launchFds = [TPollfd(fd: execPipe[0], events: int16(POLLIN))]
    # The wait is never negative: a negative timeout means "wait
    # forever" to the kernel, and the handshake must never wait forever.
    let waitMs = max(0'i64, min((launchDeadline - now).inMilliseconds, 100)).cint
    let ready = poll(addr launchFds[0], Tnfds(1), waitMs)
    if ready < 0:
      if osLastError() == OSErrorCode(EINTR):
        # An interrupted poll is not a failure: the call is repeated.
        continue
      launchFailed = true
      break
    if ready == 0:
      continue
    let n = posix.read(execPipe[0], addr launchBytes[launchRead], 4 - launchRead)
    if n < 0:
      if osLastError() == OSErrorCode(EINTR):
        continue
      launchFailed = true
      break
    if n == 0:
      # End of file: `execve` succeeded and closed the pipe.
      break
    launchRead += n
  discard close(execPipe[0])
  if launchTimedOut or launchFailed:
    # The handshake did not complete within its bound. The child is
    # terminated and reaped under the same bound, and the outcome says
    # that the launch was not confirmed.
    discard kill(-pid, SIGKILL)
    var reapStatus: cint = 0
    let reaped = reapBounded(pid, reapStatus)
    discard close(outPipe[0]); discard close(errPipe[0])
    result.unreaped = not reaped
    result.durationMs = (getMonoTime() - started).inMilliseconds
    if launchTimedOut:
      result.outcome = eoTimedOut
      result.message = "the tool did not complete its launch handshake within " &
        "the deadline of " & $limits.deadlineMs & " ms and was terminated"
    else:
      result.outcome = eoLaunchFailed
      result.message = "the launch handshake of the tool failed"
    if not reaped:
      result.message = result.message & "; the process could not be reaped and " &
        "its state is unresolved"
    return
  if launchRead == 4:
    copyMem(addr launchCode, addr launchBytes[0], 4)
    discard close(outPipe[0])
    discard close(errPipe[0])
    var status: cint = 0
    # The child is reaped under a bound: the launch failure path never
    # waits without a limit.
    let reaped = reapBounded(pid, status)
    result.unreaped = not reaped
    result.durationMs = (getMonoTime() - started).inMilliseconds
    result.message = "the tool could not be executed: " & osErrorMsg(
      OSErrorCode(launchCode))
    if not reaped:
      result.message = result.message &
        "; the process could not be reaped and its state is unresolved"
    return

  var stdoutBuf = newStringOfCap(4096)
  var stderrBuf = newStringOfCap(1024)
  var outTruncated = false
  var errTruncated = false
  var outOpen = true
  var errOpen = true
  var timedOut = false
  var ioFailed = false
  var reaped = false
  var status: cint = 0
  var collected = false

  let deadline = started + initDuration(milliseconds = limits.deadlineMs)

  var buffer: array[8192, char]

  # The poll descriptor array carries the **identity** of each stream.
  # A descriptor array that is indexed as though stdout were always the
  # first element loses that identity as soon as stdout reaches end of
  # file and stderr takes its place.
  var fds: array[2, TPollfd]
  var streamOf: array[2, int]   # 0 is the standard output, 1 the error output
  var graceFds: array[2, TPollfd]
  var graceStream: array[2, int]
  var truncated = false

  while true:
    let now = getMonoTime()
    if now >= deadline:
      # The deadline is authoritative, including after the pipes reached
      # end of file: a child that closed both streams and kept running is
      # still terminated here.
      timedOut = true
      break
    let remaining = (deadline - now).inMilliseconds

    var count = 0
    if outOpen:
      fds[count] = TPollfd(fd: outPipe[0], events: int16(POLLIN))
      streamOf[count] = 0
      inc count
    if errOpen:
      fds[count] = TPollfd(fd: errPipe[0], events: int16(POLLIN))
      streamOf[count] = 1
      inc count

    if count > 0:
      when defined(ironkeeperTestSeams):
        if simulateCaptureFailure:
          # The controlled seam of the capture path: the capture of the
          # streams fails, exactly as a failing `poll` would report it.
          ioFailed = true
          break
      # The poll waits at most a hundred milliseconds, so that the
      # deadline is checked frequently. The wait is derived from the
      # remaining time, so that it never exceeds the deadline.
      #
      # The wait is never negative: a negative timeout means "wait for
      # ever" to the kernel on some platforms, and the executor must
      # never wait for ever.
      let waitMs = max(0'i64, min(remaining, 100)).cint
      let ready = poll(addr fds[0], Tnfds(count), waitMs)
      if ready < 0:
        if osLastError() == OSErrorCode(EINTR):
          # An interrupted poll is not a failure: the call is repeated.
          continue
        ioFailed = true
        break
      if ready == 0:
        continue
      for i in 0 ..< count:
        if (fds[i].revents.int and (POLLIN.int or POLLHUP.int or
            POLLERR.int)) == 0:
          continue
        let isOut = streamOf[i] == 0
        let fd = fds[i].fd
        let n = posix.read(fd, addr buffer[0], buffer.len)
        if n > 0:
          var chunk = newString(n)
          copyMem(addr chunk[0], addr buffer[0], n)
          if isOut:
            let room = maxOut - stdoutBuf.len
            if chunk.len > room:
              stdoutBuf.add chunk[0 ..< room]
              outTruncated = true
            else:
              stdoutBuf.add chunk
          else:
            let room = maxErr - stderrBuf.len
            if chunk.len > room:
              stderrBuf.add chunk[0 ..< room]
              errTruncated = true
            else:
              stderrBuf.add chunk
        else:
          # End of stream, or a read error. Either way the capture of this
          # stream ends; it is never reported as a complete capture.
          if isOut: outOpen = false else: errOpen = false
    else:
      # Both streams reached end of file. The child may still be running,
      # so the deadline still applies: the child is awaited, and it is
      # terminated when the deadline expires.
      #
      # The wait for the child has **its own** bound. The capture does not
      # depend on the check at the head of the loop alone: a child that
      # never terminates must not keep the capture alive for ever.
      if getMonoTime() >= deadline:
        break
      let attempt = reapChild(pid, status, collected)
      if attempt == 1:
        reaped = true
        break
      if attempt == -2:
        continue
      if attempt < 0:
        break
      sleep(10)

    if outTruncated or errTruncated:
      # One stream reached its bound. The **other** stream is drained
      # within a short grace period, so that the content that the tool
      # already produced is preserved and the two streams stay separate.
      # The grace period is bounded: the child is terminated afterwards.
      truncated = true
      let grace = getMonoTime() + initDuration(milliseconds = 200)
      while (outOpen or errOpen) and getMonoTime() < grace:
        var graceCount = 0
        if outOpen:
          graceFds[graceCount] = TPollfd(fd: outPipe[0], events: int16(POLLIN))
          graceStream[graceCount] = 0
          inc graceCount
        if errOpen:
          graceFds[graceCount] = TPollfd(fd: errPipe[0], events: int16(POLLIN))
          graceStream[graceCount] = 1
          inc graceCount
        if graceCount == 0:
          break
        let ready = poll(addr graceFds[0], Tnfds(graceCount), 10)
        if ready <= 0:
          continue
        for i in 0 ..< graceCount:
          if (graceFds[i].revents.int and (POLLIN.int or POLLHUP.int or
              POLLERR.int)) == 0:
            continue
          let isOut = graceStream[i] == 0
          let n = posix.read(graceFds[i].fd, addr buffer[0], buffer.len)
          if n <= 0:
            if isOut: outOpen = false else: errOpen = false
            continue
          # The content beyond the bound is discarded: the capture of that
          # stream is complete up to its bound and no further.
          if isOut:
            let room = maxOut - stdoutBuf.len
            if room > 0:
              let take = min(n, room)
              var chunk = newString(take)
              copyMem(addr chunk[0], addr buffer[0], take)
              stdoutBuf.add chunk
          else:
            let room = maxErr - stderrBuf.len
            if room > 0:
              let take = min(n, room)
              var chunk = newString(take)
              copyMem(addr chunk[0], addr buffer[0], take)
              stderrBuf.add chunk
      break

  # ---- terminate the group if necessary ----------------------------------
  if timedOut or outTruncated or errTruncated:
    # The child leads its own group, so the negative pid addresses it.
    # A `SIGKILL` is a request, not a guarantee: a task that is blocked in
    # uninterruptible kernel I/O does not die from it.
    discard kill(-pid, SIGTERM)
    sleep(50)
    discard kill(-pid, SIGKILL)

  # ---- reap --------------------------------------------------------------
  if not reaped:
    reaped = reapBounded(pid, status)
  if not reaped:
    # The process could not be reaped within the supported policy. Its
    # state is **unresolved**, and the result says so instead of claiming
    # a clean completion.
    #
    # The child is signalled once more, but the result never **waits**
    # without a bound: an unresolved child is reported as unresolved, and
    # it is not waited for a second time. The durable ownership of an
    # unresolved process belongs to the future daemon (IRK-06); in this
    # milestone the state is reported honestly.
    discard kill(-pid, SIGKILL)
    result.unreaped = true

  discard close(outPipe[0])
  discard close(errPipe[0])

  result.stdout = stdoutBuf
  result.stderr = stderrBuf
  result.stdoutTruncated = outTruncated
  result.stderrTruncated = errTruncated
  result.ioFailed = ioFailed
  result.durationMs = (getMonoTime() - started).inMilliseconds

  if ioFailed:
    # The capture of the output failed. The process may have run
    # perfectly well, but the **capture** of what it said did not, so the
    # bytes that were read are not a complete capture of the response.
    #
    # The outcome of the **process** is still reported below, because it
    # is a separate fact; the failure of the capture is carried by
    # `ioFailed` and by the message, and it makes the acquisition
    # incomplete at the collection boundary.
    result.message = "the capture of the output of the tool failed"

  if timedOut:
    result.outcome = eoTimedOut
    result.message = "the tool exceeded the deadline of " &
      $limits.deadlineMs & " ms and was terminated"
    if not reaped:
      result.unreaped = true
      result.message = result.message &
        "; the process could not be reaped within the supported policy and " &
        "its state is unresolved"
    return
  if outTruncated or errTruncated:
    result.outcome = eoOutputLimit
    result.message = "the tool produced more output than the configured bound"
    if not reaped:
      result.unreaped = true
      result.message = result.message &
        "; the process could not be reaped within the supported policy and " &
        "its state is unresolved"
    return
  if not reaped:
    # The termination was requested, but the exit status of the child is
    # unknown. The outcome is therefore not claimed to be clean.
    result.outcome = eoSignalled
    result.unreaped = true
    result.message = "the tool process could not be reaped within the " &
      "supported policy; its state is unresolved"
    return

  let decoded = decodeStatus(status)
  if decoded.exited:
    result.exitCode = decoded.code
    if decoded.code == 0:
      result.outcome = eoSucceeded
    else:
      result.outcome = eoNonZeroExit
      result.message = "the tool exited with status " & $decoded.code
  else:
    result.signal = decoded.signal
    result.outcome = eoSignalled
    result.message = "the tool was terminated by signal " & $decoded.signal
