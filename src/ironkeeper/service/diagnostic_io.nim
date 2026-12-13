##!-- The guarded transport of one diagnostic operation.
##
## `diagnostic_guard` decides whether the next command may be issued; this
## module makes that decision binding. Every command of the operation reaches
## the device through the transport returned here, and a command the guard
## refuses never reaches the inner transport at all - not as an error, not as
## a retry, and not as a zero-filled response that a decoder could mistake for
## an observation.
##
## The refusal is expressed as a transport outcome, because that is where the
## fact belongs: the command was not executed. The decoder then reports an
## observation it did not make, which is exactly what the completeness rules
## of the report are built to detect.

import ironkeeper/storage/scsicdb
import ironkeeper/storage/scsicapability
import ironkeeper/storage/scsitransport

import ironkeeper/service/diagnostic_guard

proc refusedResponse*(built: BuiltCommand, detail: string): ScsiResponse =
  ## The response of a command that was not issued.
  ##
  ## `availableLength` is -1 rather than 0: the number of bytes available is
  ## unknown because nothing was asked, and a zero would be a fabricated
  ## answer to a question nobody put to the device.
  result.outcome = sooCommandRefused
  result.command = detail
  result.ioctlOk = false
  result.ioctlErrno = 0
  result.scsiStatus = 0
  result.hostStatus = 0
  result.driverStatus = 0
  result.residual = 0
  result.requestedLength = built.transferLength
  result.availableLength = -1
  result.data = newSeq[byte](0)
  result.detail = detail

proc guardedTransport*(inner: DiagnosticTransport,
                       guard: OperationGuard): DiagnosticTransport =
  ## The transport of an operation whose every command is re-authorised.
  ##
  ## The guard is consulted with the exact command text, so the receipt names
  ## the command that was not issued rather than a friendly label that could
  ## drift from it.
  result = proc (built: BuiltCommand, commandText: string): ScsiResponse
      {.closure, gcsafe.} =
    if not mayAsk(guard, commandText):
      return refusedResponse(built, guard.reason)
    result = inner(built, commandText)
