## The native qualification of the descriptor-bound libblkid provider.
##
## This suite asks the question no synthetic witness can answer: what does the
## **linked libblkid** actually recognise, and does this project's mapping agree
## with it? The fixtures are made by the real producers - `mkfs.ext4`, `mkswap`,
## `sfdisk` - and never by hand-written magic bytes, because a hand-written
## fixture only proves that this suite agrees with itself about a byte pattern.
##
## ## Two halves, and which one ran is always stated
##
## The **always-on half** holds with or without the library: the qualified
## configuration of a build that does not link libblkid reports itself
## unavailable with a reason, and a descriptor the kernel refuses is never a
## recognised signature.
##
## The **native half** needs the linked library. It is gated by
## `IRONKEEPER_BLKID_QUALIFICATION`:
##
##   * `mandatory` - the native half **must** run. An unlinked backend, a missing
##     producer or an unreadable fixture fails the suite, so a mandatory
##     qualification cannot produce a success receipt from an unrun witness.
##   * anything else - the native half reports itself not executed, in the log.
##
## The fixtures are disposable sparse image files owned by this invocation, in a
## directory of its own. No physical device is opened, no runner disk is written,
## and no loop device is needed for a superblock probe: the probe is bound to the
## descriptor of the image exactly as it is bound to the descriptor of a device
## in production.

import std/[os, strutils, posix]

import testkit

from ironkeeper/storage/types import eoSucceeded, DeviceRecord, dcPhysical
from ironkeeper/storage/procexec import runTool, ExecRequest, ExecLimits
from ironkeeper/storage/safety/blkidapi import qualifiedConfiguration,
  probeDescriptor, unresolvedProbeCount, BlkidConfiguration, BlkidProbeOutcome,
  BlkidRecord, bkNegative, bkCompleted, bkAmbiguous, bkIncomplete,
  bkBoundaryError
from ironkeeper/storage/ownership/metadataprobe import classifyCandidate,
  runMetadataProbe, ProbeRequest
from ironkeeper/storage/ownership/providers import ProviderOutcome,
  poUnavailable
from ironkeeper/storage/ownership/reconcile import CoverageStatus, covPartial
from ironkeeper/storage/ownership/types import EvidenceCategory,
  ecPartitionTable, ecFilesystemSignature, ecSwap, ecLvmPv, ecMdMember,
  ecZfsLabel

const fixtureBytes = 67108864
  ## The size of every disposable fixture: 64 MiB, sparse.

proc mandatoryQualification(): bool =
  ## True when the caller demands that the native qualification actually ran.
  getEnv("IRONKEEPER_BLKID_QUALIFICATION").toLowerAscii() == "mandatory"

proc producerOf(name: string): string =
  ## The absolute path of one fixture producer on this host.
  ##
  ## The producers live under `sbin` on some distributions and under `bin` on
  ## others, and the PATH of a non-login shell is not dependable. The search is
  ## bounded to the locations the distribution actually uses; a producer that is
  ## not there is reported as absent, never guessed at.
  let found = findExe(name)
  if found.len > 0 and fileExists(found):
    return found
  for directory in ["/usr/sbin/", "/sbin/", "/usr/bin/", "/bin/"]:
    if fileExists(directory & name):
      return directory & name
  ""

proc tagValue(record: BlkidRecord, name: string): string =
  ## The value of one published tag of one candidate, or the empty text when the
  ## library did not publish it.
  for value in record.values:
    if value.name == name:
      return value.text
  ""

func categoryText(category: EvidenceCategory): string =
  case category
  of ecPartitionTable: "partition-table"
  of ecFilesystemSignature: "filesystem-signature"
  of ecSwap: "swap"
  of ecLvmPv: "lvm-pv"
  of ecMdMember: "md-member"
  of ecZfsLabel: "zfs-label"
  # The vocabulary of this project has categories beyond the six a residual
  # signature can produce. Reaching this branch means the mapping put something
  # here that the witness did not expect, and the log names it as unattributed
  # rather than inventing a name for it.
  else: "unattributed"

proc describe(probe: BlkidProbeOutcome): string =
  ## One log line about what the linked library answered.
  ##
  ## Every case echoes this, so that the log is evidence about the library and
  ## not only about the assertions: a run whose library behaves differently from
  ## expectation is visible in the record even where an assertion is conditional.
  result = "outcome=" & $probe.outcome & " matches=" & $probe.matches &
           (if probe.configured: " configured=yes" else: " configured=no") &
           (if probe.truncated: " truncated=yes" else: "") &
           " channel_bytes=" & $probe.channelBytes
  for index, record in probe.records:
    result.add " candidate[" & $index & "]{"
    for value in record.values:
      result.add value.name & "=" & value.text & ";"
    result.add "}"
  if probe.errorCode != 0:
    result.add " errno=" & $probe.errorCode
  if probe.boundaryStatus != 0:
    result.add " boundary_status=" & $probe.boundaryStatus
  if probe.reason.len > 0:
    result.add " reason=" & probe.reason.replace("\n", " ")

