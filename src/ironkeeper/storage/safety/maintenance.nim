## The maintenance authority over one device.
##
## A maintenance window is an **operator declaration of intent**: it says
## that the operator intends the device to be worked on. It does not, and
## cannot, establish that competing consumers are excluded - a file outside
## the device changes nothing about a process that already holds it. The only
## exclusion this build establishes is the kernel's exclusive claim on the
## descriptor the guard opens, so a document that relies on anything else
## declares an intent and intrusive execution stays unavailable.
##
## The authority is **observed**, never asserted:
##
##   * the declaration is read through the strict reader and validated
##     against its whole contract - schema version, canonical subject,
##     registration identity, covered operations, policy version, the three
##     instants, the exclusion mechanism, the operator and the reason;
##   * the subject is named by its **canonical device number**, because a
##     kernel name is a label the kernel reuses and a window written against
##     a name can outlive the device it was written for;
##   * the instant is read from the clock **at the authority boundary** by
##     this module. A window checked against an instant the caller supplies
##     can be made true by supplying a convenient instant, so the caller
##     supplies none;
##   * timestamps are parsed as instants and compared as instants. A lexical
##     comparison of two differently written RFC 3339 strings is not a
##     comparison of times, and a text such as `2026-01-01T08:99:00Z` is not
##     an instant at all.
##
## Every failure is closed: an absent document, a malformed document, an
## expired window, an unknown schema version or a document naming a different
## subject leaves the guard unavailable. Absence of evidence is never evidence
## of permission.

import std/[os, strutils, sequtils, json, times]

from ironkeeper/json/strictjson import parseStrict
from ironkeeper/storage/safety/policy import OperationIntent, OperationType,
  operationName, parseOperation
from ironkeeper/storage/safety/scope import isCanonicalDeviceNumber

const MaintenanceScopeSchemaVersion* = "2"
  ## The schema version of the maintenance-scope document this build reads.
const maintenanceScopeRelativePath* = "etc/ironkeeper/maintenance-scope.json"
  ## The path of the scope document, relative to the scope root.
const honouredExclusionMechanism* = "kernel-exclusive-claim"
  ## The only exclusion mechanism this build establishes.
  ##
  ## It is the kernel's exclusive claim on the opened descriptor: while the
  ## descriptor is held, another consumer cannot open the same device. The
  ## maintenance document may only **name** a mechanism; naming one does not
  ## establish it. A document that relies on a mechanism this build does not
  ## implement - stopping a service, for example - declares an intent, not an
  ## exclusion, and intrusive execution stays unavailable.
const rfc3339Format = "yyyy-MM-dd'T'HH:mm:ss'Z'"
  ## The only timestamp format a scope document may use. A format that
  ## accepts an offset or a missing second would make the comparison of two
  ## windows depend on how the text happened to be written.

type
  MaintenanceScope* = object
    ## The operator's **declaration of maintenance intent** over one device.
    ##
    ## The declaration names the subject it covers by the only identity that
    ## cannot be reassigned while a device is present - the canonical device
    ## number - together with the registration identity recorded for that
    ## subject, the operations the window covers and the policy version it
    ## is issued under. A pattern, a glob or a path is not a subject: two
    ## paths can name the same device at different moments, and a window
    ## written against a path can therefore outlive the device it was
    ## written for.
    schemaVersion*: string
    subjectKey*: string
      ## The canonical device number, `major:minor`.
    registration*: string
      ## The registration identity of the subject.
    operations*: seq[OperationType]
      ## The operation classes the window covers.
    policyVersion*: string
      ## The policy version the window is issued under.
    issuedAt*: string
      ## When the declaration was issued.
    startsAt*: string
      ## When the declared window starts.
    expiresAt*: string
      ## When the declared window ends.
    exclusionMechanism*: string
      ## The mechanism by which competing consumers are said to be excluded.
      ## The document only **names** it; this build establishes an exclusion
      ## only through the kernel's exclusive claim on the descriptor, so the
      ## guard checks that the named mechanism is one it can actually
      ## honour.
    operator*: string
      ## Who issued the declaration.
    reason*: string
      ## Why the maintenance is taking place.

  MaintenanceSource* = object
    ## Where the maintenance declaration of the host is observed from.
    ##
    ## The source names only **where** the declaration is read from. It names
    ## no instant: the instant of the authority boundary is read from the
    ## clock of the process that will acquire the device, at the moment the
    ## authority is evaluated. A window checked against an instant somebody
    ## supplied can be made true by supplying a convenient instant, so no
    ## caller - and no qualification harness - supplies one.
    root*: string
      ## The root of the host's filesystem tree.

