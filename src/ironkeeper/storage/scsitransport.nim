## The SG_IO transport of one bounded diagnostic command.
##
## ## What the module separates
##
## One diagnostic command produces **eight** independent facts, and the
## module never collapses them into a Boolean:
##
##   * the `ioctl` result and its `errno`;
##   * the SCSI status;
##   * the host (transport) status;
##   * the driver status;
##   * the sense bytes, their format, the sense key, the ASC and the ASCQ;
##   * the requested transfer length;
##   * the reported residual;
##   * the number of bytes that are actually available.
##
## An `ioctl` that returns zero says that the request reached the device
## driver. It says nothing about the device: a CHECK CONDITION is a
## successful `ioctl` and a failed command, and a residual that does not
## agree with the transfer length is a broken response rather than a short
## one.
##
## ## What the module refuses to conclude
##
## The sense classification is **not** a capability verdict. A generic
## ILLEGAL REQUEST, a UNIT ATTENTION, a NOT READY, a timeout or a transport
## failure is never treated as proof that a page is unsupported: only a
## command-specific sense is evidence about the command itself, and that
## evidence still belongs to the caller, which records it as evidence.
##
## The module owns no descriptor. It is given one that the identity-bound
## handle already opened read-only, and it never opens, reopens or upgrades
## a path.

import std/posix

from ironkeeper/storage/scsicdb import BuiltCommand, accepted, cdbBytes,
  commandLength, transferLength, deadlineMs

const
  ScsiStatusGood* = 0x00
    ## The GOOD SCSI status.
  HostStatusOk* = 0x00
    ## The host status of a completed transfer.
  HostStatusTimeOut* = 0x03
    ## The host status of a transfer that exceeded its deadline.
  DriverStatusOk* = 0x00
    ## The driver status of a transfer without a driver-level condition.
  DriverStatusSense* = 0x08
    ## The driver status that reports that sense data is present.
  MaxSenseLength* = 252
    ## The sense buffer of one diagnostic command.

type
  ScsiOutcome* = enum
    ## The single classification the transport is allowed to make.
    sooCompleted
      ## The device answered with the GOOD status and no sense data.
    sooDeviceRejected
      ## The device answered with a non-GOOD status or with sense data.
    sooTransportFailed
      ## The transfer did not reach the device, or its result is unusable.
    sooTimedOut
      ## The command exceeded its deadline.
    sooPermissionDenied
      ## The descriptor did not permit the command.
    sooUnavailable
      ## This build or platform has no SG_IO transport.
    sooCommandRefused
      ## The command representation was refused at the execution boundary.
      ## No buffer was allocated and no ioctl was invoked.

  SenseFormat* = enum
    ## The format of the sense data.
    sfAbsent
    sfFixed
      ## The fixed format (response codes 0x70 and 0x71).
    sfDescriptor
      ## The descriptor format (response codes 0x72 and 0x73).
    sfUnrecognised

  SenseData* = object
    ## Decoded sense data, with the raw bytes preserved.
    format*: SenseFormat
    responseCode*: int
    senseKey*: int
      ## `-1` when the response carries no sense key.
    asc*: int
      ## `-1` when the response does not carry one, or when the device
      ## declared fewer additional sense bytes than the code occupies.
    ascq*: int
    deferred*: bool
      ## True for the deferred response codes `0x71` and `0x73`: the sense
      ## describes a condition of an earlier command, not of this one.
    additionalSenseLength*: int
      ## The additional sense length the response declared, or `-1`.
    raw*: seq[byte]

  SenseClass* = enum
    ## What a sense says about the **command**, not about the firmware.
    ##
    ## The classes keep apart conditions that a caller must not merge. An
    ## invalid operation code is evidence about the command itself. An
    ## invalid field in the command is **ambiguous**, because the field may
    ## be one this implementation set, so it never establishes that a page
    ## is unsupported. A command-sequence error, an invalid message and a
    ## transient device state are each their own condition, and a transport
    ## failure is a transport outcome rather than a sense class.
    sclNone
    sclInvalidCommand
      ## ILLEGAL REQUEST with ASC 0x20: the operation code is invalid.
    sclInvalidField
      ## ILLEGAL REQUEST with ASC 0x24 or 0x26: a field of the command or
      ## of its parameter list is invalid. Ambiguous by construction.
    sclSequenceError
      ## ILLEGAL REQUEST with ASC 0x2c: the commands arrived in the wrong
      ## order.
    sclInvalidMessage
      ## ILLEGAL REQUEST with ASC 0x49: the message the transport carried
      ## was invalid.
    sclCommandSpecific
      ## Another ILLEGAL REQUEST additional sense code that names the
      ## command or one of its fields.
    sclGeneric
      ## ILLEGAL REQUEST without an additional sense code this module
      ## understands.
    sclUnitAttention
      ## A transient state change of the device.
    sclNotReady
      ## The device is not ready; its state may change.
    sclMediumError
    sclAborted
    sclOther

  ScsiResponse* = object
    ## The complete result of one diagnostic command.
    outcome*: ScsiOutcome
    command*: string
    ioctlOk*: bool
    ioctlErrno*: int
    scsiStatus*: int
    hostStatus*: int
    driverStatus*: int
    residual*: int
      ## The residual as the driver reported it, which may be negative.
    requestedLength*: int
    availableLength*: int
      ## The bytes that are actually available, or `-1` when the residual
      ## does not allow the number to be established.
    data*: seq[byte]
    sense*: SenseData
    detail*: string

