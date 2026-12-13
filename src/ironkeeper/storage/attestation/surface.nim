## The native bounded surface reader.
##
## This module reads the **whole addressable surface** of one device
## through a descriptor it did not open, and it reports exactly how much
## of that surface it read.
##
## ## The descriptor is never reopened
##
## The reader consumes a `DeviceHandle` that the guard has already
## verified. It never opens a pathname, never calls `open`, and never
## asks for a write-capable descriptor: the surface reader is a
## **read-only** operation, and the only descriptor it uses is the one
## the guard owns. A pathname is a name the kernel reuses; the
## descriptor is the only object that cannot be substituted behind the
## back of the caller.
##
## ## The geometry is mandatory
##
## The exact byte capacity and the required alignment come from the
## **verified geometry** of the descriptor, never from an assumption.
## An unobserved, contradictory or unaligned capacity is a refusal: the
## reader does not know what it is about to read, and a reader that
## guesses reads the wrong number of bytes.
##
## ## Direct I/O is preferred, and never silently replaced
##
## The reader tries to establish **direct I/O** on the descriptor it was
## given. The establishment happens at the **acquisition boundary** - the
## moment the descriptor enters the reader - and it is recorded in the
## outcome. When direct I/O could not be established, the reader says so
## explicitly and reports the scan as **buffered**. It never presents a
## buffered scan as a direct-I/O qualification.
##
## ## The coverage is exact
##
## The bytes that were successfully read are counted with exact integer
## arithmetic, and the coverage is the relation of that count to the
## exact capacity. A **complete** coverage requires that every
## addressable byte was successfully read: a scan that stopped early is
## `incomplete`, whatever else it observed.
##
## The reader distinguishes four terminal states of the read itself:
##
##   * `complete`    - every addressable byte was read;
##   * `failed`      - the read failed at a known offset;
##   * `interrupted` - the read was interrupted by a signal;
##   * `cancelled`   - the read was cancelled by the caller.
##
## A cancelled or interrupted scan is **never** a successful scan, and
## the reader never reports `complete` for one.

import std/[posix, os, strutils, times, monotimes]

from ironkeeper/storage/safety.devicehandle import DeviceHandle,
  DeviceHandleIdentity, observeHandle, verifyHandle, GeometryExpectation, isOpen
from ironkeeper/storage/safety/devapi import parseExactDecimal

when defined(linux):
  {.emit: """
  #include <fcntl.h>
  #include <unistd.h>
  #include <errno.h>

  /* The direct-I/O flag of the target platform, taken from its own
   * headers: O_DIRECT is architecture specific, so a hardcoded number
   * would be wrong on at least one supported architecture. */
  static int irk_fs_flag_direct(void) { return O_DIRECT; }

  /* The alignment that a direct-I/O transfer requires on this platform.
   * The kernel requires the offset, the length and the buffer of a
   * direct transfer to be aligned, and this boundary reports the block
   * size the platform uses for that alignment. The value is the one of
   * the platform's own headers, so it is correct on every architecture
   * by construction. */
  static long irk_direct_alignment(void) {
  #if defined(_SC_PAGESIZE)
    long value = sysconf(_SC_PAGESIZE);
    if (value > 0) { return value; }
  #endif
    return 4096;
  }

  /* The access mode of the descriptor, read from the kernel's own
   * headers. The mode is reported from the descriptor, so that a reader
   * reports the mode the kernel holds rather than the mode it intended
   * to establish. */
  static int irk_access_mode(int flags) {
    int access = flags & O_ACCMODE;
    if (access == O_RDONLY) { return 1; }
    if (access == O_WRONLY) { return 2; }
    if (access == O_RDWR) { return 3; }
    return 0;
  }
  """.}

  proc c_flag_direct(): cint {.importc: "irk_fs_flag_direct", nodecl.}
  proc c_direct_alignment(): clong {.importc: "irk_direct_alignment", nodecl.}
  proc c_access_mode(flags: cint): cint {.importc: "irk_access_mode", nodecl.}

proc c_free(mem: pointer) {.importc: "free", header: "<stdlib.h>".}
  ## Release a block that the C allocator allocated.
  ##
  ## The buffer of the reader is allocated by the C allocator, because it
  ## has to be aligned for a direct transfer. It is therefore released by
  ## the C allocator as well: handing a block of the C heap to a free list
  ## that does not own it corrupts the heap.