type
  MaintenanceObservation* = object
    ## The instant at which the authority boundary was evaluated.
    ##
    ## The instant is read by the observation, from the clock it was handed -
    ## the system clock in production, the qualification clock behind a seam -
    ## and never written by the code that asks the question. The authority is
    ## evaluated against this instant.
    observedAt*: times.Time
      ## The instant the authority was evaluated at.
    timestamp*: string
      ## The RFC 3339 rendering of that instant, for publication.
    failure*: string
      ## Why no instant is available. Empty when the clock answered.


proc parseInstant*(text: string): tuple[ok: bool, at: times.Time, failure: string] =
  ## Parse one RFC 3339 UTC instant strictly.
  ##
  ## Timestamps are compared as instants, never as text. A lexical comparison
  ## of two RFC 3339 strings is only correct when both are written in the
  ## same way, and nothing in a JSON document guarantees that: an offset, a
  ## fractional second or a different case makes the comparison meaningless.
  if text.len == 0:
    return (false, fromUnix(0), "the timestamp is absent")
  if text.len < 20 or text.len > 32:
    return (false, fromUnix(0),
      "the timestamp " & text & " is not an RFC 3339 UTC instant")
  if text[10] != 'T' or text[^1] != 'Z':
    return (false, fromUnix(0),
      "the timestamp " & text & " is not an RFC 3339 UTC instant: it must use " &
        "'T' as the separator and 'Z' as the zone")
  for index in [4, 7]:
    if text[index] != '-':
      return (false, fromUnix(0),
        "the timestamp " & text & " is not a calendar date")
  for index in [13, 16]:
    if text[index] != ':':
      return (false, fromUnix(0),
        "the timestamp " & text & " is not a time of day")
  for index in 0 ..< text.len - 1:
    if index in [4, 7, 10, 13, 16]:
      continue
    if index == 19 and text[19] == '.':
      # The separator of a fractional second. Its digits are validated below;
      # the fraction itself is dropped, because the comparison of two windows
      # must not depend on how much precision was written.
      continue
    if text[index] < '0' or text[index] > '9':
      return (false, fromUnix(0),
        "the timestamp " & text & " contains a non-digit at position " &
          $index)
  if text.len != 20:
    # A fractional second is accepted only when every digit after the point
    # is a digit, and it is dropped: the window comparison of two
    # declarations must not depend on how much precision was written.
    let dot = text.find('.')
    if dot < 0:
      return (false, fromUnix(0),
        "the timestamp " & text & " has trailing content after the seconds")
    for index in (dot + 1) ..< (text.len - 1):
      if text[index] < '0' or text[index] > '9':
        return (false, fromUnix(0),
          "the fractional second of the timestamp " & text & " is not digits")
  # The numeric fields are range-checked before the calendar is consulted.
  # `std/times` answers an out-of-range field with a range defect rather than
  # with a failed parse, and an unfriendly defect that escapes the boundary
  # would be an operator-facing crash instead of a refusal. A minute of 99 is
  # not an instant, and it is refused here.
  let month = parseInt(text[5 .. 6])
  let day = parseInt(text[8 .. 9])
  let hour = parseInt(text[11 .. 12])
  let minute = parseInt(text[14 .. 15])
  let second = parseInt(text[17 .. 18])
  if month < 1 or month > 12:
    return (false, fromUnix(0),
      "the timestamp " & text & " names a month outside 01..12")
  if day < 1 or day > 31:
    return (false, fromUnix(0),
      "the timestamp " & text & " names a day outside 01..31")
  if hour > 23:
    return (false, fromUnix(0),
      "the timestamp " & text & " names an hour outside 00..23")
  if minute > 59:
    return (false, fromUnix(0),
      "the timestamp " & text & " names a minute outside 00..59")
  if second > 60:
    return (false, fromUnix(0),
      "the timestamp " & text & " names a second outside 00..60")
  try:
    # The zone is stated explicitly rather than left to the local timezone of
    # the process: a declaration that means 00:30 UTC must mean 00:30 UTC on
    # a host whose local time is anything else.
    let parsed = parse(text[0 .. 19], rfc3339Format, utc())
    (true, toTime(parsed), "")
  except CatchableError as error:
    (false, fromUnix(0),
      "the timestamp " & text & " is not a calendar instant: " & error.msg)


