## The single owner of the resources of an unresolved library worker.
##
## ## Why this is a module and not a flag
##
## A capability may be revoked while a libblkid worker is still inside the
## library reading the medium through the capability's descriptor. Closing the
## descriptor then would pull the medium out from under an I/O that is in
## flight, and releasing the admission reservation would admit a conflicting
## operation against a live reader. The resources therefore have to survive the
## capability.
##
## An earlier revision recorded that fact as a boolean on the capability
## (`custodyRetained`). A boolean describes custody; it does not **hold** it.
## The descriptor and the reservation stayed owned by a capability object that
## was already revoked, nothing observed the worker's completion, and nothing
## released them - a leak with a note attached.
##
## This module is the owner. When a capability is revoked with an unresolved
## worker, the handle, the reservation, the worker token and the device
## identity are **moved** into a custody record: the capability gives them up
## (its fields are cleared) and this module holds them. Releasing them requires
## observing the worker's terminal completion first, so no release can happen
## while I/O is in flight. The release is exactly once.
##
## ## What it is not
##
## It does not start workers, probe media or take reservations. It observes
## completion through the libblkid boundary and releases what it owns. The
## hardware adapter observes; this owner holds and releases.

import std/posix

import ironkeeper/storage/safety/blkidapi as blkid
import ironkeeper/storage/safety/admissionlock as admissionlock
from ironkeeper/storage/safety/devicehandle import DeviceHandle, close, isOpen

type
  CustodyIdentity* = object
    ## The device identity the retired capability was bound to. It is carried
    ## with the resources so that a release can be reported against the device
    ## it belonged to, and so that a conflicting operation can be told which
    ## subject is still being read.
    subject*: string
      ## The canonical device number the capability was granted for.
    registration*: string
      ## The registration identity the capability was verified against.
    wholeDiskKey*: string
      ## The canonical whole-disk number the reservation binds.

  CustodyRecord* = ref CustodyRecordState
    ## One owned set of resources belonging to one unresolved worker.

  CustodyRecordState = object
    jobToken*: uint64
      ## The library worker that still reads the descriptor.
    handle*: DeviceHandle
      ## The descriptor, owned here and nowhere else.
    reservation*: admissionlock.AdmissionLock
      ## The admission reservation, owned here and nowhere else.
    identity*: CustodyIdentity
    released*: bool
      ## True once this record's resources were released.

var heldCustody: seq[CustodyRecord] = @[]
  ## Every set of resources this process holds on behalf of an unresolved
  ## worker. The process is the custodian, and this list is what it owns.

proc retainCustody*(handle: DeviceHandle,
                    reservation: admissionlock.AdmissionLock,
                    identity: CustodyIdentity,
                    jobToken: uint64): CustodyRecord =
  ## Take **actual ownership** of the resources of one unresolved worker.
  ##
  ## The caller gives up its own references after this returns - the capability
  ## that transfers them clears its `handle` and `reservation` fields - so that
  ## one owner holds them and never two. The record is what the release path
  ## acts on, and it is the only way to release them.
  ##
  ## A transfer with no worker token or no descriptor is refused: custody is
  ## custody of a live worker reading a live descriptor, and a record that
  ## names neither would be bookkeeping about nothing.
  result = nil
  if jobToken == 0'u64 or handle == nil or not isOpen(handle):
    return
  let record = CustodyRecord(jobToken: jobToken, handle: handle,
                             reservation: reservation, identity: identity,
                             released: false)
  heldCustody.add record
  result = record

proc custodyCount*(): int =
  ## How many unresolved workers this process holds resources for.
  heldCustody.len

proc custodyRecords*(): seq[CustodyRecord] =
  ## The records this process owns, oldest first.
  heldCustody

proc custodyHoldsSubject*(subject: string): bool =
  ## Whether a descriptor for this subject is still being read by a worker
  ## whose resources this process holds.
  for record in heldCustody:
    if record.identity.subject == subject:
      return true
  false

proc releaseRecord(record: CustodyRecord): bool =
  ## Release one record's resources exactly once.
  ##
  ## The descriptor and the reservation are released **together**: a release
  ## that closed the descriptor but kept the reservation would leave the medium
  ## admitted and unread, and one that dropped the reservation but kept the
  ## descriptor would leave a descriptor nobody owns.
  if record == nil or record.released:
    return false
  record.released = true
  close(record.handle)
  if record.reservation != nil:
    discard admissionlock.releaseAdmissionLock(record.reservation)
    record.reservation = nil
  true

proc reclaimCustody*(jobToken: uint64): bool =
  ## Release the resources of one worker **only after** its terminal
  ## completion is observed.
  ##
  ## A token identifies a worker; it does not establish that the worker is
  ## done. Completion is observed through the boundary that started it, and a
  ## worker that is still running keeps its descriptor and its reservation.
  ## The ownership is then dropped from this module, so a second reclamation
  ## of the same token is refused rather than released twice.
  for index, record in heldCustody:
    if record.jobToken != jobToken:
      continue
    if not blkid.unresolvedWorkerFinished(record.jobToken):
      return false
    discard releaseRecord(record)
    heldCustody.delete(index)
    return true
  false

proc reclaimCompletedCustody*(): int =
  ## Release every record whose worker has reached terminal completion.
  ##
  ## This is the observation of eventual completion: nothing is released on
  ## the strength of elapsed time or of a caller's belief, only on the
  ## boundary's own completion observation.
  var released = 0
  var index = 0
  while index < heldCustody.len:
    let record = heldCustody[index]
    if blkid.unresolvedWorkerFinished(record.jobToken):
      discard releaseRecord(record)
      heldCustody.delete(index)
      inc released
      continue
    inc index
  released
