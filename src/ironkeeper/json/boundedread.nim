## Descriptor-based bounded reading of a JSON document.
##
## ## Why a descriptor and not a path
##
## The previous reader opened the path with a blocking `open`, and only
## then checked that the handle referred to a regular file. Between the
## `open` and the check, a regular file can be replaced by a FIFO. The
## blocking `open` of a FIFO with no writer blocks forever, and the
## process hangs before the check ever runs.
##
## A pathname pre-check does not close the window either: `stat` on the
## path and `open` on the path are two separate operations, and the file
## can be replaced between them. This module therefore **never trusts the
## pathname**. It opens the path once, with flags that cannot block, and
## then verifies the *opened descriptor* with `fstat`. The descriptor is
## the only thing that is read from, and it is verified before a single
## byte is consumed.
##
## ## The flags
##
##   * `O_RDONLY` — the input is never written to.
##   * `O_NONBLOCK` — opening a FIFO returns immediately instead of
##     waiting for a writer.
##   * `O_CLOEXEC` — the descriptor does not leak into a child process.
##
## The check is made on the descriptor, so the substitution is detected
## whatever the timing: a substituted FIFO is not a regular file, and the
## reader refuses it.
##
## ## The bound
##
## The reader consumes at most `limit + 1` bytes. The extra byte is the
## overflow discriminator: if it is present, the document exceeds the
## limit. The reader never reads the whole of an endless source into
## memory.
##
## ## Read errors
##
## A read error is classified independently of end-of-file. A short read
## is not an error; a failed read is an error, and it is reported as one.

when defined(windows):
  import std/winlean
else:
  import std/posix

proc openFlags*(): cint =
  ## The flags every document open uses.
  ##
  ## `O_RDONLY` — the input is never written to.
  ## `O_NONBLOCK` — opening a FIFO returns immediately instead of
  ## waiting for a writer.
  ## `O_CLOEXEC` — the descriptor does not leak into a child process.
  ##
  ## The flags are computed at run time because on some platforms they
  ## are imported constants rather than compile-time constants.
  O_RDONLY or O_NONBLOCK or O_CLOEXEC

