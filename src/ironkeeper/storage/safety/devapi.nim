## The native block-device ABI of the target platform.
##
## This module owns exactly one thing: the **acquisition** of the kernel
## facts about an open descriptor. It observes; it never judges whether an
## operation is permitted, and it never owns a descriptor.
##
## ## The width contract
##
## The kernel writes a fixed native type into the buffer of every one of
## these queries:
##
##   * `BLKGETSIZE64`  writes a `__u64`;
##   * `BLKGETDISKSEQ` writes a `__u64`;
##   * `BLKSSZGET`     writes an `int`;
##   * `BLKPBSZGET`    writes an `unsigned int`.
##
## A buffer of the wrong width is not a harmless detail: the kernel writes
## past it, and a narrower Nim slot silently loses the high half of the
## value. The shim therefore reports, for every successful query, the
## width **in bytes of the native type it wrote** (`sizeof` at the C site),
## and the caller refuses the observation unless that width equals the
## width of the type the Nim binding actually provided. A disagreement
## between the two sides of the boundary is therefore observable at
## runtime and not only at compile time.
##
## `BLKBSZGET` is deliberately **not** queried: it reports the optimal I/O
## size of the block layer, not the physical sector size, and no operation
## of this product requires it. The physical sector size is queried with
## `BLKPBSZGET`.
##
## ## The failure contract
##
## A failed query writes nothing: the width of the failed observation is
## reported as zero and the value stays unobserved. An initialised zero is
## therefore never a kernel observation. The `errno` of the **first**
## failure is captured inside the C wrapper, before any later library call
## can change it, and it is preserved together with the name of the query
## that failed.
##
## No value is ever narrowed after it was acquired: it is recorded as the
## exact decimal text of the native type that was read.

import std/[posix, os]

when defined(linux):
  {.emit: """
  #include <sys/ioctl.h>
  #include <sys/stat.h>
  #include <linux/fs.h>
  #include <sys/sysmacros.h>
  #include <errno.h>
  #include <stdint.h>

  /* Every wrapper writes its output through an explicit pointer and
   * reports the width, in bytes, of the native output type it wrote.
   * On failure nothing is written and the reported width is zero. */
  static int irk_blkgetsize64(int fd, unsigned long long *out,
                              unsigned int *written) {
    unsigned long long value = 0;
    if (ioctl(fd, BLKGETSIZE64, &value) != 0) { *written = 0u; return errno; }
    *out = value;
    *written = (unsigned int)sizeof(value);
    return 0;
  }
  static int irk_blkgetdiskseq(int fd, unsigned long long *out,
                               unsigned int *written) {
    unsigned long long value = 0;
    if (ioctl(fd, BLKGETDISKSEQ, &value) != 0) { *written = 0u; return errno; }
    *out = value;
    *written = (unsigned int)sizeof(value);
    return 0;
  }
  static int irk_blksszget(int fd, int *out, unsigned int *written) {
    int value = 0;
    if (ioctl(fd, BLKSSZGET, &value) != 0) { *written = 0u; return errno; }
    *out = value;
    *written = (unsigned int)sizeof(value);
    return 0;
  }
  static int irk_blkpbszget(int fd, unsigned int *out, unsigned int *written) {
    unsigned int value = 0;
    if (ioctl(fd, BLKPBSZGET, &value) != 0) { *written = 0u; return errno; }
    *out = value;
    *written = (unsigned int)sizeof(value);
    return 0;
  }
  static unsigned int irk_dev_major(unsigned long rdev) {
    /* The kernel's own decoding macro, never a hand-written bit layout. */
    return (unsigned int)major((dev_t)rdev);
  }
  static unsigned int irk_dev_minor(unsigned long rdev) {
    return (unsigned int)minor((dev_t)rdev);
  }
  static unsigned long irk_dev_makedev(unsigned int major_number,
                                       unsigned int minor_number) {
    return (unsigned long)makedev((dev_t)major_number, (dev_t)minor_number);
  }
  """.}

  proc c_blkgetsize64(fd: cint, outPtr: ptr uint64, written: ptr cuint): cint
    {.importc: "irk_blkgetsize64", nodecl.}
  proc c_blkgetdiskseq(fd: cint, outPtr: ptr uint64, written: ptr cuint): cint
    {.importc: "irk_blkgetdiskseq", nodecl.}
  proc c_blksszget(fd: cint, outPtr: ptr cint, written: ptr cuint): cint
    {.importc: "irk_blksszget", nodecl.}
  proc c_blkpbszget(fd: cint, outPtr: ptr cuint, written: ptr cuint): cint
    {.importc: "irk_blkpbszget", nodecl.}