func scopePath*(source: MaintenanceSource): string =
  ## The path the declaration of maintenance intent is read from.
  if source.root.len == 0: "" else: source.root / maintenanceScopeRelativePath

const TestAuthorityRootEnv* = "IRONKEEPER_TEST_AUTHORITY_ROOT"
  ## Names an alternative filesystem root for the maintenance declaration.
  ##
  ## This is a **test-build-only** seam. In a production build the constant
  ## exists but the environment is never consulted: `scopeRoot` answers `"/"`
  ## and the declaration is read from
  ## `/etc/ironkeeper/maintenance-scope.json`, exactly as before.
  ##
  ## It exists because an operational witness must exercise the **real**
  ## parser, the real authority checks, the real expiry evaluation and the
  ## real worker revalidation, and every one of those reads the declaration
  ## from a root. A witness that cannot name its own root has only two options:
  ## rewrite the production document - which is prohibited and dangerous - or
  ## replace the authority check with a synthetic approval, which would prove
  ## nothing. Naming a root is the smallest seam that keeps the production
  ## behaviour intact and the witness honest.

proc scopeRoot*(): string =
  ## The filesystem root the maintenance declaration is observed from.
  ##
  ## Production: the host's own tree, `"/"`. Test-seam build: the root named by
  ## `IRONKEEPER_TEST_AUTHORITY_ROOT`, when one is named. The seam is compiled
  ## out of a production build entirely, so a production process has no way to
  ## be pointed at another authority document by its environment.
  when defined(ironkeeperTestSeams):
    let configured = getEnv(TestAuthorityRootEnv)
    if configured.len > 0:
      return configured
  "/"

func textField(node: JsonNode, key: string): tuple[present: bool, text: string] =
  ## One text field of a document, present or absent.
  if node.kind != JObject or not node.contains(key) or node[key].kind != JString:
    return (false, "")
  (true, node[key].getStr)