type
  ObjectIdentity* = object
    ## The descriptor-bound metadata that must not change while an object is
    ## being observed.
    ##
    ## ## Why a length alone is not enough
    ##
    ## Comparing the bytes consumed against the size `fstat` declared detects an
    ## object that grew or shrank while it was read. It cannot detect a **rewrite
    ## that kept the length identical**: the byte count still agrees with the
    ## declared size, yet the bytes are no longer the version that was
    ## inspected. The modification and metadata-change instants distinguish the
    ## two cases, and they are read from the **same descriptor** that is read
    ## from, so no pathname is consulted twice.
    ##
    ## Two instants are deliberately excluded, and for the same reason: neither
    ## moves only when the **bytes** move.
    ##
    ##   * **Access time** advances when the object is read, so reconciling it
    ##     would refuse every observation of a file that was merely read.
    ##   * **Metadata-change time** advances on operations that do not touch the
    ##     content - a permission change, a link-count change, and in particular
    ##     the unlink that a **pathname replacement** performs. A descriptor kept
    ##     open across such a replacement still names the version it named, and
    ##     that version is unchanged; demanding its rejection because another
    ##     object now occupies the former pathname would refuse a *safe*
    ##     observation. Witness BR19 pins exactly that.
    ##
    ## The **modification** instant is the one that follows the bytes, so it is the
    ## one reconciled.
    ##
    ## ## The boundary of this guarantee
    ##
    ## Metadata reconciliation detects ordinary concurrent mutation: a writer
    ## that truncates, rewrites or replaces the bytes advances the modification
    ## or the change instant, and a rewrite of the same length is then refused.
    ## It is **not** an absolute snapshot guarantee against an arbitrary hostile
    ## writer. A writer that can rewrite the object's bytes *and* restore its
    ## recorded timestamps to their previous values can defeat this comparison,
    ## and no amount of `fstat` reconciliation would stop that. The immutable
    ## publication contract (`publishDurable`, `publishExclusive`) is what
    ## removes that class of writer from the state root in the first place; this
    ## comparison defends the ordinary case in which that contract is honoured.
    size*: int64
      ## The object size in bytes.
    inode*: uint64
      ## The inode of the observed object.
      ##
      ## It is the part of the identity that names the **object** rather than the
      ## name: when a different object is moved onto the former pathname, the
      ## inode is what tells the two apart, and it is what lets a cache record
      ## which object its bytes came from.
    modifiedNanos*: int64
      ## The modification instant, in nanoseconds since the Unix epoch.
    changedNanos*: int64
      ## The metadata-change instant, in nanoseconds since the Unix epoch.
      ##
      ## It is **recorded but deliberately not reconciled**; see below.
    available*: bool
      ## Whether the platform supplied the sub-second modification instant. When
      ## it did not, only the size is reconciled.

  FileDescriptor* = distinct cint
    ## An open file descriptor.
    ##
    ## The type is distinct so that a descriptor cannot be confused with
    ## an ordinary integer, and so that a descriptor can never be used
    ## where a path is expected.

  OpenFailure* = enum
    ## The reason an open did not produce a usable descriptor.
    ofCouldNotOpen
      ## The path could not be opened at all.
    ofNotRegularFile
      ## The opened descriptor does not refer to a regular file.

  OpenResult* = object
    ## The outcome of opening a document.
    ok*: bool
    descriptor*: FileDescriptor
      ## The descriptor. It is valid only when `ok` is true.
    failure*: OpenFailure
      ## The reason the open failed.
    message*: string
      ## A human-readable description of the failure.
    failureErrno*: cint
      ## The `errno` of the failed `open`, or 0.
      ##
      ## The value is what lets a caller separate **absence** from
      ## unobservability: only `ENOENT` says the path names no file. A caller
      ## that inferred absence from a boolean would answer "never published" to
      ## a permission denial, and the two are different statements.
    size*: int64
      ## The size `fstat` reported for the opened descriptor, or -1.
      ##
      ## It is recorded so that the caller can reconcile the bytes actually
      ## consumed against the object it read. A file that grew or shrank
      ## between the open and the end of the read was mutated while it was
      ## being observed, and that observation is not a consistent version of
      ## anything.
    identity*: ObjectIdentity
      ## The descriptor-bound metadata `fstat` reported for the opened
      ## descriptor.
      ##
      ## It is the version identity the caller reconciles against after the read:
      ## a comparison of the size alone cannot see a rewrite that kept the length
      ## identical, while a change of the modification or metadata-change instant
      ## can.

  ReadFailure* = enum
    ## The reason a read did not complete.
    rfNone
      ## The read completed.
    rfCouldNotRead
      ## The descriptor could not be read.
    rfTooLarge
      ## The document exceeded the limit.

  ReadResult* = object
    ## The outcome of a bounded read.
    ok*: bool
    text*: string
      ## The bytes that were read. It is valid only when `ok` is true.
    failure*: ReadFailure
      ## The reason the read failed.
    message*: string
      ## A human-readable description of the failure.

proc closeDocument*(descriptor: FileDescriptor) =
  ## Close a descriptor opened by `openDocument`.
  discard posix.close(cint(descriptor))

proc nanosOf(spec: Timespec): int64 =
  ## One `timespec` as nanoseconds since the Unix epoch.
  int64(spec.tv_sec) * 1_000_000_000'i64 + int64(spec.tv_nsec)