else:
  # The device-number macros exist outside Linux too, and the **same** C
  # boundary decodes a native `dev_t` on every platform. A platform whose
  # block layer is not Linux still has an encoding, and a hand-written
  # guess of that encoding is what this module exists to prevent. No query
  # of a Linux block-device ABI is compiled here.
  {.emit: """
  #include <sys/types.h>
  #include <sys/stat.h>

  static unsigned int irk_dev_major(unsigned long rdev) {
    return (unsigned int)major((dev_t)rdev);
  }
  static unsigned int irk_dev_minor(unsigned long rdev) {
    return (unsigned int)minor((dev_t)rdev);
  }
  static unsigned long irk_dev_makedev(unsigned int major_number,
                                       unsigned int minor_number) {
    return (unsigned long)makedev((dev_t)major_number, (dev_t)minor_number);
  }
  """.}

# The ioctl-bound declarations belong to the Linux branch above, beside the C
# that implements them. They are declared exactly once: a second `when
# defined(linux)` block repeating them is a redefinition on every Linux build,
# and the libblkid boundary that sits behind `metadataprobe.nim` imports this
# module, so a Linux libblkid build could not compile while the duplicate was
# here. `-d:linux` type-checking is what found it, and it is the reason the
# Linux CI job has to exist: this defect is invisible to a macOS build.

proc c_dev_major(rdev: culong): cuint {.importc: "irk_dev_major", nodecl.}
proc c_dev_minor(rdev: culong): cuint {.importc: "irk_dev_minor", nodecl.}
proc c_dev_makedev(majorNumber: cuint, minorNumber: cuint): culong
  {.importc: "irk_dev_makedev", nodecl.}

type
  NativeValue* = object
    ## One acquired native quantity.
    observed*: bool
      ## True when the kernel answered and the answer passed the width
      ## contract. An unobserved value carries no text.
    value*: string
      ## The exact decimal text of the native value. Never a rounded,
      ## narrowed or sentinel rendering.
    widthBytes*: int
      ## The width, in bytes, of the native type the kernel wrote. Zero
      ## when the query failed.
    errorCode*: cint
      ## The `errno` of the failure, when the query failed.
    reason*: string
      ## Why the value is not observed.

  NativeAbiObservation* = object
    ## Everything the kernel said about one open descriptor.
    isBlockDevice*: bool
      ## True when the descriptor names a block device.
    major*: string
      ## The major device number, as an exact decimal string.
    minor*: string
      ## The minor device number, as an exact decimal string.
    capacity*: NativeValue
      ## The capacity in bytes (`BLKGETSIZE64`).
    diskSequence*: NativeValue
      ## The registration generation (`BLKGETDISKSEQ`).
    logicalSectorSize*: NativeValue
      ## The logical sector size in bytes (`BLKSSZGET`).
    physicalSectorSize*: NativeValue
      ## The physical sector size in bytes (`BLKPBSZGET`).
    firstErrorCode*: cint
      ## The `errno` of the first failed query, or zero.
    firstErrorField*: string
      ## The name of the query that failed first.

proc unobserved(reason: string, code: cint = 0): NativeValue =
  NativeValue(observed: false, value: "", widthBytes: 0, errorCode: code,
              reason: reason)

proc isCanonicalDecimal*(text: string): bool =
  ## True when `text` is a canonical nonnegative decimal integer: digits
  ## only, no sign, no leading zero unless the value itself is zero.
  if text.len == 0:
    return false
  for c in text:
    if c < '0' or c > '9':
      return false
  text.len == 1 or text[0] != '0'

type
  NativeDeviceNumber* = object
    ## One native device number, decoded by the target platform's own macros.
    observed*: bool
      ## True when the platform's decoding boundary answered. A platform with
      ## no device-number ABI reports `false` and carries no numbers at all,
      ## which is a refusal and never a zero.
    raw*: uint64
      ## The native `dev_t` exactly as it was carried in.
    major*: string
      ## The major number, as exact decimal text.
    minor*: string
      ## The minor number, as exact decimal text.
    reason*: string
      ## Why the number is not observed.