proc probeFixture(t: TestSuite, path: string): BlkidProbeOutcome =
  ## Probe one fixture through the **production** boundary.
  ##
  ## This witness owns the descriptor: it opens it read-only, hands the number to
  ## the boundary, and closes it itself. The boundary is never allowed to own it,
  ## reopen it or resolve it by name.
  let fd = posix.open(path, O_RDONLY)
  if fd < 0:
    t.check("the fixture of the invocation is readable: " & path, false)
    return BlkidProbeOutcome(outcome: bkBoundaryError,
                             reason: "the fixture could not be opened")
  result = probeDescriptor(fd)
  discard posix.close(fd)

proc runProducer(t: TestSuite, name: string, script: string): bool =
  ## Create one fixture and produce its signature, through the **bounded
  ## production executor**.
  ##
  ## The image is created in the same shell step as the producer that signs it,
  ## so a fixture is never half-built by the witness and half-built by a tool.
  ## `$IMAGE` is substituted here and never by the shell, so no fixture path is
  ## ever reinterpreted.
  let run = runTool(ExecRequest(path: findExe("/bin/sh"),
    args: @["-c", script.replace("$IMAGE", "'" & name & "'")],
    limits: ExecLimits(deadlineMs: 120_000, maxStdoutBytes: 65536,
                       maxStderrBytes: 16384)))
  if run.outcome != eoSucceeded:
    echo "blkid-producer ", name.extractFilename, ": failed outcome=",
         $run.outcome, " exit=", $run.exitCode, " stderr=",
         run.stderr.replace("\n", " ")
    t.check("the producer of " & name.extractFilename & " succeeded", false)
    return false
  true