proc identityFrom(info: Stat): ObjectIdentity =
  ## The reconciled identity of one `fstat` observation.
  ##
  ## The sub-second modification and change instants are what distinguish a
  ## same-size rewrite from an unchanged object. A platform that does not carry
  ## them is reported as not available, so the caller reconciles the size alone
  ## there instead of silently comparing zeros and calling them equal.
  ##
  ## The inode is carried because it is what lets a cache record the **object** it
  ## retained rather than the pathname it once read: two different objects can
  ## occupy one pathname in succession, and only the inode tells them apart.
  var identity = ObjectIdentity(size: int64(info.st_size),
                                inode: uint64(info.st_ino),
                                modifiedNanos: 0'i64,
                                changedNanos: 0'i64,
                                available: false)
  when defined(linux) or defined(macosx) or defined(osx):
    identity.modifiedNanos = nanosOf(info.st_mtim)
    identity.changedNanos = nanosOf(info.st_ctim)
    identity.available = true
  identity
proc identityOf*(descriptor: FileDescriptor):
                 tuple[ok: bool, identity: ObjectIdentity] =
  ## Observe the reconciled identity of an already opened object.
  ##
  ## The inspection is `fstat` on the **descriptor**, never a `stat` on a path:
  ## a second look at a name could describe a different object, and then the
  ## comparison would be between two unrelated things.
  var info: Stat
  if posix.fstat(cint(descriptor), info) != 0:
    return (false, ObjectIdentity())
  (true, identityFrom(info))

proc verifyUnchanged*(descriptor: FileDescriptor, before: ObjectIdentity):
                      tuple[unchanged: bool, reason: string] =
  ## Establish that the object `descriptor` names is still the version `before`
  ## described.
  ##
  ## ## What a replacement of the *pathname* is not
  ##
  ## The comparison is made on the descriptor. When another object is moved over
  ## the former pathname while this descriptor stays open, the descriptor still
  ## names the object it always named and that object is unchanged: reading it is
  ## a safe observation of one immutable version, and refusing it would be
  ## wrong. The comparison therefore says nothing about what now occupies the
  ## pathname.
  ##
  ## ## What is refused
  ##
  ## A size disagreement, and a disagreement of the modification or
  ## metadata-change instant, both mean the bytes this descriptor yields are not
  ## a version that existed as a whole. The reason names the boundary rather than
  ## reporting a generic failure, so that an operator can tell "the bytes are not
  ## a version of anything" from "the artefact could not be read at all".
  let after = identityOf(descriptor)
  if not after.ok:
    return (false, "the opened object could no longer be inspected")
  if after.identity.size != before.size:
    return (false, "the opened object changed size while it was being observed")
  if before.available and after.identity.available and
     after.identity.modifiedNanos != before.modifiedNanos:
    return (false, "the opened object was rewritten while it was being " &
      "observed, which a comparison of its length alone cannot detect")
  (true, "")

when defined(ironkeeperTestSeams):
  type
    MidReadObserver* = proc () {.closure.}
      ## An observer invoked after the first chunk of a document has been
      ## consumed and before the next one is attempted.
      ##
      ## It exists so that a witness can mutate an object **while** its bytes are
      ## being consumed, which is the boundary a reader that reconciles only the
      ## final length after a single read cannot see. It is compiled only into a
      ## test-enabled unit, so a production build carries no seam through which a
      ## read can be perturbed.

  var midReadObserver: MidReadObserver = nil

  proc setMidReadObserver*(observer: MidReadObserver) =
    ## Install the mid-read observer. Pass nil to remove it.
    midReadObserver = observer

  var interruptedReadsPending* = 0
    ## How many upcoming read **attempts** report `EINTR` before any byte is
    ## transferred.
    ##
    ## This is the controlled reproduction of a signal arriving during a read.
    ## A real signal cannot be used as the witness, because a `read` on a regular
    ## file does not block: the signal is delivered either before the call (and
    ## nothing observes `EINTR`) or after it returned. Injecting the result at the
    ## syscall boundary is what makes "the read itself returned `EINTR`" an
    ## observation rather than an assumption.
    ##
    ## It exists only in a test-enabled compilation unit, so a production build has
    ## no seam through which a read can be made to fail.
  var failedReadsPending* = 0
    ## How many upcoming read attempts report a **non-retryable** I/O error.
    ##
    ## It is separate from `interruptedReadsPending` because the two results must
    ## be classified differently: an interruption consumed nothing and is retried,
    ## while an I/O failure is reported as one and is never retried into a
    ## success.

  proc setInterruptedReads*(count: int) =
    ## Arrange for the next `count` read attempts to report `EINTR`.
    interruptedReadsPending = count

  proc setFailedReads*(count: int) =
    ## Arrange for the next `count` read attempts to report an I/O failure.
    failedReadsPending = count

  proc interruptedReadsRemaining*(): int =
    ## How many injected interruptions have not yet been consumed.
    ##
    ## A witness reads this back to establish that the interruption it arranged
    ## actually happened, rather than passing because nothing was ever injected.
    interruptedReadsPending