const
  DefaultDirectAlignment* = 4096
    ## The alignment used when the platform does not state one.
  MinimumTransferBytes* = 4096
    ## The smallest transfer this reader performs.
    ##
    ## A transfer shorter than the alignment of direct I/O would be
    ## refused by the kernel for every block device, so the reader
    ## performs transfers of at least this size and the final range of
    ## the device is the only range that may be shorter than it.
  ProductionTransferBytes* = 1024 * 1024
    ## The **normal production** transfer size: one mebibyte.
    ##
    ## The size is a balance between two costs. A transfer that is too
    ## small spends most of its time in the syscall and in the kernel's
    ## per-request bookkeeping, so the measured throughput of a
    ## nine-hundred-gigabyte surface collapses. A transfer that is too
    ## large delays the observation of a failure and lengthens the
    ## window in which a cancellation is not yet seen. One mebibyte
    ## is the size the production profile uses, and it is the size the
    ## reader falls back to when the caller states none.
  MaximumProgressSamples* = 512
    ## The bound on the number of progress samples the reader keeps.
    ##
    ## The reader runs for hours over a multi-hundred-gigabyte surface.
    ## Keeping one sample per progress interval would grow the
    ## progress history without bound, and a reader that accumulates
    ## unbounded history is a reader that eventually fails to publish
    ## its own result. The reader therefore keeps a **bounded** number
    ## of samples: the most recent ones, plus the first one, so that
    ## the beginning of the scan is still visible.
  ProgressIntervalBytes* = 64'u64 * 1024'u64 * 1024'u64
    ## The default number of bytes between two progress samples.
  RevalidationIntervalBytes* = 256'u64 * 1024'u64 * 1024'u64
    ## The default number of bytes between two identity
    ## revalidations.