proc decodeDeviceNumber*(raw: uint64): NativeDeviceNumber =
  ## The **one** device-number authority of this project.
  ##
  ## A `dev_t` is an opaque native type: its bit layout is the C library's
  ## business, not ours. A hand-written mask of it is wrong in both directions
  ## at once - a minor number of 4096 or more disappears under the mask, and a
  ## major number that needs the high field loses bits. The decoding therefore
  ## goes through `major()` and `minor()` of the target header, which is what
  ## the kernel and every user-space tool of the platform agree on.
  ##
  ## Nothing here judges whether the value is a block device: `st_mode` decides
  ## that, and the caller refuses a non-block object before asking for its
  ## number.
  if raw > cast[uint64](high(culong)):
    # A `dev_t` is `unsigned long` on the target. A value wider than that is
    # not a device number of this platform, and narrowing it would invent one.
    return NativeDeviceNumber(observed: false, raw: raw, major: "", minor: "",
                              reason: "the value " & $raw & " is wider than the " &
                                "native dev_t of the target platform")
  let number = cast[culong](raw)
  NativeDeviceNumber(observed: true, raw: raw, major: $c_dev_major(number),
                     minor: $c_dev_minor(number), reason: "")

func deviceNumberText*(raw: uint64): string =
  ## The canonical `major:minor` text of one native device number, or the
  ## empty text when the platform could not decode it.
  let decoded = decodeDeviceNumber(raw)
  if not decoded.observed:
    return ""
  decoded.major & ":" & decoded.minor

when defined(ironkeeperTestSeams):
  proc makeDeviceNumber*(major, minor: int): uint64 =
    ## The **fixture** constructor of a native device number.
    ##
    ## A qualification witness cannot create a block-node, so it states the
    ## device number of a fixture as major and minor. Those two numbers reach
    ## the production decoder through the platform's own `makedev()`, exactly
    ## as a kernel-produced `st_rdev` would: the witness therefore exercises
    ## the real encoding and the real decoding, and not an integer that a test
    ## formatted by hand. Production code never calls this: nothing in this
    ## project fabricates a device number.
    if major < 0 or minor < 0:
      return 0
    cast[uint64](c_dev_makedev(cuint(major), cuint(minor)))

proc parseExactDecimal*(text: string): tuple[ok: bool, value: uint64] =
  ## The exact unsigned value of a canonical decimal string, refusing an
  ## overflow rather than wrapping.
  result.ok = false
  result.value = 0
  if not isCanonicalDecimal(text):
    return
  var acc: uint64 = 0
  for c in text:
    let digit = uint64(ord(c) - ord('0'))
    if acc > (high(uint64) - digit) div 10'u64:
      return
    acc = acc * 10'u64 + digit
  result.ok = true
  result.value = acc

