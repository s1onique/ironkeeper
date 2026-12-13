## Bounded rendering test for the transport badge of the embedded dashboard.
##
## The dashboard is a single embedded document, so "rendering" is read here
## as "the document the service serves, read back the way the browser reads
## it": the rule that colours a badge, the table the script resolves the
## transport in, and the call site that writes the badge into the card.
##
## The test pins the four transports to four classes, pins the badge
## geometry and typography that the colour must not disturb, pins that the
## transport colours are not the status colours, and measures every
## transport colour against the dark theme the document declares.

import std/[math, strutils]

import testkit
import ironkeeper/service/dashboard

const BadgeClasses = [("nvme", "t-nvme"), ("sata", "t-sata"),
                      ("sas", "t-sas"), ("unknown", "t-unknown")]
  ## What the document must carry.
  ##
  ## The expectation is written out rather than derived from the production
  ## table: a derivation compared with itself would agree with a renamed
  ## class instead of reporting it.

const StatusTokens = ["--ok", "--warn", "--bad", "--info"]
  ## The tokens that already carry a health or operational meaning.

proc rule(doc, selector: string): string =
  ## The declarations of one rule of the document, newlines folded away, or
  ## the empty string when the rule is absent.
  let open = doc.find(selector & "{")
  if open < 0:
    return ""
  let start = open + selector.len + 1
  let stop = doc.find('}', start)
  if stop < start:
    return ""
  doc[start ..< stop].replace("\n", "").strip()

proc token(doc, name: string): string =
  ## The value of one custom property of the document's `:root` rule.
  for declaration in rule(doc, ":root").split(';'):
    let pair = declaration.strip()
    if pair.startsWith(name & ":"):
      return pair[name.len + 1 .. ^1].strip()
  ""

proc channel(value: string): float =
  ## One channel of a `#rrggbb` colour, linearised as WCAG 2 defines it.
  let raw = parseHexInt(value).float / 255.0
  if raw <= 0.03928:
    result = raw / 12.92
  else:
    result = pow((raw + 0.055) / 1.055, 2.4)

proc luminance(colour: string): float =
  ## The relative luminance of a `#rrggbb` colour.
  doAssert colour.len == 7 and colour[0] == '#'
  result = 0.2126 * channel(colour[1 .. 2]) + 0.7152 * channel(colour[3 .. 4]) +
           0.0722 * channel(colour[5 .. 6])

proc contrast(a, b: string): float =
  ## The WCAG contrast ratio of two colours: brighter over darker.
  let first = luminance(a)
  let second = luminance(b)
  result = (max(first, second) + 0.05) / (min(first, second) + 0.05)

proc ratio(a, b: string): string =
  ## A contrast ratio rendered for a failure message.
  formatFloat(contrast(a, b), ffDecimal, 2) & ":1"

proc runSuite*(): int =
  var t = newTestSuite("dashboard-transport-badge")
  let doc = DashboardHtml

  # --- The derivation ------------------------------------------------------
  for (transport, badge) in BadgeClasses:
    t.checkEq("the " & transport & " transport gets its badge",
              transportBadgeClass(transport), badge)
  t.checkEq("an unattributed SCSI transport falls back to the neutral badge",
            transportBadgeClass("scsi"), "t-unknown")
  t.checkEq("a missing transport falls back to the neutral badge",
            transportBadgeClass(""), "t-unknown")
  t.checkEq("a published value is matched without regard to case",
            transportBadgeClass("NVMe"), "t-nvme")

  # --- The document carries that one mapping -------------------------------
  t.checkContains("the document carries the transport badge table", doc,
    "var transportBadgeClasses={\"\":\"t-unknown\",\"nvme\":\"t-nvme\"," &
    "\"sata\":\"t-sata\",\"sas\":\"t-sas\"};")
  t.checkContains("the badge class is derived from the normalized transport",
    doc, "el(\"span\",transportBadge(d.protocol),d.protocol||\"unknown\")")
  t.checkNotContains("the badge is not coloured with an inline style",
    doc, "style.color")

  # --- The colour changes nothing else -------------------------------------
  t.checkContains("the pill keeps its geometry and its typography",
    rule(doc, ".pill"),
    "border:1px solid var(--line);border-radius:999px;padding:2px 10px;" &
    "font-size:12px")
  for (transport, badge) in BadgeClasses:
    t.checkEq("the " & badge & " rule sets the transport colour and nothing else",
      rule(doc, ".pill." & badge),
      "color:var(--transport-" & transport & ");border-color:var(--transport-" &
      transport & ")")

  # --- Readability against the dark theme ----------------------------------
  let panel = token(doc, "--panel")
  let page = token(doc, "--bg")
  t.checkEq("the theme declares its card colour", panel, "#161b22")
  t.checkEq("the theme declares its page colour", page, "#0d1117")
  for (transport, badge) in BadgeClasses:
    let colour = token(doc, "--transport-" & transport)
    t.check("the " & transport & " badge colour is a hex colour",
            colour.len == 7 and colour[0] == '#')
    t.check("the " & transport & " badge reaches 4.5:1 on a card (" &
            ratio(colour, panel) & ")",
            contrast(colour, panel) >= 4.5)
    t.check("the " & transport & " badge reaches 4.5:1 on the page (" &
            ratio(colour, page) & ")",
            contrast(colour, page) >= 4.5)

  # --- The colours carry no health or operational meaning -------------------
  var colours, statuses: seq[string]
  for (transport, badge) in BadgeClasses:
    let colour = token(doc, "--transport-" & transport)
    t.check("the " & transport & " colour is distinct from the others",
            colour notin colours)
    colours.add colour
  for status in StatusTokens:
    statuses.add token(doc, status)
  var shared = 0
  for colour in colours:
    if colour in statuses:
      inc shared
  t.checkEq("no transport colour reuses a status colour", shared, 0)

  t.finish()