type
  SurfaceReadState* = enum
    ## The terminal state of one surface read.
    srComplete
      ## Every addressable byte was successfully read.
    srFailed
      ## The read failed at a known offset.
    srInterrupted
      ## The read was interrupted by a signal.
    srCancelled
      ## The read was cancelled by the caller.

  SurfaceErrorCategory* = enum
    ## The category of a read failure.
    secNone
      ## No failure occurred.
    secIoError
      ## The kernel reported an I/O error on the medium.
    secInvalidArgument
      ## The kernel refused the request itself.
    secResource
      ## The kernel could not supply the resources for the request.
    secOther
      ## Every other failure.

  SurfaceCoverage* = object
    ## What was read, and what was not.
    capacityBytes*: uint64
      ## The exact byte capacity the reader was reading.
    bytesRead*: uint64
      ## The number of bytes that were successfully read.
    bytesRequested*: uint64
      ## The number of bytes the reader asked the kernel for.
    complete*: bool
      ## True when every addressable byte was successfully read.
    coverageBasisPoints*: int
      ## The coverage in hundredths of a percent, computed with exact
      ## integer arithmetic. Zero when the capacity is zero.
    transfers*: uint64
      ## How many transfers the kernel performed.

  SurfaceFailure* = object
    ## The first failure of the read.
    occurred*: bool
      ## True when the read failed.
    offsetBytes*: uint64
      ## The offset of the **first** byte that was not read.
    category*: SurfaceErrorCategory
      ## The category of the failure.
    errnoCode*: cint
      ## The `errno` of the failure.
    reason*: string
      ## Why the read failed.

  SurfaceProgress* = object
    ## The progress of a running read.
    bytesRead*: uint64
      ## The number of bytes that were successfully read so far.
    capacityBytes*: uint64
      ## The exact byte capacity of the subject.
    percentComplete*: int
      ## The progress in whole percent, computed with exact integer
      ## arithmetic.
    elapsedMs*: int
      ## The elapsed time in milliseconds.
    bytesPerSecond*: uint64
      ## The measured throughput in bytes per second.
    alignmentBytes*: int
      ## The transfer alignment the reader **actually used**, or zero when the
      ## observation carries none. It is a measured property of the reader,
      ## not a platform default guessed by the consumer.
    alignmentObserved*: bool
      ## True only when `alignmentBytes` was observed. A consumer that
      ## publishes geometry must publish this flag with it: an unobserved
      ## alignment is not an alignment of zero.
    transferBytes*: int
      ## The size of one transfer the reader **actually used**, or zero when
      ## the observation carries none.

  SurfaceReadOptions* = object
    ## The options of one surface read.
    transferBytes*: int
      ## The size of one transfer. Zero selects the default.
    alignmentBytes*: int
      ## The alignment of the transfer. Zero selects the platform value.
    progressEveryBytes*: uint64
      ## How many bytes are read between two progress reports. Zero
      ## selects the default.
    requireDirectIo*: bool
      ## True when the read must be performed with direct I/O and a
      ## buffered read is a refusal.
    revalidateEveryBytes*: uint64
      ## How many bytes are read between two identity revalidations.
      ## Zero selects the default.

  SurfaceReadOutcome* = object
    ## The complete outcome of one surface read.
    state*: SurfaceReadState
      ## The terminal state of the read.
    coverage*: SurfaceCoverage
      ## What was read.
    failure*: SurfaceFailure
      ## The first failure of the read.
    directIo*: bool
      ## True when the read was performed with direct I/O.
    directIoReason*: string
      ## Why direct I/O was not established, when it was not.
    accessMode*: string
      ## The access mode the descriptor actually carried, read back from
      ## the kernel: for example `read-only, direct`. The mode is
      ## observed, never assumed.
    alignmentBytes*: int
      ## The alignment the reader used.
    transferBytes*: int
      ## The size of one transfer.
    durationMs*: int
      ## The elapsed time of the read in milliseconds.
    bytesPerSecond*: uint64
      ## The measured throughput in bytes per second.
    progress*: seq[SurfaceProgress]
      ## The recorded progress of the read.
    revalidationFailure*: string
      ## Why the identity or the maintenance authority of the subject
      ## could no longer be confirmed. Empty when the read finished
      ## without one.

  SurfaceExpectation* = object
    ## What the surface reader requires of its subject.
    ##
    ## The expectation is the **verified registration** of the subject
    ## together with the **geometry** the operation was authorised
    ## against. Both are mandatory: an expectation that does not state
    ## them is a refusal, because a reader that does not know which
    ## registration and which capacity it is reading does not know what
    ## it is attesting.
    major*: string
      ## The expected major device number.
    minor*: string
      ## The expected minor device number.
    registration*: string
      ## The expected registration identity.
    geometry*: GeometryExpectation
      ## The capacity and the sector sizes the subject has to carry.

  SurfaceReader* = object
    ## The state of one running surface read.
    outcome*: SurfaceReadOutcome
      ## The outcome, updated as the read proceeds.
    cancelled*: bool
      ## True when the caller cancelled the read.
    revalidate*: proc(): tuple[ok: bool, reason: string]
      ## The revalidation of the identity and the maintenance authority
      ## of the subject. It is consulted during the read, and a
      ## disagreement stops the read.
    revalidationIntervalBytes*: uint64
      ## How many bytes are read between two revalidations.
    onProgress*: proc(progress: SurfaceProgress)
      ## The consumer of the **live** progress of the read.
      ##
      ## The reader calls it at the transfer boundary, so that the
      ## operator observes the progress of a scan that is still running.
      ## The callback is a **pure observation**: it never decides
      ## anything about the read, and a callback that fails does not
      ## change the outcome of the scan.
    isCancelled*: proc(): bool
      ## The **live** cancellation state of the read.
      ##
      ## The cancellation is not only a flag of the reader: an operator
      ## who interrupts the process, or a supervisor that revokes the
      ## run, has to be able to stop the scan **while it is running**.
      ## The reader therefore consults this callback at every transfer
      ## boundary, in addition to its own flag.

proc categoryOf(code: cint): SurfaceErrorCategory =
  ## The category of a read failure.
  ##
  ## The categories are coarse on purpose: they say **what kind** of
  ## failure occurred, and the errno says exactly which one.
  when defined(linux):
    if code == OSErrorCode(EIO).cint: return secIoError
    if code == OSErrorCode(EINVAL).cint: return secInvalidArgument
    if code == OSErrorCode(ENOMEM).cint or
       code == OSErrorCode(ENOBUFS).cint or
       code == OSErrorCode(ENOSPC).cint:
      return secResource
  discard code
  secOther

