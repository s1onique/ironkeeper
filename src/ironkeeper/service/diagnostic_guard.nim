##!-- The per-command guard of one diagnostic operation.
##
## A diagnostic operation is a short conversation with a device, and every
## sentence of it is a physical act. The authority that permitted the
## operation can be withdrawn between two sentences, the operator can cancel
## it, and the maintenance window can run out while the device is answering.
## This module owns the decision "may the next question be asked", so that the
## executor asks it before every single command instead of once at the start.
##
## It asks nothing itself and it owns no descriptor: the caller supplies three
## observations - the current authority verdict, the current cancellation
## request and the time left in the window - and this module turns them into
## one answer with one reason. Keeping the three observations separate is the
## point: "the window ran out" and "the operator cancelled" are different
## facts, and a receipt that conflates them cannot be audited.

type
  GuardStop* = enum
    ## Why the operation may not ask another question, or `gsAuthorised` when
    ## it may.
    gsAuthorised
      ## The question may be asked.
    gsAuthorityWithdrawn
      ## The applicable authority no longer permits the operation.
    gsCancelled
      ## A cancellation was observed before the question was asked.
    gsWindowExhausted
      ## The remaining maintenance window cannot cover the question.
    gsComplete
      ## Every question of the plan was asked. Not a failure.

  OperationGuard* = ref object
    ## The live state of one guarded operation.
    ##
    ## `revalidate` returns the empty string while the operation is still
    ## authorised and the reason it is not otherwise. `cancelled` reports
    ## whether a cancellation has been observed. `remainingMs` reports the
    ## time left in the maintenance window.
    revalidate*: proc (): string {.closure, gcsafe.}
    cancelled*: proc (): bool {.closure, gcsafe.}
    remainingMs*: proc (): int {.closure, gcsafe.}
    questionTimeoutMs*: int
      ## The deadline of one command, which the window must cover in full.
    asked*: int
      ## How many questions were permitted, and therefore issued.
    stop*: GuardStop
    reason*: string
      ## The human-readable reason of the last stop. Empty while authorised.

const
  ## The margin a window must retain beyond the command deadline. A command
  ## that is issued with less than this left would be reported as a timeout
  ## while the operation is being cancelled, and the two are not the same
  ## fact.
  WindowMarginMs* = 2000

proc newOperationGuard*(revalidate: proc (): string {.closure, gcsafe.},
                        cancelled: proc (): bool {.closure, gcsafe.},
                        remainingMs: proc (): int {.closure, gcsafe.},
                        questionTimeoutMs: int): OperationGuard =
  ## A guard for one operation. The closures are the caller's observations;
  ## the guard only orders and reports them.
  result = OperationGuard(revalidate: revalidate, cancelled: cancelled,
                          remainingMs: remainingMs,
                          questionTimeoutMs: questionTimeoutMs,
                          asked: 0, stop: gsAuthorised, reason: "")

proc mayAsk*(guard: OperationGuard, question: string): bool =
  ## Whether the named question may be asked now.
  ##
  ## The order is deliberate. A withdrawn authority is checked first, because
  ## an unauthorised command is not made acceptable by a cancellation or by a
  ## window. A cancellation is checked before the window, because a cancelled
  ## operation that happens to have time left must still stop. Only then does
  ## the window matter.
  result = false
  # A stop is final. An operation whose authority was withdrawn, that was
  # cancelled or whose window ran out does not resume because a later
  # observation happens to look acceptable: the executor asks each question
  # through this call, and a latched stop is what makes "it stopped at the
  # third question" a fact rather than whichever question was asked last.
  if guard.stop notin {gsAuthorised}:
    return false
  guard.stop = gsAuthorised
  guard.reason = ""

  let authority = guard.revalidate()
  if authority.len > 0:
    guard.stop = gsAuthorityWithdrawn
    guard.reason = authority
    return

  if guard.cancelled():
    guard.stop = gsCancelled
    guard.reason = "the operation was cancelled before " & question &
      " was asked"
    return

  let left = guard.remainingMs()
  if left < guard.questionTimeoutMs + WindowMarginMs:
    guard.stop = gsWindowExhausted
    guard.reason = "the remaining maintenance window of " & $left &
      " ms cannot cover " & question & " with its deadline of " &
      $guard.questionTimeoutMs & " ms and the " & $WindowMarginMs &
      " ms margin"
    return

  guard.asked += 1
  result = true

proc finished*(guard: OperationGuard) =
  ## Record that the plan was asked in full.
  guard.stop = gsComplete
  guard.reason = ""

proc stopped*(guard: OperationGuard): bool =
  ## True when the operation ended without asking everything it planned.
  result = guard.stop notin {gsAuthorised, gsComplete}