proc outcomeName*(o: ScsiOutcome): string =
  ## The stable wire name of a transport outcome.
  case o
  of sooCompleted: "completed"
  of sooDeviceRejected: "device_rejected"
  of sooTransportFailed: "transport_failed"
  of sooTimedOut: "timed_out"
  of sooPermissionDenied: "permission_denied"
  of sooUnavailable: "transport_unavailable"
  of sooCommandRefused: "command_refused"

proc senseClassName*(c: SenseClass): string =
  ## The stable wire name of a sense class.
  case c
  of sclNone: "none"
  of sclInvalidCommand: "invalid_command"
  of sclInvalidField: "invalid_field"
  of sclSequenceError: "sequence_error"
  of sclInvalidMessage: "invalid_message"
  of sclCommandSpecific: "command_specific"
  of sclGeneric: "generic"
  of sclUnitAttention: "unit_attention"
  of sclNotReady: "not_ready"
  of sclMediumError: "medium_error"
  of sclAborted: "aborted"
  of sclOther: "other"

proc interpretSense*(raw: seq[byte]): SenseData =
  ## Decode fixed-format and descriptor-format sense data.
  ##
  ## The response code is the low seven bits of byte 0 in both formats: bit
  ## 7 is reserved and does not change which format the response is. The
  ## fixed format carries the sense key in byte 2 and the additional sense
  ## code after the eight informational bytes; the descriptor format
  ## carries the sense key in byte 1 and the additional sense code and
  ## qualifier in bytes 2 and 3.
  ##
  ## The additional sense length the device declared is respected: a
  ## response that declares fewer bytes than carry the additional sense
  ## code leaves the code unobserved rather than reading padding. A
  ## response that is too short for a field leaves that field at `-1`, and
  ## the raw bytes are always preserved, so a decoder that disagrees with
  ## this one can be written later from the same evidence.
  result.raw = raw
  result.senseKey = -1
  result.asc = -1
  result.ascq = -1
  result.additionalSenseLength = -1
  if raw.len == 0:
    result.format = sfAbsent
    return
  result.responseCode = int(raw[0] and 0x7f)
  result.deferred = (result.responseCode and 0x01) == 0x01
  case result.responseCode
  of 0x70, 0x71:
    result.format = sfFixed
    if raw.len >= 3:
      result.senseKey = int(raw[2] and 0x0f)
    if raw.len < 8:
      # The response is shorter than the fixed header, so it declares no
      # additional sense length at all.
      return
    result.additionalSenseLength = int(raw[7])
    # The additional sense code and qualifier follow the eight
    # informational bytes, and are present only when the device declared
    # enough additional sense bytes to carry them.
    if result.additionalSenseLength >= 5 and raw.len >= 13:
      result.asc = int(raw[12])
    if result.additionalSenseLength >= 6 and raw.len >= 14:
      result.ascq = int(raw[13])
  of 0x72, 0x73:
    result.format = sfDescriptor
    if raw.len >= 2:
      result.senseKey = int(raw[1] and 0x0f)
    if raw.len >= 4:
      result.asc = int(raw[2])
      result.ascq = int(raw[3])
    if raw.len >= 7:
      result.additionalSenseLength = int(raw[6])
  else:
    result.format = sfUnrecognised

proc classifySense*(sense: SenseData): SenseClass =
  ## Classify a sense as evidence about the command.
  ##
  ## The ILLEGAL REQUEST additional sense codes are separated instead of
  ## collapsed: an invalid operation code is evidence about the command,
  ## while an invalid field in the command is ambiguous and therefore never
  ## proof that a page is unsupported. Everything that is not an ILLEGAL
  ## REQUEST is a condition of the device, the transport or the medium.
  if sense.format == sfAbsent:
    return sclNone
  case sense.senseKey
  of 0x00:
    sclNone
  of 0x05:
    case sense.asc
    of 0x20: sclInvalidCommand
    of 0x24, 0x26: sclInvalidField
    of 0x2c: sclSequenceError
    of 0x49: sclInvalidMessage
    of 0x2b, 0x10, 0x12, 0x14: sclCommandSpecific
    else: sclGeneric
  of 0x02: sclNotReady
  of 0x03: sclMediumError
  of 0x06: sclUnitAttention
  of 0x0b: sclAborted
  else: sclOther