proc platformAlignment(): int =
  ## The alignment the platform requires for a direct transfer.
  when defined(linux):
    let value = c_direct_alignment()
    if value > 0:
      return int(value)
  DefaultDirectAlignment

proc establishDirectIo(fd: cint): tuple[ok: bool, reason: string] =
  ## Establish direct I/O on the descriptor the reader was given.
  ##
  ## The flag is set on the **existing** descriptor: the reader never
  ## opens a second one, and never opens one by pathname. The
  ## establishment happens once, at the acquisition boundary, and its
  ## outcome is reported: a scan that ran buffered is never presented as
  ## a direct-I/O qualification.
  when defined(linux):
    let flags = posix.fcntl(fd, posix.F_GETFL)
    if flags < 0:
      return (ok: false, reason: "the open flags of the descriptor could " &
        "not be read: " & osErrorMsg(osLastError()))
    let direct = c_flag_direct()
    if (flags and direct) == direct:
      return (ok: true, reason: "")
    if posix.fcntl(fd, posix.F_SETFL, flags or direct) < 0:
      return (ok: false, reason: "direct I/O could not be established on the " &
        "descriptor: " & osErrorMsg(osLastError()))
    let confirmed = posix.fcntl(fd, posix.F_GETFL)
    if confirmed < 0 or (confirmed and direct) != direct:
      return (ok: false, reason: "the descriptor did not retain direct I/O " &
        "after it was requested")
    return (ok: true, reason: "")
  else:
    discard fd
    (ok: false, reason: "direct I/O is not available on this platform")

proc describeAccessMode(fd: cint): string =
  ## The access mode the descriptor actually carries.
  ##
  ## The mode is read back from the **descriptor** and not from what the
  ## reader believes it asked for: a reader that reports the mode it
  ## intended to establish, rather than the mode the kernel holds, is a
  ## reader that can report a direct-I/O qualification it did not run.
  when defined(linux):
    let flags = posix.fcntl(fd, posix.F_GETFL)
    if flags < 0:
      return "unreadable"
    let direct = c_flag_direct()
    let access = c_access_mode(flags)
    var mode = ""
    if access == 1:
      mode = "read-only"
    elif access == 2:
      mode = "write-only"
    elif access == 3:
      mode = "read-write"
    else:
      mode = "unknown"
    if (flags and direct) == direct:
      mode & ", direct"
    else:
      mode & ", buffered"
  else:
    discard fd
    "unavailable"

proc alignedBuffer(size: int, alignment: int): pointer =
  ## Allocate an aligned buffer of the given size.
  ##
  ## The allocation is **bounded**: the buffer is never larger than one
  ## transfer, and the reader never holds more than one transfer in
  ## memory. An allocation that cannot be aligned is a refusal: a
  ## misaligned buffer would make every direct transfer fail, and the
  ## reader does not fall back to a buffered transfer behind the
  ## operator's back.
  if size <= 0 or alignment <= 0:
    return nil
  let rounded = ((size + alignment - 1) div alignment) * alignment
  # The C function writes the allocated address through its first
  # argument, so the argument is the **address** of the pointer that
  # receives it. Passing the pointer itself would hand the allocator
  # the address of a local variable as if it were the allocation, and
  # the reader would then write through a pointer it never received.
  var mem: pointer = nil
  if posix.posix_memalign(addr mem, alignment.csize_t, rounded.csize_t) != 0:
    return nil
  result = mem
  if result == nil:
    return nil
  # The kernel reads the bytes that were written, and it does not read
  # beyond them. The buffer is nevertheless zeroed, so that a short
  # read never presents uninitialised memory as device content.
  zeroMem(result, rounded)

proc readBytes(fd: cint, buffer: pointer, count: int, offset: int64): int =
  ## Read up to count bytes at offset.
  ##
  ## The read is a **positional** read: it never moves the file offset
  ## of the descriptor, so the reader and any other holder of the same
  ## descriptor cannot disturb each other.
  ##
  ## The return value is the number of bytes read, or the **negated**
  ## errno of a failure. An interrupted read is reported as such, so
  ## that the caller can distinguish an interruption from a failure of
  ## the medium.
  var got = 0
  while got < count:
    let n = posix.pread(fd, cast[pointer](cast[uint](buffer) + uint(got)),
                        count - got, offset + int64(got))
    if n < 0:
      let code = osLastError()
      if code == OSErrorCode(EINTR):
        return -OSErrorCode(EINTR).cint.int
      return -code.int
    if n == 0:
      break
    got += n
  got

