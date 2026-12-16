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
##
## The badge function the browser evaluates is executed from the document
## itself in a JavaScript host when the workstation has one: the source
## check alone cannot tell whether a lookup accepts an inherited property
## such as `constructor`. No JavaScript runtime is a dependency of
## Ironkeeper, so a workstation without a host reports that section as
## inconclusive rather than failing it; the source check still runs.

import std/[math, os, osproc, strutils]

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

const ExecutedBadges = [("nvme", "t-nvme"), ("sata", "t-sata"),
                        ("sas", "t-sas"), ("", "t-unknown"),
                        ("scsi", "t-unknown"), ("constructor", "t-unknown"),
                        ("__proto__", "t-unknown")]
  ## The transports and the non-transports the served function is executed
  ## on.
  ##
  ## `constructor` and `__proto__` are inherited `Object.prototype`
  ## properties, not keys of the badge table: a lookup that accepted them
  ## would hand a built-in to the badge instead of the neutral class.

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
  ##
  ## The 0.04045 breakpoint is the sRGB transfer function's own threshold,
  ## the one the WCAG 2 definition of relative luminance states.
  let raw = parseHexInt(value).float / 255.0
  if raw <= 0.04045:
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

proc badgeScript(doc: string): string =
  ## The badge table and the badge function of the served document: the
  ## text the browser evaluates, cut from the document rather than restated
  ## here.
  const open = "var transportBadgeClasses="
  const stop = "\nfunction renderDevices(doc){"
  let first = doc.find(open)
  if first < 0:
    return ""
  let last = doc.find(stop, first)
  if last < first:
    return ""
  doc[first ..< last]

proc jsHost(): string =
  ## The command that runs a JavaScript file, with its trailing space, or
  ## the empty string when this workstation has no host that can run one.
  ##
  ## A host is used when it exists; it is never required. `node` is used
  ## when it is installed, otherwise the system's own JavaScriptCore host
  ## (`osascript -l JavaScript` on macOS). Each candidate is probed with a
  ## one-expression script, so a `node` that is present but unusable is
  ## skipped instead of being reported as a failing suite.
  const Candidates = ["node", "osascript -l JavaScript"]
  for candidate in Candidates:
    let dir = uniqueTempDir("irk-badge-probe")
    let path = dir / "probe.js"
    writeFile(path, "var probe=\"irk-js-host\";\n" &
      "if(typeof console!==\"undefined\"&&console.log){console.log(probe)}\n" &
      "else{probe}\n")
    try:
      let run = execCmdEx(candidate & " " & quoteShell(path),
                          options = {poStdErrToStdOut, poUsePath})
      if run.exitCode == 0 and run.output.contains("irk-js-host"):
        return candidate & " "
    finally:
      removeDir(dir)
  ""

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
  # The two surface tokens are read from the document rather than pinned to a
  # literal here: the *property* under test is that every transport colour
  # clears 4.5:1 against the surfaces the theme actually declares, and pinning
  # a hex would assert a palette snapshot instead of that property. The shape
  # check keeps the assertion from passing on a token that is missing or is not
  # a colour at all, and the contrast checks below still measure the real
  # surfaces. (Retargeted when the visual hierarchy was redesigned; the
  # measured property is unchanged and is still measured.)
  let panel = token(doc, "--panel")
  let page = token(doc, "--bg")
  t.check("the theme declares its card colour as a hex colour",
          panel.len == 7 and panel[0] == '#')
  t.check("the theme declares its page colour as a hex colour",
          page.len == 7 and page[0] == '#')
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

  # --- The function the browser actually evaluates --------------------------
  let script = badgeScript(doc)
  t.checkContains("the document carries the badge function the browser runs",
                  script, "function transportBadge(protocol){")
  t.checkContains("the badge lookup reads only the table's own keys", script,
                  "Object.prototype.hasOwnProperty.call(transportBadgeClasses," &
                  "key)")
  let host = jsHost()
  if host.len == 0:
    echo "inconclusive dashboard-transport-badge: no JavaScript host on this " &
         "workstation; the served transportBadge() was not executed"
  else:
    var
      output = ""
      code = -1
    let dir = uniqueTempDir("irk-badge-script")
    let path = dir / "badge.js"
    writeFile(path, script & """
var cases=["nvme","sata","sas","","scsi","constructor","__proto__"];
var out=[];
cases.forEach(function(c){out.push(JSON.stringify(c)+" => "+
 JSON.stringify(transportBadge(c)))});
var text=out.join("\n");
if(typeof console!=="undefined"&&console.log){console.log(text)}else{text}
""")
    try:
      let run = execCmdEx(host & quoteShell(path),
                          options = {poStdErrToStdOut, poUsePath})
      output = run.output
      code = run.exitCode
    finally:
      removeDir(dir)
    t.checkEq("the served badge function executes in its JavaScript host",
              code, 0)
    for (transport, badge) in ExecutedBadges:
      t.checkContains("the executed badge of '" & transport & "' is " & badge,
                      output,
                      "\"" & transport & "\" => \"pill " & badge & "\"")

  t.finish()