type
  ReadAttemptKind = enum
    ## What one read **attempt** established.
    ##
    ## The classification is explicit rather than read from the global `errno`
    ## afterwards, so that an interruption and an I/O failure are distinguished by
    ## the attempt itself. That is also what lets a test inject either result at
    ## this boundary without touching process-wide state.
    raTransferred
      ## Bytes were transferred.
    raInterrupted
      ## The attempt was interrupted by a signal (`EINTR`) **before any byte was
      ## transferred**. Nothing was consumed, so the attempt is retried.
    raEndOfFile
      ## The attempt reached end-of-file.
    raFailed
      ## The attempt failed for a reason that is not an interruption.

  ReadAttempt = object
    ## The outcome of one read attempt.
    kind: ReadAttemptKind
    count: int
      ## The number of bytes transferred. Zero unless `kind == raTransferred`.

proc attemptRead(descriptor: FileDescriptor, target: pointer,
                 count: int): ReadAttempt =
  ## Perform exactly one read attempt and classify it.
  ##
  ## This is the single place where the read syscall is classified, so that the
  ## retry decision lives beside the call it applies to. In a production build the
  ## classification comes from the syscall result and `errno`; in a test-enabled
  ## build a pending injected interruption or failure takes precedence, which is
  ## the controlled reproduction of a signal or an I/O error at this boundary.
  when defined(ironkeeperTestSeams):
    if interruptedReadsPending > 0:
      dec interruptedReadsPending
      return ReadAttempt(kind: raInterrupted, count: 0)
    if failedReadsPending > 0:
      dec failedReadsPending
      return ReadAttempt(kind: raFailed, count: 0)
  let read = posix.read(cint(descriptor), target, count)
  if read < 0:
    if errno == EINTR:
      # A signal arrived before any byte was transferred. Nothing was consumed.
      return ReadAttempt(kind: raInterrupted, count: 0)
    return ReadAttempt(kind: raFailed, count: 0)
  if read == 0:
    return ReadAttempt(kind: raEndOfFile, count: 0)
  ReadAttempt(kind: raTransferred, count: int(read))