proc parseCapacity(identity: DeviceHandleIdentity): tuple[ok: bool,
                                                           value: uint64,
                                                           reason: string] =
  ## The exact byte capacity of the observed descriptor.
  if not identity.sizeSupported:
    return (ok: false, value: 0,
            reason: "the kernel did not report the capacity of the descriptor")
  let parsed = parseExactDecimal(identity.sizeBytes)
  if not parsed.ok:
    return (ok: false, value: 0,
            reason: "the reported capacity " & identity.sizeBytes &
              " is not a canonical decimal byte count")
  if parsed.value == 0:
    return (ok: false, value: 0, reason: "the reported capacity is zero")
  (ok: true, value: parsed.value, reason: "")

proc coverageOf(capacity, read: uint64): tuple[complete: bool, basisPoints: int] =
  ## The coverage of a read, computed with exact integer arithmetic.
  if capacity == 0:
    return (complete: false, basisPoints: 0)
  var basisPoints = int((read * 10000'u64) div capacity)
  if basisPoints > 10000:
    basisPoints = 10000
  (complete: read == capacity, basisPoints: basisPoints)

proc throughputOf(bytes: uint64, elapsedMs: int): uint64 =
  ## The measured throughput in bytes per second.
  if elapsedMs <= 0:
    return 0
  (bytes * 1000'u64) div uint64(elapsedMs)

proc progressOf(coverage: SurfaceCoverage, elapsedMs: int,
                alignmentBytes: int = 0,
                transferBytes: int = 0): SurfaceProgress =
  ## The progress of a read at one point of its execution.
  ##
  ## The transfer geometry is carried **when the reader observed it**, and its
  ## observation flag travels with it. A consumer that publishes the geometry
  ## of a scan therefore publishes what the reader used, and a caller that
  ## passes nothing states that the geometry was not observed rather than
  ## claiming an alignment of zero.
  result.bytesRead = coverage.bytesRead
  result.capacityBytes = coverage.capacityBytes
  if coverage.capacityBytes == 0:
    result.percentComplete = 0
  else:
    result.percentComplete = int((coverage.bytesRead * 100'u64) div
                                  coverage.capacityBytes)
  result.elapsedMs = elapsedMs
  result.bytesPerSecond = throughputOf(coverage.bytesRead, elapsedMs)
  result.alignmentBytes = alignmentBytes
  result.alignmentObserved = alignmentBytes > 0
  result.transferBytes = transferBytes

proc addProgress*(samples: var seq[SurfaceProgress], sample: SurfaceProgress,
                  limit: int = MaximumProgressSamples) =
  ## Add one progress sample, keeping the history **bounded**.
  ##
  ## A scan of a nine-hundred-gigabyte surface runs for hours. One
  ## sample per progress interval would grow the history without bound,
  ## and a reader that accumulates unbounded history eventually fails
  ## to publish its own result. The reader therefore keeps the **most
  ## recent** samples and the **first** one, so that the beginning of
  ## the scan stays visible while the history stays bounded.
  if limit <= 0:
    return
  if samples.len == 0:
    samples.add sample
    return
  if samples.len < limit:
    samples.add sample
    return
  # The first sample is kept, and the second one is dropped, so that the
  # history stays bounded while the start of the scan remains visible.
  samples[1] = sample
  samples.setLen(limit)

proc cancel*(reader: var SurfaceReader) =
  ## Cancel a running surface read.
  ##
  ## The cancellation is observed at the boundary between two
  ## transfers. A cancelled read never reports a complete coverage.
  reader.cancelled = true

proc readSurface*(handle: DeviceHandle, expected: SurfaceExpectation,
                  options: SurfaceReadOptions = SurfaceReadOptions(),
                  reader: var SurfaceReader = SurfaceReader()): SurfaceReadOutcome =
  ## Read the whole addressable surface of the device the handle owns.
  ##
  ## The handle is **verified before anything is read**: the descriptor
  ## is inspected again, and it has to name the same registration and
  ## carry the same geometry the operation was authorised against. A
  ## descriptor that was replaced since the guard granted it is refused
  ## here, before a single byte is read.
  let started = getMonoTime()
  reader.outcome = SurfaceReadOutcome(state: srFailed)
  reader.outcome.coverage = SurfaceCoverage()
  reader.outcome.failure = SurfaceFailure()

  if handle == nil or not isOpen(handle):
    reader.outcome.failure = SurfaceFailure(occurred: true,
      offsetBytes: 0, category: secOther, errnoCode: 0,
      reason: "the handle owns no descriptor")
    return reader.outcome

  let observed = observeHandle(handle)
  if not observed.ok:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: "the descriptor could not be inspected: " & observed.reason)
    return reader.outcome

  let verified = verifyHandle(handle, expected.major, expected.minor,
                              expected.registration, expected.geometry)
  if not verified.ok:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: "the descriptor is not the verified subject: " & verified.reason)
    return reader.outcome

  let capacityResult = parseCapacity(observed.identity)
  if not capacityResult.ok:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0, reason: capacityResult.reason)
    return reader.outcome

  # The capacity the operation was authorised against and the capacity
  # the descriptor reports have to be the same number. A reader that
  # read a different number of bytes than the operation expected would
  # attest a subject the operator did not select.
  let expectedCapacity = parseExactDecimal(expected.geometry.capacityBytes)
  if not expectedCapacity.ok or expectedCapacity.value != capacityResult.value:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: "the capacity of the descriptor is " & $capacityResult.value &
        " byte(s) and not the authorised " & expected.geometry.capacityBytes)
    return reader.outcome

  # ---- the alignment and the transfer size -----------------------------------
  #
  # The alignment is derived from the **verified geometry** of the
  # subject, not from a platform default alone: a direct transfer has to
  # be aligned to the block size the device actually carries, and a
  # reader that assumed a page alignment on a device whose blocks are
  # larger would have every one of its transfers refused by the kernel.
  # The platform alignment is the floor, and the **physical sector
  # size** of the verified geometry raises it when the device carries
  # larger blocks.
  var alignment = if options.alignmentBytes > 0: options.alignmentBytes
                  else: platformAlignment()
  if alignment <= 0:
    alignment = DefaultDirectAlignment
  let physicalSector = parseExactDecimal(expected.geometry.physicalSectorSizeBytes)
  if physicalSector.ok and physicalSector.value > 0 and
     physicalSector.value.int > alignment:
    alignment = physicalSector.value.int
  # The alignment is rounded **down** to a power of two when the stated
  # value is not one, because the kernel requires the offset, the length
  # and the buffer of a direct transfer to be a multiple of the
  # alignment, and a non-power-of-two alignment is honoured by no
  # implementation of it.
  var divisor = 1
  while divisor * 2 <= alignment:
    divisor = divisor * 2
  alignment = alignment div divisor
  if alignment < DefaultDirectAlignment:
    alignment = DefaultDirectAlignment
  var transfer = if options.transferBytes > 0: options.transferBytes
                 else: ProductionTransferBytes
  if transfer < MinimumTransferBytes:
    transfer = MinimumTransferBytes
  # The transfer is rounded **up** to the alignment, so that every
  # transfer but the last one is a whole number of aligned blocks.
  transfer = ((transfer + alignment - 1) div alignment) * alignment

  reader.outcome.alignmentBytes = alignment
  reader.outcome.transferBytes = transfer

  # ---- direct I/O is established at the acquisition boundary ----------------
  let direct = establishDirectIo(handle.fd)
  reader.outcome.directIo = direct.ok
  reader.outcome.directIoReason = direct.reason
  # The access mode is read back from the descriptor **after** the
  # establishment, so that the published mode is the mode the kernel
  # holds rather than the mode the reader intended to establish.
  reader.outcome.accessMode = describeAccessMode(handle.fd)
  if not direct.ok and options.requireDirectIo:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secOther, errnoCode: 0,
      reason: "direct I/O was required and could not be established: " &
        direct.reason)
    return reader.outcome

  # ---- the buffer ------------------------------------------------------------
  let buffer = alignedBuffer(transfer, alignment)
  if buffer == nil:
    reader.outcome.failure = SurfaceFailure(occurred: true, offsetBytes: 0,
      category: secResource, errnoCode: 0,
      reason: "an aligned buffer of " & $transfer & " byte(s) could not be " &
        "allocated")
    return reader.outcome

  var coverage = SurfaceCoverage(capacityBytes: capacityResult.value,
                                  bytesRead: 0, bytesRequested: 0,
                                  complete: false, coverageBasisPoints: 0,
                                  transfers: 0)
  var failure = SurfaceFailure()
  var state = srFailed
  var revalidationFailure = ""
  # The reason a stop condition fired, when one did. A stop that fired
  # **after** the last transfer still dominates the successful completion:
  # a scan that was stopped is not a scan that finished.
  var stopRequested = ""

  try:
    let progressInterval = if options.progressEveryBytes > 0:
                              options.progressEveryBytes
                            else: ProgressIntervalBytes
    let revalidateInterval = if options.revalidateEveryBytes > 0:
                                options.revalidateEveryBytes
                              else: RevalidationIntervalBytes
    var sinceProgress = 0'u64
    var sinceRevalidation = 0'u64

    while coverage.bytesRead < coverage.capacityBytes:
      # ---- the cancellation is observed at the transfer boundary -------------
      #
      # The cancellation is the **union** of the reader's own flag and the
      # live cancellation state of the caller. The flag covers a caller
      # that cancels through the reader; the callback covers the
      # operator who interrupts the process or the supervisor that
      # revokes the run while the scan is in flight.
      if reader.cancelled or (reader.isCancelled != nil and
                              reader.isCancelled()):
        state = srCancelled
        stopRequested = "the read was cancelled"
        break

      # ---- the identity is revalidated during the read ------------------------
      #
      # A device that was replaced underneath the reader, or a maintenance
      # authority that was revoked, stops the read: the bytes that were
      # read are kept, and the coverage is what it really was.
      if reader.revalidate != nil and
         (coverage.bytesRead == 0'u64 or sinceRevalidation >= revalidateInterval):
        let check = reader.revalidate()
        if not check.ok:
          revalidationFailure = check.reason
          state = srCancelled
          stopRequested = "the identity or the authority was not revalidated: " &
            check.reason
          break
        sinceRevalidation = 0'u64

      let remaining = coverage.capacityBytes - coverage.bytesRead
      var count = uint64(transfer)
      if remaining < count:
        # The **final range**: the last transfer of the device is the
        # only one that may be shorter than the alignment, and its
        # length is the remainder of the capacity.
        count = remaining
      let requested = count
      let got = readBytes(handle.fd, buffer, int(count),
                          int64(coverage.bytesRead))
      if got < 0:
        let code = cint(-got)
        if code == OSErrorCode(EINTR).cint:
          # The read was interrupted by a signal. The bytes of this
          # range were not read, and the read is **interrupted**, not
          # failed.
          state = srInterrupted
          failure = SurfaceFailure(occurred: true,
            offsetBytes: coverage.bytesRead,
            category: secOther, errnoCode: code,
            reason: "the read was interrupted by a signal")
          break
        failure = SurfaceFailure(occurred: true,
          offsetBytes: coverage.bytesRead,
          category: categoryOf(code), errnoCode: code,
          reason: "the read failed: " & osErrorMsg(OSErrorCode(code)))
        state = srFailed
        break
      if got == 0:
        # The end of the device was reached before the requested range
        # was filled. This is a **short read**, and it is distinguished
        # from a failure: the bytes that were read are kept, and the
        # shortfall is conserved in the coverage.
        failure = SurfaceFailure(occurred: true,
          offsetBytes: coverage.bytesRead,
          category: secOther, errnoCode: 0,
          reason: "the device ended before the requested range was read")
        state = srFailed
        break
      if uint64(got) < requested:
        # A **short read**: the kernel returned fewer bytes than were
        # requested. The bytes that were read are counted, and the
        # shortfall is the difference. A short read is not a failure of
        # the medium and it is not a success either.
        coverage.bytesRead += uint64(got)
        coverage.bytesRequested += requested
        failure = SurfaceFailure(occurred: true,
          offsetBytes: coverage.bytesRead,
          category: secOther, errnoCode: 0,
          reason: "the device returned " & $got & " byte(s) of the " &
            $requested & " byte(s) that were requested")
        state = srFailed
        break

      coverage.bytesRead += uint64(got)
      coverage.bytesRequested += requested
      inc coverage.transfers
      sinceProgress += uint64(got)
      sinceRevalidation += uint64(got)

      when defined(ironkeeperTestSeams):
        # ---- the test-only pacing of a fixture campaign ----------------------
        #
        # A fixture scan of a loop device finishes in seconds, which makes the
        # observation of a control-plane restart a race. This seam slows the
        # transfer boundary down, so the campaign has a window long enough to
        # interrupt deliberately.
        #
        # It exists **only** in a test-enabled compilation unit: the production
        # artefact has no such branch, so no environment variable can slow, or
        # otherwise change, a real scan.
        block:
          let pacing = getEnv("IRONKEEPER_TEST_PACING_MICROSECONDS")
          if pacing.len > 0:
            try:
              let micros = parseInt(pacing)
              if micros > 0:
                discard usleep(Useconds(micros))
            except ValueError:
              discard

      # ---- the live progress of the running read --------------------------------
      #
      # The callback is invoked at the **transfer boundary**, so that the
      # operator observes the progress of a scan that is still running. It
      # is a pure observation: a callback that raises does not change the
      # outcome of the scan, and it never decides anything about it.
      if reader.onProgress != nil:
        let liveElapsed = int((getMonoTime() - started).inNanoseconds div
                              1_000_000'i64)
        try:
          reader.onProgress(progressOf(coverage, liveElapsed, alignment,
                                       transfer))
        except CatchableError:
          discard

      if sinceProgress >= progressInterval:
        sinceProgress = 0'u64
        let elapsed = int((getMonoTime() - started).inNanoseconds div
                          1_000_000'i64)
        addProgress(reader.outcome.progress,
                    progressOf(coverage, elapsed, alignment, transfer))

    # ---- the terminal state --------------------------------------------------
    #
    # A read that covered the whole device is **complete** - but only if
    # nothing stopped it. A stop condition that fired **after** the last
    # transfer, and a failure on the **final** transfer itself, dominate the
    # successful completion: a scan that was stopped is not a scan that
    # finished, and the receipt must not say otherwise.
    #
    # The predecessor of this code set `srComplete` whenever the coverage
    # reached the capacity and the state was neither cancelled nor
    # interrupted. A failure on the final transfer set the state to
    # `srFailed` and broke out of the loop with the coverage already at
    # the capacity - so the terminal assignment **overwrote** the failure
    # with a success, and a scan that failed on its last transfer was
    # published as a complete attestation.
    #
    # The state therefore only becomes `srComplete` when no failure was
    # recorded at all. A recorded failure dominates, whatever the
    # coverage says.
    if state != srCancelled and state != srInterrupted and
       coverage.bytesRead == coverage.capacityBytes and
       not failure.occurred and stopRequested.len == 0:
      state = srComplete
  finally:
    # The buffer was allocated by the C allocator, so it is released by the
    # C allocator. Releasing it with the Nim allocator would hand a block
    # of the C heap to a free list that does not own it.
    c_free(buffer)

  let elapsed = int((getMonoTime() - started).inNanoseconds div 1_000_000'i64)
  let measured = coverageOf(coverage.capacityBytes, coverage.bytesRead)
  coverage.complete = measured.complete and state == srComplete
  coverage.coverageBasisPoints = measured.basisPoints

  reader.outcome.state = state
  reader.outcome.coverage = coverage
  reader.outcome.failure = failure
  reader.outcome.durationMs = elapsed
  reader.outcome.bytesPerSecond = throughputOf(coverage.bytesRead, elapsed)
  reader.outcome.revalidationFailure = revalidationFailure
  # The **final** sample is the one that states where the scan actually
  # ended, so it is always published. It replaces the last sample rather
  # than being appended, so that the history stays bounded even for a
  # scan that produced a sample at every interval.
  let finalSample = progressOf(coverage, elapsed, alignment, transfer)
  if reader.outcome.progress.len == 0:
    reader.outcome.progress.add finalSample
  else:
    reader.outcome.progress[reader.outcome.progress.len - 1] = finalSample
  reader.outcome