proc refusesCommand*(sense: SenseData): bool =
  ## True only when the sense is an unambiguous refusal of the command
  ## itself.
  ##
  ## This is the only sense evidence that may establish an unsupported
  ## capability, and it is deliberately narrow:
  ##
  ##   * the sense key is ILLEGAL REQUEST;
  ##   * the additional sense code says that the **operation code** is
  ##     invalid (`0x20`), which is a statement about the command the
  ##     device received;
  ##   * the response is current, not deferred: a deferred sense describes
  ##     an earlier command.
  ##
  ## An invalid field (`0x24`, `0x26`) is excluded on purpose: it can name
  ## a field this implementation set wrongly, so it does not establish that
  ## the page is unsupported.
  sense.format != sfAbsent and sense.senseKey == 0x05 and
    sense.asc == 0x20 and not sense.deferred


proc residualValid*(response: ScsiResponse): bool =
  ## True when the residual is a number the transfer can carry.
  ##
  ## A negative residual, a residual larger than the transfer and an
  ## available length that does not agree with the residual are all unusable:
  ## they never become an observation of fewer bytes.
  response.residual >= 0 and response.residual <= response.requestedLength

proc succeeded*(response: ScsiResponse): bool =
  ## True when the command completed and its response is usable.
  response.outcome == sooCompleted and response.ioctlOk and
    response.scsiStatus == ScsiStatusGood and
    response.hostStatus == HostStatusOk and
    response.driverStatus == DriverStatusOk and
    residualValid(response) and
    response.availableLength == response.requestedLength - response.residual

when defined(linux):
  {.emit: """
  #include <scsi/sg.h>
  #include <sys/ioctl.h>
  #include <string.h>
  #include <errno.h>

  /* One data-in SG_IO request. The shim reports every field of the result
   * separately, so that the caller - not the shim - decides what the
   * combination means. On an ioctl failure nothing else is reported. */
  static int irk_sg_io(int fd, const unsigned char *cdb,
                       unsigned int cdb_len, unsigned char *buf,
                       unsigned int buf_len, unsigned char *sense,
                       unsigned int sense_len, unsigned int timeout_ms,
                       int *scsi_status, int *host_status, int *driver_status,
                       int *residual, unsigned int *sense_written) {
    sg_io_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.interface_id = 'S';
    hdr.dxfer_direction = SG_DXFER_FROM_DEV;
    hdr.cmd_len = (unsigned char)cdb_len;
    hdr.cmdp = (unsigned char *)cdb;
    hdr.mx_sb_len = (unsigned char)(sense_len > 255u ? 255u : sense_len);
    hdr.sbp = sense;
    hdr.dxfer_len = buf_len;
    hdr.dxferp = buf;
    hdr.timeout = timeout_ms;
    hdr.flags = 0;
    if (ioctl(fd, SG_IO, &hdr) != 0) {
      *scsi_status = 0;
      *host_status = 0;
      *driver_status = 0;
      *residual = 0;
      *sense_written = 0u;
      return errno;
    }
    *scsi_status = (int)hdr.status;
    *host_status = (int)hdr.host_status;
    *driver_status = (int)hdr.driver_status;
    *residual = hdr.resid;
    *sense_written = (unsigned int)hdr.sb_len_wr;
    return 0;
  }
  """.}

  proc irkSgIo(fd: cint, cdb: ptr byte, cdbLen: cuint, buf: ptr byte,
               bufLen: cuint, sense: ptr byte, senseLen: cuint,
               timeoutMs: cuint, scsiStatus: ptr cint, hostStatus: ptr cint,
               driverStatus: ptr cint, residual: ptr cint,
               senseWritten: ptr cuint): cint {.importc: "irk_sg_io",
                                               nodecl.}