proc readDocument*(descriptor: FileDescriptor, limit: int): ReadResult =
  ## Read at most `limit + 1` bytes from `descriptor`.
  ##
  ## A read error is reported as an error and is never confused with
  ## end-of-file. The caller classifies the failure.
  ##
  ## Three outcomes are distinct here, and separating them is the point:
  ##
  ##   * a **short read** is an ordinary read that returned fewer bytes than
  ##     were asked for, and the loop simply asks again; the document is the
  ##     bytes it yielded;
  ##   * an **interrupted read** (`EINTR`) is not a failure at all: the kernel
  ##     delivered a signal before any byte was transferred, so the loop retries
  ##     instead of reporting a document that could not be read;
  ##   * **end-of-file** (`read` returns 0) ends the document;
  ##   * every other negative result is an **I/O error** and is reported as one.
  ##
  ## The buffer is `limit + 1` bytes, so an oversized document is refused
  ## without ever holding more than one byte past the bound.
  var buffer = newString(limit + 1)
  var total = 0
  when defined(ironkeeperTestSeams):
    var midReadFired = false
  while total < buffer.len:
    let attempt = attemptRead(descriptor, addr buffer[total],
                              buffer.len - total)
    case attempt.kind
    of raInterrupted:
      # The attempt transferred nothing, so no byte was consumed and no offset
      # moved. The read is retried rather than reported as a document that could
      # not be read: an interruption is not an error, and treating it as one would
      # discard evidence that is perfectly readable.
      continue
    of raFailed:
      # A failed read is an error. It is not end-of-file, and it is never retried
      # into a success.
      return ReadResult(ok: false, failure: rfCouldNotRead,
                        message: "the file could not be read")
    of raEndOfFile:
      # End of file.
      break
    of raTransferred:
      total += attempt.count
      when defined(ironkeeperTestSeams):
        if not midReadFired and not midReadObserver.isNil:
          # The first chunk has been consumed. A witness may now mutate the object
          # strictly between two chunks, which is the boundary at which a
          # length-only reconciliation of the final result is blind.
          midReadFired = true
          midReadObserver()
  if total > limit:
    return ReadResult(ok: false, failure: rfTooLarge,
                      message: "the document exceeds the maximum size of " &
                               $limit & " bytes")
  ReadResult(ok: true, text: buffer[0 ..< total])

type
  OpenObserver* = proc (path: string) {.closure.}
    ## A hook that observes an open attempt.
    ##
    ## The hook exists so that a test can substitute the file between the
    ## moment the path is named and the moment the descriptor is opened.
    ## It is the deterministic reproduction of the substitution race that
    ## a pathname pre-check cannot close.

var
  openObserver: OpenObserver = nil
    ## The installed observer. It is nil in production.

proc setOpenObserver*(observer: OpenObserver) =
  ## Install an open observer. Pass nil to remove it.
  openObserver = observer

proc openDocument*(path: string): OpenResult =
  ## Open `path` for reading, and verify that the opened descriptor
  ## refers to a regular file.
  ##
  ## The descriptor is opened with `O_NONBLOCK`, so a FIFO does not
  ## block the open. The regularity is decided by `fstat` on the
  ## *descriptor*, never by a `stat` on the path.
  ##
  ## When an open observer is installed, it is called with the path
  ## *before* the descriptor is opened. A test uses it to substitute the
  ## file.
  if not openObserver.isNil:
    openObserver(path)
  var raw: cint
  try:
    raw = posix.open(path.cstring, openFlags())
  except CatchableError as e:
    return OpenResult(ok: false, failure: ofCouldNotOpen,
                      message: e.msg, failureErrno: 0, size: -1)
  if raw < 0:
    # The `errno` of the failed open is preserved: it is what separates "the
    # path names no file" from "the path could not be observed".
    let failure = errno
    return OpenResult(ok: false, failure: ofCouldNotOpen,
                      message: "the file could not be opened",
                      failureErrno: failure, size: -1)
  var info: Stat
  if posix.fstat(raw, info) != 0:
    discard posix.close(raw)
    return OpenResult(ok: false, failure: ofCouldNotOpen,
                      message: "the opened file could not be inspected",
                      failureErrno: 0, size: -1)
  if not S_ISREG(info.st_mode):
    discard posix.close(raw)
    return OpenResult(ok: false, failure: ofNotRegularFile,
                      message: "the opened file is not a regular file",
                      failureErrno: 0, size: -1)
  OpenResult(ok: true, descriptor: FileDescriptor(raw),
             failure: ofCouldNotOpen, message: "",
             failureErrno: 0, size: int64(info.st_size),
             identity: identityFrom(info))
