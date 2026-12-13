##!-- The executor vocabulary of the service worker.
##
## Admission and execution are two different questions. The policy module
## answers the first: is this name an operation the service admits at all.
## This module answers the second: has *this build* an executor for it. A
## name that is admitted but has no executor must be refused before the
## worker opens a descriptor, because an operation that has no executor
## would otherwise be executed by whatever code happens to be next in the
## dispatch - which is how a diagnostic job became a surface read.
##
## The vocabulary is closed in both directions: unknown names are refused
## here for the same reason they are refused at admission, and the set of
## executable operations is a constant of the build, not a property of the
## job record.

import ironkeeper/storage/safety/policy

type
  ExecutorSelection* = object
    ## The executor one recorded operation name selects.
    ##
    ## `reason` is empty exactly when `ok` is true; a refusal always says
    ## which of the two questions failed, so the receipt explains itself.
    ok*: bool
    operation*: OperationType
    mediaQualification*: bool
    reason*: string

const
  ## The operations this build can execute. `sas_diagnostics` is present only
  ## because the authorised executor exists: it asks the closed question plan
  ## under the incumbent admission authority and never reaches the surface
  ## reader. An operation without an executor is not advertised here, because a
  ## name that is admitted but cannot be executed must be refused before a
  ## descriptor is opened rather than executed by whatever code is next.
  executableOperations* = [opSurfaceRead, opMediaQualification, opSasDiagnostics]

proc selectExecutor*(name: string): ExecutorSelection =
  ## The executor of one recorded operation name, from a closed table.
  result.operation = opSurfaceRead
  let admitted = parseOperation(name)
  if not admitted.ok:
    result.ok = false
    result.reason = "the operation " & name &
      " is not in the closed operation vocabulary"
    return
  result.operation = admitted.operation
  if admitted.operation notin executableOperations:
    result.ok = false
    result.reason = "the operation " & operationName(admitted.operation) &
      " has no executor in this build"
    return
  result.ok = true
  result.mediaQualification = admitted.operation == opMediaQualification