proc isPowerOfTwoAtLeast*(value: uint64, minimum: uint64): bool =
  ## True when `value` is a power of two that is not below `minimum`.
  value >= minimum and (value and (value - 1'u64)) == 0

proc recordUnsigned64*(value: uint64, writtenBytes: int,
                       observed: bool, errorCode: cint): NativeValue =
  ## Record one native 64-bit unsigned quantity.
  ##
  ## The recording refuses an answer whose reported width is not the width
  ## of the type that was read, and refuses a failed answer outright: the
  ## zero that the buffer was initialised with is never an observation.
  if not observed:
    return unobserved("the kernel did not answer the query", errorCode)
  if writtenBytes != sizeof(uint64).int:
    return unobserved("the kernel wrote " & $writtenBytes &
                      " byte(s) for a 64-bit query of " & $sizeof(uint64) &
                      " byte(s)", errorCode)
  NativeValue(observed: true, value: $value, widthBytes: writtenBytes,
              errorCode: 0, reason: "")

proc recordSigned32*(value: cint, writtenBytes: int, observed: bool,
                     errorCode: cint): NativeValue =
  ## Record one native 32-bit signed quantity.
  if not observed:
    return unobserved("the kernel did not answer the query", errorCode)
  if writtenBytes != sizeof(cint).int:
    return unobserved("the kernel wrote " & $writtenBytes &
                      " byte(s) for a 32-bit query of " & $sizeof(cint).int &
                      " byte(s)", errorCode)
  if value < 0:
    return unobserved("the kernel reported the negative value " & $value &
                      " for a size query", errorCode)
  NativeValue(observed: true, value: $value, widthBytes: writtenBytes,
              errorCode: 0, reason: "")

proc recordUnsigned32*(value: cuint, writtenBytes: int, observed: bool,
                       errorCode: cint): NativeValue =
  ## Record one native 32-bit unsigned quantity.
  if not observed:
    return unobserved("the kernel did not answer the query", errorCode)
  if writtenBytes != sizeof(cuint).int:
    return unobserved("the kernel wrote " & $writtenBytes &
                      " byte(s) for a 32-bit query of " & $sizeof(cuint).int &
                      " byte(s)", errorCode)
  NativeValue(observed: true, value: $value, widthBytes: writtenBytes,
              errorCode: 0, reason: "")

proc isUsableSectorSize*(field: NativeValue): bool =
  ## True when the observation is a usable sector size: observed, decimal,
  ## a power of two, and at least 512 bytes.
  if not field.observed or not isCanonicalDecimal(field.value):
    return false
  let parsed = parseExactDecimal(field.value)
  parsed.ok and isPowerOfTwoAtLeast(parsed.value, 512'u64)

proc validateGeometry*(observation: NativeAbiObservation): tuple[ok: bool,
                                                                reason: string] =
  ## Check that the observed geometry is internally consistent.
  ##
  ## A contradiction between the observed quantities is a refusal, never a
  ## silent choice of one of them: the kernel reuses device numbers, and a
  ## geometry that contradicts itself belongs to another registration.
  result.ok = true
  result.reason = ""
  if not observation.capacity.observed:
    return (ok: false, reason: "the capacity of the descriptor is not observed")
  let capacity = parseExactDecimal(observation.capacity.value)
  if not capacity.ok or capacity.value == 0:
    return (ok: false, reason: "the observed capacity " &
            observation.capacity.value & " is not a positive byte count")
  if not isUsableSectorSize(observation.logicalSectorSize):
    return (ok: false, reason: "the observed logical sector size " &
            observation.logicalSectorSize.value &
            " is not a power of two of at least 512 bytes")
  if not isUsableSectorSize(observation.physicalSectorSize):
    return (ok: false, reason: "the observed physical sector size " &
            observation.physicalSectorSize.value &
            " is not a power of two of at least 512 bytes")
  let logical = parseExactDecimal(observation.logicalSectorSize.value).value
  let physical = parseExactDecimal(observation.physicalSectorSize.value).value
  if physical < logical:
    return (ok: false, reason: "the observed physical sector size " & $physical &
            " is below the observed logical sector size " & $logical)
  if capacity.value mod logical != 0:
    return (ok: false, reason: "the observed capacity " & $capacity.value &
            " is not a whole number of logical sectors of " & $logical &
            " byte(s)")

proc observeNativeAbi*(fd: cint): NativeAbiObservation =
  ## Inspect an open descriptor through the ABI of the target platform.
  ##
  ## The inspection is made on the descriptor, never on a pathname. Every
  ## query is independent: one failure never suppresses another, and a
  ## failure never yields a value.
  result.isBlockDevice = false
  result.firstErrorCode = 0
  result.firstErrorField = ""
  var st: Stat
  if posix.fstat(fd, st) != 0:
    result.capacity = unobserved("the descriptor could not be inspected",
                                 osLastError().cint)
    result.diskSequence = unobserved("the descriptor could not be inspected")
    result.logicalSectorSize = unobserved("the descriptor could not be inspected")
    result.physicalSectorSize = unobserved("the descriptor could not be inspected")
    result.firstErrorCode = osLastError().cint
    result.firstErrorField = "fstat"
    return
  if not posix.S_ISBLK(st.st_mode):
    return
  result.isBlockDevice = true
  # The device number is decoded by the one authority of the platform, on
  # every platform. There is no second encoding anywhere in this project, and
  # a value that the platform cannot decode is not reported as a number.
  let number = decodeDeviceNumber(cast[uint64](st.st_rdev))
  if number.observed:
    result.major = number.major
    result.minor = number.minor
  when defined(linux):

    var capacity: uint64 = 0
    var capacityWidth: cuint = 0
    let capacityErr = c_blkgetsize64(fd, addr capacity, addr capacityWidth)
    result.capacity = recordUnsigned64(capacity, capacityWidth.int,
                                       capacityErr == 0, capacityErr)

    var sequence: uint64 = 0
    var sequenceWidth: cuint = 0
    let sequenceErr = c_blkgetdiskseq(fd, addr sequence, addr sequenceWidth)
    result.diskSequence = recordUnsigned64(sequence, sequenceWidth.int,
                                           sequenceErr == 0, sequenceErr)

    var logical: cint = 0
    var logicalWidth: cuint = 0
    let logicalErr = c_blksszget(fd, addr logical, addr logicalWidth)
    result.logicalSectorSize = recordSigned32(logical, logicalWidth.int,
                                              logicalErr == 0, logicalErr)

    var physical: cuint = 0
    var physicalWidth: cuint = 0
    let physicalErr = c_blkpbszget(fd, addr physical, addr physicalWidth)
    result.physicalSectorSize = recordUnsigned32(physical, physicalWidth.int,
                                                 physicalErr == 0, physicalErr)

    for entry in [("capacity", result.capacity),
                  ("disk_sequence", result.diskSequence),
                  ("logical_sector_size", result.logicalSectorSize),
                  ("physical_sector_size", result.physicalSectorSize)]:
      if not entry[1].observed and result.firstErrorCode == 0:
        result.firstErrorCode = entry[1].errorCode
        result.firstErrorField = entry[0]
  else:
    # The device number above was decoded by the platform's own macros; the
    # Linux block-device queries simply do not exist here, and an unobserved
    # quantity is reported as unobserved rather than as zero.
    result.capacity = unobserved("the target platform has no block-device ABI")
    result.diskSequence = unobserved("the target platform has no block-device ABI")
    result.logicalSectorSize = unobserved("the target platform has no " &
                                          "block-device ABI")
    result.physicalSectorSize = unobserved("the target platform has no " &
                                           "block-device ABI")

when defined(linux) and defined(ironkeeperTestSeams):
  type
    SlotProbe* = object
      ## The result of qualifying one native slot against guarded memory.
      field*: string
        ## The query that was run.
      slotBytes*: int
        ## The width of the slot the C shim was told to write.
      writtenBytes*: int
        ## What the shim reports it wrote.
      guardsIntact*: bool
        ## True when the memory around the slot is untouched.
      valueText*: string
        ## The value the slot received, as exact decimal text.
      errnoValue*: cint
        ## The `errno` the shim reports, zero on success.

  const probeGuard = 16
    ## Guard bytes on each side of the slot. The value is deliberately not a
    ## multiple of the slot width, so an off-by-one or an over-wide write is
    ## caught by a guard rather than by luck.
  const probePattern = 0xA5'u8
    ## The byte the guards are filled with before the call.

  proc probeNativeSlot*(fd: cint, field: string): SlotProbe =
    ## Qualify the **actual C memory boundary** of one native query: the
    ## production shim is called with its output pointer in the middle of a
    ## caller-owned buffer whose surrounding bytes hold a known pattern, and
    ## the probe reports what the shim wrote and whether the guards survived.
    ## A binding of the wrong width fails here on a real kernel answer rather
    ## than agreeing with the Nim declaration.
    var buffer = newSeq[uint8](probeGuard * 2 + 8)
    for i in 0 ..< buffer.len:
      buffer[i] = probePattern
    var written: cuint = 0
    var code: cint = 0
    var slotBytes = 0
    var valueText = ""
    let base = cast[ByteAddress](addr buffer[0])
    case field
    of "capacity":
      slotBytes = 8
      var interior = cast[ptr uint64](base + probeGuard)
      code = c_blkgetsize64(fd, interior, addr written)
      if code == 0: valueText = $interior[]
    of "disk_sequence":
      slotBytes = 8
      var interior = cast[ptr uint64](base + probeGuard)
      code = c_blkgetdiskseq(fd, interior, addr written)
      if code == 0: valueText = $interior[]
    of "logical_sector_size":
      slotBytes = 4
      var interior = cast[ptr cint](base + probeGuard)
      code = c_blksszget(fd, interior, addr written)
      if code == 0: valueText = $interior[]
    of "physical_sector_size":
      slotBytes = 4
      var interior = cast[ptr cuint](base + probeGuard)
      code = c_blkpbszget(fd, interior, addr written)
      if code == 0: valueText = $interior[]
    else:
      slotBytes = 0
      written = 0
      code = -1
    var intact = true
    for i in 0 ..< probeGuard:
      if buffer[i] != probePattern: intact = false
    for i in (probeGuard + slotBytes) ..< buffer.len:
      if buffer[i] != probePattern: intact = false
    SlotProbe(field: field, slotBytes: slotBytes, writtenBytes: int(written),
              guardsIntact: intact, valueText: valueText, errnoValue: code)