proc requiredFixtures(t: TestSuite, dir: string) =
  ## The fixture matrix that every qualified native run must cover.
  ##
  ## Each case states what the **producer** created and what this project's
  ## mapping must therefore conclude. The answer of the linked library is echoed
  ## for every case, so the log records the qualified detector set of the version
  ## that actually ran rather than only the assertions this file happens to make.
  for name in ["mkfs.ext4", "mkswap", "sfdisk", "truncate"]:
    if producerOf(name).len == 0:
      t.check("the qualified fixture producer " & name & " is installed", false)
  let mkfs = producerOf("mkfs.ext4")
  let mkswap = producerOf("mkswap")
  let sfdisk = producerOf("sfdisk")
  let newImage = "truncate -s " & $fixtureBytes & " $IMAGE"

  # ---- the controlled blank --------------------------------------------------
  # A blank the witness itself did not interpret: the negative it produces is the
  # reference point for what "nothing recognised" means for this library version.
  let blank = dir / "blank.img"
  if runProducer(t, blank, newImage):
    let probe = probeFixture(t, blank)
    echo "blkid-fixture blank: ", describe(probe)
    t.check("a controlled blank is a completed probe",
            probe.outcome == bkNegative)
    t.check("a completed negative reached the fixture", probe.performed)
    t.check("a completed negative ran under the qualified configuration",
            probe.configured)
    t.checkEq("a completed negative recognised no candidate", probe.matches, 0)
    t.checkEq("a completed negative published no candidate",
              probe.records.len, 0)

  # ---- partition tables ------------------------------------------------------
  # A whole-disk image carrying only a partition table. Whether the qualified
  # configuration reports it is a fact about the linked library, so the answer is
  # recorded in full; what is pinned unconditionally is that a partition-table
  # candidate, when the library publishes one, is mapped to the partition-table
  # category and never to a filesystem signature.
  for label in ["gpt", "dos"]:
    let table = dir / ("table-" & label & ".img")
    if not runProducer(t, table, newImage & " && printf 'label: " & label &
        "\\n,16M,L\\n' | " & sfdisk & " --wipe always --quiet $IMAGE"):
      continue
    let probe = probeFixture(t, table)
    echo "blkid-fixture partition-table-", label, ": ", describe(probe)
    t.check("a " & label & " image is answered rather than failed",
            probe.outcome == bkNegative or probe.outcome == bkCompleted)
    var scheme = ""
    var matched = -1
    for index, record in probe.records:
      let reported = (if tagValue(record, "PTTYPE").len > 0:
                        tagValue(record, "PTTYPE")
                      else: tagValue(record, "PART_ENTRY_SCHEME"))
      if reported.len > 0:
        scheme = reported
        matched = index
    if matched >= 0:
      t.checkEq("the " & label & " table is named as the producer made it",
                scheme, label)
      t.checkEq("the " & label & " table maps to the partition-table category",
                categoryText(classifyCandidate(probe.records[matched]).category),
                "partition-table")
    else:
      echo "blkid-fixture partition-table-", label, ": the qualified " &
           "configuration of this library version published no partition-table " &
           "candidate, so partition-table coverage is not established here"

  # ---- a filesystem signature -------------------------------------------------
  let ext4 = dir / "ext4.img"
  if runProducer(t, ext4, newImage & " && " & mkfs & " -q -F -b 4096 $IMAGE"):
    let probe = probeFixture(t, ext4)
    echo "blkid-fixture ext4: ", describe(probe)
    t.check("mkfs.ext4 output is a completed probe",
            probe.outcome == bkCompleted)
    if probe.records.len > 0:
      t.checkEq("the recognised filesystem is the one that was made",
                tagValue(probe.records[0], "TYPE"), "ext4")
      t.checkEq("the recognised usage is filesystem",
                tagValue(probe.records[0], "USAGE"), "filesystem")
      t.checkEq("ext4 maps to the filesystem-signature category",
                categoryText(classifyCandidate(probe.records[0]).category),
                "filesystem-signature")
    else:
      t.check("mkfs.ext4 output published a candidate", false)

  # ---- swap -------------------------------------------------------------------
  let swap = dir / "swap.img"
  if runProducer(t, swap, newImage & " && " & mkswap & " -q $IMAGE"):
    let probe = probeFixture(t, swap)
    echo "blkid-fixture swap: ", describe(probe)
    t.check("mkswap output is a completed probe", probe.outcome == bkCompleted)
    if probe.records.len > 0:
      t.checkEq("the recognised signature is swap",
                tagValue(probe.records[0], "TYPE"), "swap")
      t.checkEq("swap maps to the swap category",
                categoryText(classifyCandidate(probe.records[0]).category),
                "swap")
    else:
      t.check("mkswap output published a candidate", false)

  # ---- conflicting signatures --------------------------------------------------
  # One medium carrying two producer-created signatures. The library itself
  # decides whether it can attribute a single safe answer; what this project must
  # never do is turn that conflict into an absence, or publish only one of the
  # candidates it was handed.
  let conflict = dir / "conflict.img"
  if runProducer(t, conflict, newImage & " && " & mkfs & " -q -F -b 4096 " &
      "$IMAGE && " & mkswap & " -f -q $IMAGE"):
    let probe = probeFixture(t, conflict)
    echo "blkid-fixture conflicting: ", describe(probe)
    t.check("a medium with two signatures is never a completed negative",
            probe.outcome != bkNegative)
    t.check("a medium with two signatures is answered",
            probe.outcome == bkCompleted or probe.outcome == bkAmbiguous or
            probe.outcome == bkIncomplete)
    if probe.outcome == bkAmbiguous:
      t.check("an ambivalent answer enumerates every candidate",
              probe.matches >= 2 and probe.records.len >= 2)

  # ---- the recognised member formats -------------------------------------------
  # LVM, MD and ZFS member metadata are produced by their own producers. Where a
  # producer cannot run in this environment the case is reported as not executed
  # in the log: it is never reported as covered, and never reported as a negative.
  let lvm = dir / "lvm.img"
  let pvcreate = producerOf("pvcreate")
  if pvcreate.len > 0:
    if runProducer(t, lvm, newImage & " && " & pvcreate &
        " --yes --dataalignment 128k --metadatatype 2 --labelsector 0 " &
        "--setphysicalvolumesize 64m $IMAGE"):
      let probe = probeFixture(t, lvm)
      echo "blkid-fixture lvm-pv: ", describe(probe)
      if probe.records.len > 0:
        t.checkEq("an LVM physical volume maps to the lvm-pv category",
                  categoryText(classifyCandidate(probe.records[0]).category),
                  "lvm-pv")
      else:
        echo "blkid-fixture lvm-pv: this library version published no " &
             "candidate for pvcreate output"
  else:
    echo "blkid-fixture lvm-pv: not-executed (pvcreate is not installed)"
  for name in ["md-member", "zfs-label"]:
    echo "blkid-fixture ", name, ": not-executed here (its producer needs an " &
         "invocation-owned block device, which the kernel qualification job " &
         "owns, and that job does not link libblkid)"

  # ---- a descriptor that is not the resolved device ----------------------------
  # The probe is bound to a descriptor that has already been verified against the
  # device the pass resolved. Here the path names an ordinary file while the pass
  # resolved a block device, so the verification must refuse **before** the
  # backend is entered, and no signature evidence may be produced.
  let substituted = dir / "substituted.img"
  if runProducer(t, substituted, newImage):
    var device = DeviceRecord(kernelName: "irkfixture", deviceClass: dcPhysical,
                              paths: @[substituted], capacityBytes: "67108864",
                              major: "0", minor: "0")
    let contribution = runMetadataProbe(device,
      ProbeRequest(requested: true, wakeAuthorized: true),
      "device:irkfixture", "0:0", "2026-01-01T00:00:00Z")
    echo "blkid-fixture substitution-refusal: performed=",
         $contribution.performed, " ok=", $contribution.ok, " providers=",
         $contribution.providers.len, " evidence=",
         $contribution.evidence.len, " coverage=",
         (if contribution.coverage.len > 0:
            $contribution.coverage[0].status else: "none"), " reason=",
         (if contribution.providers.len > 0:
            contribution.providers[0].reason.replace("\n", " ") else: "")
    t.check("a substituted descriptor never reaches the backend",
            not contribution.performed)
    t.check("a substituted descriptor is not an ok probe", not contribution.ok)
    t.checkEq("a substituted descriptor produces no signature evidence",
              contribution.evidence.len, 0)
    t.checkEq("a substituted descriptor records one provider",
              contribution.providers.len, 1)
    if contribution.providers.len > 0:
      t.checkEq("a substituted descriptor leaves the provider unavailable",
                contribution.providers[0].outcome, poUnavailable)
    t.checkEq("a substituted descriptor records one coverage entry",
              contribution.coverage.len, 1)
    if contribution.coverage.len > 0:
      t.checkEq("a substituted descriptor leaves the coverage partial, never " &
                "complete", contribution.coverage[0].status, covPartial)

