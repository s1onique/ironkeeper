## The deployment authority of the host.
##
## The guard may act only on a deployment this build has been qualified
## against, and it cannot learn that from the device. The deployment is
## therefore **observed** from the release markers of the host, through the
## canonical identifiers those markers declare - `ID` and `ID_LIKE`. It is
## never established by matching presentation text: `PRETTY_NAME` is prose
## that the distribution is free to reword, and a substring of prose is not
## an identifier.
##
## The observation fails **closed**. A host whose markers are absent,
## unreadable or silent about `ID` has no established deployment, and the
## guard reports the absence rather than filling it with a permissive
## default. The maintenance authority over one device is observed in
## `ironkeeper/storage/safety/maintenance.nim`.

import std/[os, strutils, sequtils]

const supportedDeploymentFamilies* = ["debian", "ubuntu"]
  ## The families this build has been qualified against. An unknown family
  ## is refused rather than assumed compatible.

type
  DeploymentSource* = object
    ## Where the deployment of the host is observed from.
    root*: string
      ## The root of the host's filesystem tree. `/etc/os-release` and
      ## `/usr/lib/os-release` are read under it, and nothing else: an
      ## arbitrary path is not an observation of a deployment.

  DeploymentObservation* = object
    ## What the release markers of the host say about the deployment.
    ##
    ## A field is empty when the marker does not state it. Empty is never
    ## read as a value: `isSupported` refuses an unstated identifier.
    present*: bool
      ## True when at least one release marker was read.
    id*: string
      ## The canonical distribution identifier, `ID`.
    idLike*: seq[string]
      ## The canonical family identifiers, `ID_LIKE`.
    versionId*: string
      ## The release identifier, `VERSION_ID`.
    likeDebian*: bool
      ## True when `ID` or one of `ID_LIKE` names the Debian family.
    source*: string
      ## The marker the identifiers were read from.
    failure*: string
      ## Why no deployment was established. Empty when the observation is
      ## usable.


func isCanonicalDeviceNumber*(text: string): bool =
  ## True when `text` is a canonical device number, `major:minor`, with both
  ## parts being non-empty runs of decimal digits carrying no leading zero.
  ##
  ## A kernel name such as `sda` or a path such as `/dev/sda` is not a
  ## device number: it is a name the kernel reuses, and a maintenance window
  ## written against it can outlive the device it was written for.
  let parts = text.split(':')
  if parts.len != 2:
    return false
  for part in parts:
    if part.len == 0 or part.len > 12:
      return false
    if part[0] == '0' and part.len > 1:
      return false
    for ch in part:
      if ch < '0' or ch > '9':
        return false
  true


func normalize*(value: string): string =
  ## The canonical form of a release identifier: quotes stripped, lowercase,
  ## no surrounding whitespace.
  value.strip().strip(chars = {'"'}).strip().toLowerAscii()

func markerValue*(text: string, key: string): string =
  ## The value of one key of an os-release marker, or the empty text.
  ##
  ## Only a line that **starts** with the key followed by `=` is a value: a
  ## substring search would let `ID_LIKE` answer for `ID`, and the
  ## presentation text of the marker would be read as an identifier.
  for raw in text.splitLines:
    let line = raw.strip
    if line.len == 0 or line[0] == '#':
      continue
    if line.len > key.len + 1 and line.startsWith(key & '='):
      return line[(key.len + 1) ..< line.len].normalize
  ""

proc readMarker(source: DeploymentSource, relative: string):
                tuple[read: bool, text: string] =
  ## Read one release marker of the host.
  if source.root.len == 0:
    return (false, "")
  let path = source.root / relative
  if not fileExists(path):
    return (false, "")
  try:
    let text = readFile(path)
    if text.len == 0 or text.len > 65536:
      return (false, "")
    (true, text)
  except IOError, OSError:
    (false, "")

proc observeDeployment*(source: DeploymentSource): DeploymentObservation =
  ## Observe the deployment of the host from its release markers.
  ##
  ## `etc/os-release` takes precedence over `usr/lib/os-release`, which is
  ## the order the host's own userspace uses. A host that states no `ID` has
  ## no established deployment: the observation records the absence instead
  ## of inventing a value for it.
  var markers: seq[tuple[name: string, text: string]] = @[]
  for relative in ["etc/os-release", "usr/lib/os-release"]:
    let marker = readMarker(source, relative)
    if marker.read:
      markers.add((relative, marker.text))
  if markers.len == 0:
    result.failure = "the deployment of the host is not established: no " &
      "os-release marker was readable under the deployment root, so nothing " &
      "is assumed about the deployment"
    return
  result.present = true
  for marker in markers:
    let id = markerValue(marker.text, "ID")
    if id.len > 0 and result.id.len == 0:
      result.id = id
      result.source = marker.name
    if result.idLike.len == 0:
      for family in splitWhitespace(markerValue(marker.text, "ID_LIKE")):
        if family.len > 0:
          result.idLike.add family
    if result.versionId.len == 0:
      result.versionId = markerValue(marker.text, "VERSION_ID")
  let families = @[result.id] & result.idLike
  result.likeDebian = families.anyIt(it == "debian" or it == "ubuntu")
  if result.id.len == 0:
    result.failure = "the os-release marker of the host states no canonical " &
      "ID, so the deployment of the host is not established"

func isSupported*(deployment: DeploymentObservation): tuple[ok: bool, reason: string] =
  ## Whether the deployment is one this build may act on.
  if deployment.failure.len > 0:
    return (false, deployment.failure)
  if not deployment.present:
    return (false, "the deployment of the host was not observed")
  if deployment.id.len == 0:
    return (false, "the deployment of the host states no canonical identifier")
  if not deployment.likeDebian:
    return (false, "the deployment " & deployment.id &
      (if deployment.versionId.len > 0: " " & deployment.versionId else: "") &
      " is not one this build has been qualified against; the qualified " &
      "families are " & supportedDeploymentFamilies.join(", "))
  (true, "")