proc classifyOutcome(ioctlOk: bool, code: int, scsiStatus, hostStatus,
                     driverStatus: int, sense: SenseData): ScsiOutcome =
  ## The single classification of one transport result.
  ##
  ## The order matters: a refused descriptor is not a transport failure, a
  ## host timeout is not a device rejection, and a CHECK CONDITION is not a
  ## failed `ioctl`.
  if not ioctlOk:
    if code == int(EACCES) or code == int(EPERM):
      return sooPermissionDenied
    if code == int(ETIMEDOUT):
      return sooTimedOut
    return sooTransportFailed
  if hostStatus == HostStatusTimeOut:
    return sooTimedOut
  if hostStatus != HostStatusOk:
    return sooTransportFailed
  if driverStatus != DriverStatusOk and driverStatus != DriverStatusSense:
    return sooTransportFailed
  if scsiStatus != ScsiStatusGood:
    return sooDeviceRejected
  if sense.format != sfAbsent:
    return sooDeviceRejected
  sooCompleted

proc resolveTransfer*(ioctlOk: bool, outcome: ScsiOutcome, requested,
                      residual: int): tuple[available: int, keep: bool] =
  ## The transfer length a response actually established, and whether its
  ## bytes may be preserved as received data.
  ##
  ## An ioctl that failed, a timeout and a transport failure establish **no**
  ## length at all: `available` is `-1` and the bytes are not preserved. That
  ## is what keeps a zero-filled buffer from being reported as a response the
  ## device never sent, and it is also why a timeout is not evidence that the
  ## kernel terminated the command.
  ##
  ## Only a completed or device-rejected transfer with a usable residual
  ## carries a length, and the length is the one the residual establishes.
  if not ioctlOk:
    return (-1, false)
  if outcome in {sooTimedOut, sooTransportFailed, sooUnavailable,
                 sooPermissionDenied, sooCommandRefused}:
    return (-1, false)
  if residual < 0 or residual > requested:
    return (-1, false)
  (requested - residual, true)

proc execute*(fd: cint, built: BuiltCommand, commandText: string): ScsiResponse =
  ## Execute one validated command over an already authorised descriptor.
  ##
  ## The command representation is re-validated at this boundary **before**
  ## any buffer is allocated and before the ioctl is invoked. A command that
  ## is not one the diagnostic vocabulary can have produced is refused with
  ## `sooCommandRefused`, and the kernel transport is never asked about it.
  ##
  ## The descriptor is never opened here. On a platform without SG_IO the
  ## result is `sooUnavailable`, which is a limitation of the build and not
  ## an observation about the device.
  result.command = commandText
  result.requestedLength = built.transferLength
  result.availableLength = -1
  result.residual = 0
  let refusal = accepted(built)
  if refusal.len > 0:
    result.outcome = sooCommandRefused
    result.detail = refusal
    return
  when defined(linux):
    var command = built.cdbBytes
    var buffer = newSeq[byte](built.transferLength)
    var senseBuffer = newSeq[byte](MaxSenseLength)
    var scsiStatus: cint = 0
    var hostStatus: cint = 0
    var driverStatus: cint = 0
    var residual: cint = 0
    var senseWritten: cuint = 0
    let err = irkSgIo(fd, addr command[0], cuint(built.commandLength),
                      addr buffer[0], cuint(built.transferLength),
                      addr senseBuffer[0], cuint(MaxSenseLength),
                      cuint(built.deadlineMs), addr scsiStatus,
                      addr hostStatus, addr driverStatus, addr residual,
                      addr senseWritten)
    result.ioctlOk = err == 0
    result.ioctlErrno = int(err)
    result.scsiStatus = int(scsiStatus)
    result.hostStatus = int(hostStatus)
    result.driverStatus = int(driverStatus)
    result.residual = int(residual)
    var senseLength = int(senseWritten)
    if senseLength < 0:
      senseLength = 0
    if senseLength > MaxSenseLength:
      senseLength = MaxSenseLength
    senseBuffer.setLen(senseLength)
    result.sense = interpretSense(senseBuffer)
    result.outcome = classifyOutcome(result.ioctlOk, result.ioctlErrno,
                                     result.scsiStatus, result.hostStatus,
                                     result.driverStatus, result.sense)
    let resolved = resolveTransfer(result.ioctlOk, result.outcome,
                                   result.requestedLength, result.residual)
    if not resolved.keep:
      buffer.setLen(0)
      result.availableLength = -1
      if not result.ioctlOk:
        result.detail = "the ioctl failed with errno " & $result.ioctlErrno
      elif result.outcome in {sooTimedOut, sooTransportFailed}:
        result.detail = "the transfer is unresolved: host status " &
          $result.hostStatus & ", driver status " & $result.driverStatus
      else:
        result.detail = "the residual of the transfer is not usable"
      result.data = buffer
      return
    result.availableLength = resolved.available
    buffer.setLen(result.availableLength)
    result.data = buffer
  else:
    result.outcome = sooUnavailable
    result.detail = "this build has no SG_IO transport"