proc parseScopeDocument*(node: JsonNode): tuple[ok: bool, scope: MaintenanceScope,
                                                 failures: seq[string]] =
  ## Validate one maintenance declaration against its full contract.
  ##
  ## Structural validation and semantic validation are distinct: the strict
  ## reader has already rejected duplicate keys, trailing content, invalid
  ## UTF-8 and an oversized document. What is checked here is the contract:
  ## that every field the contract requires is stated and of the right kind,
  ## that the subject is named by a canonical device number, that the
  ## operations belong to the closed vocabulary, that the three instants are
  ## real instants in the right order, and that the exclusion the document
  ## relies on is a mechanism this build can honour. A malformed document
  ## yields no declaration at all: a partial document is never read as a
  ## window that happens to say nothing.
  var failures: seq[string] = @[]
  var scope = MaintenanceScope()
  if node.kind != JObject:
    return (false, scope,
      @["the maintenance scope document is not a JSON object"])
  let version = node.textField("schema_version")
  if not version.present:
    failures.add "the maintenance scope document states no schema_version"
  elif version.text != MaintenanceScopeSchemaVersion:
    failures.add "the maintenance scope document is of schema version " &
      version.text & ", which this build does not read; this build reads " &
      MaintenanceScopeSchemaVersion
  else:
    scope.schemaVersion = version.text
  let subject = node.textField("subject_key")
  if not subject.present or subject.text.len == 0:
    failures.add "the maintenance scope document names no subject"
  elif not isCanonicalDeviceNumber(subject.text):
    failures.add "the subject of the maintenance scope document is " &
      subject.text & ", which is not a canonical device number: a window is " &
      "issued over a device, not over a name the kernel reuses"
  else:
    scope.subjectKey = subject.text
  let registration = node.textField("registration")
  if not registration.present or registration.text.len == 0:
    failures.add "the maintenance scope document names no registration " &
      "identity, so it cannot be bound to the device it was issued for"
  else:
    scope.registration = registration.text
  if node.contains("operations") and node["operations"].kind == JArray:
    for item in node["operations"]:
      if item.kind != JString:
        failures.add "an entry of the operations of the maintenance scope " &
          "document is not text"
        continue
      let parsed = parseOperation(item.getStr)
      if not parsed.ok:
        failures.add "the maintenance scope document covers the operation " &
          item.getStr & ", which is not in the closed operation vocabulary"
      elif parsed.operation notin scope.operations:
        scope.operations.add parsed.operation
  else:
    failures.add "the maintenance scope document states no operations that " &
      "the window covers"
  let policy = node.textField("policy_version")
  if not policy.present or policy.text.len == 0:
    failures.add "the maintenance scope document states no policy version"
  else:
    scope.policyVersion = policy.text
  var instants: array[3, times.Time]
  var stated: array[3, string]
  var absent = 0
  let names = ["issued_at", "starts_at", "expires_at"]
  let instantsRead = [node.textField("issued_at"), node.textField("starts_at"),
                      node.textField("expires_at")]
  for index in 0 .. 2:
    let field = instantsRead[index]
    if not field.present or field.text.len == 0:
      failures.add "the maintenance scope document states no " & names[index]
      absent += 1
      continue
    let parsed = parseInstant(field.text)
    if not parsed.ok:
      failures.add "the " & names[index] & " of the maintenance scope document " &
        "is " & parsed.failure
      absent += 1
      continue
    instants[index] = parsed.at
    stated[index] = field.text
  if absent == 0:
    if instants[2] <= instants[1]:
      failures.add "the maintenance scope document ends at " & stated[2] &
        ", which is not after the window starts at " & stated[1]
    if instants[0] > instants[1]:
      failures.add "the maintenance scope document was issued at " & stated[0] &
        ", which is after the window it declares starts at " & stated[1]
    scope.issuedAt = stated[0]
    scope.startsAt = stated[1]
    scope.expiresAt = stated[2]
  let exclusion = node.textField("exclusion_mechanism")
  if not exclusion.present or exclusion.text.len == 0:
    failures.add "the maintenance scope document names no exclusion mechanism, " &
      "so the declaration says nothing about how competing consumers of the " &
      "device are kept away"
  else:
    scope.exclusionMechanism = exclusion.text.normalize
  let operator = node.textField("operator")
  if not operator.present or operator.text.len == 0:
    failures.add "the maintenance scope document names no operator, so no one " &
      "has taken responsibility for the window"
  else:
    scope.operator = operator.text
  let reason = node.textField("reason")
  if not reason.present or reason.text.len == 0:
    failures.add "the maintenance scope document states no reason for the " &
      "maintenance"
  else:
    scope.reason = reason.text
  if failures.len > 0:
    return (false, MaintenanceScope(), failures)
  (true, scope, @[])




proc parseScopeText*(text: string): tuple[ok: bool, scope: MaintenanceScope,
                                          failures: seq[string]] =
  ## Read and validate one maintenance declaration through the strict reader.
  ##
  ## Nothing that has not been validated is accepted: the text goes through
  ## the strict reader, and only the document it yields is checked against
  ## the contract above.
  let parsed = parseStrict(text)
  if not parsed.ok:
    return (false, MaintenanceScope(),
      @["the maintenance scope document was rejected by the strict reader: " &
        parsed.error.message])
  parseScopeDocument(parsed.node)

proc readClock(): times.Time =
  ## Read the instant of the authority boundary from the clock of the host.
  ##
  ## There is no other clock: the observation carries no instant, so the
  ## only instant a window can be evaluated against is the one read here.
  getTime()

proc observeMaintenance*(source: MaintenanceSource):
                         tuple[ok: bool, scope: MaintenanceScope,
                               observation: MaintenanceObservation,
                               failures: seq[string]] =
  ## Observe the maintenance authority at the authority boundary.
  ##
  ## The declaration and the instant are read here, together, by the same
  ## process that will acquire the device. The caller supplies neither: an
  ## authority the caller assembled is an authority the caller can extend.
  let now = readClock()
  result.observation = MaintenanceObservation(observedAt: now,
    timestamp: now.format(rfc3339Format), failure: "")
  let path = scopePath(source)
  if path.len == 0:
    result.failures.add "the maintenance authority was not observed: no scope " &
      "root was given, so no declaration of maintenance intent was read and " &
      "nothing is assumed about maintenance"
    return
  if not fileExists(path):
    result.failures.add "the maintenance authority was not observed: no " &
      "maintenance scope document was found at " & path & ", so no declared " &
      "maintenance intent covers any device"
    return
  var text = ""
  try:
    text = readFile(path)
  except CatchableError as error:
    result.failures.add "the maintenance scope document at " & path &
      " could not be read: " & error.msg & "; the absence of the declaration " &
      "is not read as permission"
    return
  let parsed = parseScopeText(text)
  if not parsed.ok:
    result.failures = parsed.failures
    return
  result.ok = true
  result.scope = parsed.scope