proc absentBackendWitnesses(t: TestSuite, config: BlkidConfiguration) =
  ## What holds in every build, linked or not.
  var observed = BlkidConfiguration()
  qualifiedConfiguration(observed)
  t.check("the qualified configuration answers consistently",
          observed.available == config.available)
  if not observed.available:
    t.check("an unlinked backend states why it is unavailable",
            observed.reason.len > 0)
  # A descriptor the kernel refuses is an I/O fact about the probe, never an
  # absence of signatures and never a recognised signature. This is the
  # distinction the whole coverage matrix rests on, and it is witnessed against
  # the real boundary rather than asserted about it.
  let refused = probeDescriptor(cint -1)
  echo "blkid-refused-descriptor: ", describe(refused)
  t.check("a descriptor the kernel refuses is not a completed negative",
          refused.outcome != bkNegative)
  t.check("a descriptor the kernel refuses is not a recognised signature",
          refused.outcome != bkCompleted)
  t.checkEq("a descriptor the kernel refuses publishes no candidate",
            refused.records.len, 0)
  # An unresolved probe is process custody: the worker was neither cancelled nor
  # detached and still holds the descriptor it reads. A suite that has finished
  # its probing therefore has to be able to state that it holds none.
  t.checkEq("no probe worker is left unresolved by this suite",
            unresolvedProbeCount(), 0)

proc runSuite*(): int =
  var t = newTestSuite("storage-blkid-native")
  var config = BlkidConfiguration()
  qualifiedConfiguration(config)
  echo "blkid-backend: linked=", (if config.available: "yes" else: "no"),
       " library_version=", (if config.libraryVersion.len > 0:
                               config.libraryVersion else: "unreported"),
       " library_date=", (if config.libraryDate.len > 0:
                            config.libraryDate else: "unreported"),
       " superblock_flags=", $config.superblockFlags,
       " partition_flags=", $config.partitionFlags,
       (if config.reason.len > 0: " reason=" & config.reason else: "")
  absentBackendWitnesses(t, config)

  if not config.available:
    if mandatoryQualification():
      # The negative control of the mandatory mode: a build that does not link
      # the library cannot qualify it, and saying so is the whole point.
      t.check("a mandatory libblkid qualification needs a build that links " &
              "libblkid", false)
    else:
      echo "blkid-native: not-executed (this build does not link libblkid)"
    return t.finish()

  if mandatoryQualification():
    let dir = uniqueTempDir("irk-blkid-fixtures")
    requiredFixtures(t, dir)
    removeDir(dir)
  else:
    echo "blkid-native: not-executed (IRONKEEPER_BLKID_QUALIFICATION is not " &
         "mandatory, so no fixture of a producer was created)"
  return t.finish()