proc isCoordinated*(intent: OperationIntent, scope: MaintenanceScope,
                    observation: MaintenanceObservation, subject: string,
                    registration: string): tuple[ok: bool, reason: string] =
  ## Whether the maintenance authority covers this intent at this instant.
  ##
  ## Every element of the authority is matched against what the guard is
  ## actually about to do:
  ##
  ##   * the **subject**: the window names a canonical device number, and it
  ##     must be the device the guard selected. A window over another device
  ##     authorises nothing here, however recent it is;
  ##   * the **registration identity**: a window issued for an earlier
  ##     registration of the same device number does not survive the device
  ##     being removed and another one appearing under that number;
  ##   * the **operation**: the window names the operations it covers, and
  ##     the requested operation is one of them;
  ##   * the **policy version**: the window is issued under the policy
  ##     version the intent is judged against;
  ##   * the **instant**: the window has started, has not expired and was
  ##     issued no later than the authority boundary - judged as instants,
  ##     never as text;
  ##   * the **exclusion**: the mechanism the document relies on is one this
  ##     build establishes. A document that names another mechanism declares
  ##     an intent only, and intrusive execution stays unavailable.
  if scope.subjectKey.len == 0:
    return (false, "the maintenance authority was not observed, so no " &
      "maintenance intent covering the subject is established")
  if observation.timestamp.len == 0:
    return (false, "no instant is available at the authority boundary, so no " &
      "maintenance window can be evaluated against it")
  if scope.subjectKey != subject:
    return (false, "the maintenance authority covers the device " &
      scope.subjectKey & ", which is not the selected device " & subject)
  if scope.registration != registration:
    return (false, "the maintenance authority was issued for the registration " &
      scope.registration & ", while the selected device is registered as " &
      registration)
  if scope.operations.len == 0:
    return (false, "the maintenance authority covers no operation")
  if intent.operation notin scope.operations:
    var covered: seq[string] = @[]
    for operation in scope.operations:
      covered.add operationName(operation)
    return (false, "the maintenance authority covers " & covered.join(", ") &
      ", which does not include " & operationName(intent.operation))
  if scope.policyVersion != intent.policyVersion:
    return (false, "the maintenance authority is issued under policy " &
      scope.policyVersion & ", while the operation is judged against policy " &
      intent.policyVersion)
  let issued = parseInstant(scope.issuedAt)
  let starts = parseInstant(scope.startsAt)
  let expires = parseInstant(scope.expiresAt)
  if not issued.ok or not starts.ok or not expires.ok:
    return (false, "the maintenance authority has timestamps that are not " &
      "instants, so its window cannot be evaluated")
  if observation.observedAt < starts.at:
    return (false, "the maintenance window starts at " & scope.startsAt &
      ", which is after the authority boundary at " & observation.timestamp)
  if observation.observedAt >= expires.at:
    return (false, "the maintenance authority expired at " & scope.expiresAt &
      ", which is not after the authority boundary at " & observation.timestamp)
  if observation.observedAt < issued.at:
    return (false, "the maintenance authority was issued at " & scope.issuedAt &
      ", which is after the authority boundary at " & observation.timestamp)
  if scope.exclusionMechanism != honouredExclusionMechanism:
    return (false, "the maintenance authority relies on the exclusion " &
      "mechanism \"" & scope.exclusionMechanism & "\", which this build does " &
      "not establish. A scope file alone does not exclude competing consumers " &
      "of the device; the only exclusion this build establishes is the " &
      "kernel's exclusive claim \"" & honouredExclusionMechanism & "\" on the " &
      "descriptor it opens, and until that claim is held for the whole " &
      "operation the intrusive execution is unavailable")
  (true, "")

