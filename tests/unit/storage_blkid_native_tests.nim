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
  bkBoundaryError, reclaimUnresolvedProbe, releaseUnresolvedCustody,
  unresolvedCapacity, descriptorInCustody, admissionForUnresolvedAcquisition,
  seamRegisterUnresolvedWorker, seamReportWorkerFinished, seamClearCustody
from ironkeeper/storage/ownership/metadataprobe import classifyCandidate,
  runMetadataProbe, ProbeRequest
from ironkeeper/storage/ownership/providers import ProviderOutcome,
  poUnavailable, pvResidualSignature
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

proc isBlockDevice(path: string): bool =
  ## True only for a real block device.
  ##
  ## The member-metadata producers write whatever they are handed, so the witness
  ## checks the object before offering it: a regular file named by a mis-wired
  ## harness must never receive an LVM label or an MD superblock. The decision is
  ## made with the same predicate the production device handle uses — `S_ISBLK` of
  ## the `stat` mode — so this suite does not run its own idea of what a device is.
  var info: Stat
  if posix.stat(path.cstring, info) != 0:
    return false
  posix.S_ISBLK(info.st_mode)

const mdArrayName = "irk-blkid-witness"
  ## The name of the MD array this witness starts on the device it was given, and
  ## stops again. It is a name this witness chose, never one it went looking for.

proc gapCheck(t: TestSuite, name, reason: string) =
  ## A member-format row that no honest producer could run here.
  ##
  ## Outside mandatory mode the row is only recorded, because a row that did not
  ## run is neither coverage nor an absence. Under mandatory mode it is permitted
  ## **only** when the caller has declared it by naming the row in
  ## `IRONKEEPER_BLKID_DECLARED_GAPS`, so the gap exists somewhere auditable rather
  ## than being a line somebody would have to notice by accident. An undeclared
  ## unrun row fails a mandatory qualification: otherwise "mandatory" would mean no
  ## more than "the rows that happened to run all passed".
  var declared: seq[string] = @[]
  for item in getEnv("IRONKEEPER_BLKID_DECLARED_GAPS").split(','):
    let name = item.strip.toLowerAscii
    if name.len > 0:
      declared.add(name)
  if not mandatoryQualification():
    return
  if name in declared:
    echo "blkid-gap declared ", name, ": ", reason
  else:
    t.check("a mandatory libblkid qualification has to declare the unrun row " &
            name & " (reason: " & reason & ")", false)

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
  # The feature set of the fixture is stated **explicitly**, with `-O`. The
  # producer's configuration alone does not decide it: `mke2fs` chooses a
  # size-based profile for a small image (its own source selects the "small"
  # profile below 512 MB) and that profile can carry the base feature set
  # only. A filesystem without a journal and without a single ext4-only
  # feature bit is, by the library's own definition, an ext2 filesystem - so
  # the library would truthfully answer "ext2" for a medium the operator
  # believes was made by `mkfs.ext4`. The fixture therefore names the
  # features that make the medium genuinely ext4, so the assertion below
  # witnesses the library's recognition of an ext4 filesystem rather than the
  # producer's default configuration.
  let ext4 = dir / "ext4.img"
  if runProducer(t, ext4, newImage & " && " & mkfs & " -q -F -b 4096 " &
      "-O has_journal,extent,64bit,huge_file,dir_nlink,extra_isize,flex_bg " &
      "$IMAGE"):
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
  # LVM physical-volume metadata and MD member metadata describe a **device**, and
  # their own producers insist on one: `pvcreate` refuses a regular file, and
  # `mdadm` will not sign an image it cannot see as a block device. So these rows
  # cannot be produced from a sparse file, and pretending otherwise would either
  # fail the gate for an environmental reason or quietly record a fixture that was
  # never created. They run against an invocation-owned block device handed in by
  # the harness that allocated it, which is also the shape the production provider
  # meets: the probe stays bound to a descriptor of that device.
  #
  # Three things are refused rather than assumed:
  #
  #   * a handed-in path that is not a block device — a harness that mis-wired its
  #     environment must not end up writing member metadata into a file;
  #   * a block device with no explicit statement from the harness that the
  #     association is invocation-owned. Writing member metadata to a device of
  #     unknown ownership is the exact harm this project exists to prevent, so the
  #     opt-in is required even though the path was handed in;
  #   * a producer that reports failure, which is a failed row and never a negative.
  #
  # A row whose honest producer is unavailable is named as not executed: never
  # covered, never an absence. Under mandatory mode it additionally has to have
  # been **declared** in the environment, so an unrun member-format row cannot pass
  # a mandatory qualification silently.
  let devicePath = getEnv("IRONKEEPER_BLKID_BLOCK_DEVICE")
  if devicePath.len == 0:
    for name in ["lvm-pv", "md-member"]:
      echo "blkid-fixture ", name, ": not-executed (no invocation-owned block " &
           "device was handed in; its producer needs a device, not an image file)"
      gapCheck(t, name, "no invocation-owned fixture device")
  elif getEnv("IRONKEEPER_BLKID_FIXTURE_DEVICE") != "invocation-owned":
    t.check("a fixture device needs the harness opt-in naming it invocation-owned: " &
            devicePath, false)
  elif not isBlockDevice(devicePath):
    t.check("the handed-in fixture device is a block device: " & devicePath, false)
  else:
    # LVM first: `pvcreate` writes its label to the device, and the probe reads it
    # back through a descriptor of that same device. The label is written at the
    # LVM default offset, so no geometry is invented by this witness.
    let lvm = producerOf("lvm")
    if lvm.len == 0:
      echo "blkid-fixture lvm-pv: not-executed (lvm is not installed)"
      gapCheck(t, "lvm-pv", "lvm is not installed")
    elif runProducer(t, devicePath, lvm & " pvcreate --yes --force " &
        "--labelsector 0 --metadatatype 2 $IMAGE"):
      let probe = probeFixture(t, devicePath)
      echo "blkid-fixture lvm-pv: ", describe(probe)
      if probe.records.len > 0:
        t.checkEq("an LVM physical volume maps to the lvm-pv category",
                  categoryText(classifyCandidate(probe.records[0]).category),
                  "lvm-pv")
      else:
        echo "blkid-fixture lvm-pv: this library version published no " &
             "candidate for pvcreate output"
    # MD metadata: `mdadm` must be told to run the array immediately, and the
    # effect it starts is owned here, so it is stopped again before this witness
    # moves on. The array name is one this witness chose, never one it found.
    let mdadm = producerOf("mdadm")
    if mdadm.len == 0:
      echo "blkid-fixture md-member: not-executed (mdadm is not installed)"
      gapCheck(t, "md-member", "mdadm is not installed")
    else:
      let array = "/dev/md/" & mdArrayName
      if runProducer(t, devicePath, mdadm & " --create --run --force " &
          "--metadata=1.2 --homehost=none --level=linear --raid-devices=1 " &
          array & " $IMAGE < /dev/null"):
        let probe = probeFixture(t, devicePath)
        # The array this step started is stopped before any assertion can
        # short-circuit the witness, because a started array is an effect of this
        # invocation and outliving it would be a leak.
        let stopped = runProducer(t, array, mdadm & " --stop $IMAGE")
        echo "blkid-fixture md-member: ", describe(probe),
             " array_stopped=", (if stopped: "yes" else: "no")
        # An array that outlives the witness is a leaked effect and a busy device,
        # so it is an honest failure of this row, not a note in the log.
        t.check("the MD array this witness started is stopped again", stopped)
        if probe.records.len > 0:
          t.checkEq("an MD member maps to the md-member category",
                    categoryText(classifyCandidate(probe.records[0]).category),
                    "md-member")
          t.check("MD member metadata is a completed or ambivalent answer",
                  probe.outcome == bkCompleted or probe.outcome == bkAmbiguous)
        else:
          # Reaching for records[0] here would abort the whole binary with an
          # IndexDefect, which is not an assessment: it would end the witness run,
          # leave the array this row started running, and make the owned-device
          # teardown fail for a reason the record never names. The row says what the
          # library answered and fails the row, which is a verdict rather than a crash.
          echo "blkid-fixture md-member: this library version published no " &
               "candidate for mdadm output"
          t.check("the linked library publishes a candidate for mdadm output", false)
  # A ZFS label is written by ZFS itself. No authorised runner here carries the
  # ZFS kernel module, and a hand-written or replayed label would prove only that
  # this file agrees with itself about a byte pattern — which is the failure mode
  # this whole suite exists to avoid. The row is therefore named as a gap rather
  # than faked: the honest producers of a ZFS label are a ZFS-capable runner or a
  # captured label from a real pool, and neither is available to this job.
  echo "blkid-fixture zfs-label: not-executed (no authorised runner carries the " &
       "ZFS kernel module, and a hand-written label would prove nothing)"
  gapCheck(t, "zfs-label", "no ZFS-capable authorised runner")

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
    # One acquisition answers the generic residual-signature obligation and
    # the three named residual obligations. A refused descriptor reaches none
    # of them, and every one of them is unavailable rather than negative.
    t.checkEq("a substituted descriptor records the four obligations",
              contribution.providers.len, 4)
    if contribution.providers.len > 0:
      t.checkEq("a substituted descriptor leaves the provider unavailable",
                contribution.providers[0].outcome, poUnavailable)
    t.checkEq("a substituted descriptor records one coverage entry",
              contribution.coverage.len, 1)
    if contribution.coverage.len > 0:
      t.checkEq("a substituted descriptor leaves the coverage partial, never " &
                "complete", contribution.coverage[0].status, covPartial)

proc descriptorAuthorityWitnesses(t: TestSuite) =
  ## The authority that precedes the library: what holds in every build.
  ##
  ## The probe is bound to a descriptor that has already been verified against the
  ## object the pass resolved. That verification runs **before** any library call,
  ## so it is witnessed here rather than only where libblkid is linked. A build
  ## that links no library must still refuse to probe a path naming an ordinary
  ## file when the pass resolved a device — and it must report *which* refusal it
  ## is making, because a build with no library has two independent reasons to
  ## decline: an unauthorised descriptor, and an absent backend. Collapsing those
  ## two is exactly the conflation the coverage matrix forbids, and a suite that
  ## only witnesses the second one cannot tell whether the first is enforced at
  ## all. A targeted mutation that removes the verification refusal in
  ## `metadataprobe.nim` has to fail here and nowhere else in a non-linked build.
  let dir = uniqueTempDir("irk-blkid-authority")
  createDir(dir)
  let ordinary = dir / "ordinary-file"
  writeFile(ordinary, "")
  var device = DeviceRecord(kernelName: "irkauthority", deviceClass: dcPhysical,
                            paths: @[ordinary], capacityBytes: "4096",
                            major: "8", minor: "16")
  let contribution = runMetadataProbe(device,
    ProbeRequest(requested: true, wakeAuthorized: true),
    "device:irkauthority", "8:16", "2026-01-01T00:00:00Z")
  echo "blkid-authority: performed=", $contribution.performed, " ok=",
       $contribution.ok, " evidence=", $contribution.evidence.len, " providers=",
       $contribution.providers.len, " coverage=",
       (if contribution.coverage.len > 0: $contribution.coverage[0].status
        else: "none"), " reason=",
       (if contribution.coverage.len > 0:
          contribution.coverage[0].reason.replace("\n", " ") else: "")
  t.check("a path naming an ordinary file never reaches the probe backend",
          not contribution.performed)
  t.check("a path naming an ordinary file is not an ok probe",
          not contribution.ok)
  t.checkEq("a refused descriptor produces no signature evidence",
            contribution.evidence.len, 0)
  # A refused descriptor reaches **no acquisition**, so the three named
  # residual obligations are never constructed at all: there was no
  # acquisition to route candidates from. Only the generic residual-signature
  # obligation is reported, and it is unavailable. The named obligations stay
  # open in the manifest's own placeholders, which is the honest state: the
  # refusal says that nobody looked, not that the medium carries nothing.
  t.checkEq("a refused descriptor reports only the generic obligation",
            contribution.providers.len, 1)
  if contribution.providers.len > 0:
    t.checkEq("a refused descriptor names the generic obligation",
              contribution.providers[0].provider, pvResidualSignature)
  t.checkEq("a refused descriptor records one coverage entry",
            contribution.coverage.len, 1)
  if contribution.coverage.len > 0:
    t.checkContains("the refusal says the descriptor did not name the resolved " &
                    "device", contribution.coverage[0].reason,
                    "does not name the device")
    t.checkEq("a refused descriptor leaves the coverage partial, never complete",
              contribution.coverage[0].status, covPartial)
  if contribution.providers.len > 0:
    t.checkEq("a refused descriptor leaves the provider unavailable",
              contribution.providers[0].outcome, poUnavailable)
  removeDir(dir)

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

proc custodyWitnesses(t: TestSuite) =
  ## The witnesses of the **unresolved-worker custody**.
  ##
  ## A worker that is still inside the library is performing I/O on the
  ## medium through the descriptor it was given. The custody of that
  ## descriptor is what keeps the medium exclusive, so every rule below is a
  ## rule about a resource that a premature release would destroy.
  ##
  ## The witnesses drive the **production** custody procedures. A test-enabled
  ## build states, through the seam, the two facts only the boundary can
  ## observe: that a worker exists, and that it has finished. Nothing else is
  ## substituted - the reclamation, the capacity decision and the descriptor
  ## release are the same code a linked build runs.
  seamClearCustody()
  let first = posix.dup(0)
  let second = posix.dup(0)
  t.check("the witness obtained two descriptors to hold in custody",
          first >= 0 and second >= 0)

  # (1) A **running** worker cannot be reclaimed. The job token is an
  #     identifier, not an observation of completion.
  seamRegisterUnresolvedWorker(7001, first)
  seamRegisterUnresolvedWorker(7002, second)
  t.checkEq("two unresolved workers are in custody", unresolvedProbeCount(), 2)
  t.check("the reclamation of a running worker is refused",
          not reclaimUnresolvedProbe(7001))
  t.checkEq("the refused reclamation kept the custody", unresolvedProbeCount(), 2)
  t.check("the descriptor of the running worker is still in custody",
          descriptorInCustody(first))
  # The descriptor the worker reads is **still open**: nothing in the public
  # custody API closed it, and the kernel still answers for it.
  t.check("the descriptor of a running worker is still open",
          posix.fcntl(first, F_GETFD) >= 0)

  # (2) **Eventual completion** releases every invocation-owned resource of
  #     that worker, and only of that worker.
  seamReportWorkerFinished(7001)
  t.check("the reclamation of a finished worker succeeds",
          reclaimUnresolvedProbe(7001))
  t.checkEq("the completed worker left the custody", unresolvedProbeCount(), 1)
  t.check("the descriptor of the completed worker was released",
          posix.fcntl(first, F_GETFD) < 0)
  t.check("the custody of the other worker is untouched",
          descriptorInCustody(second))

  # (3) An **unknown token** is refused and changes nothing: the custodian
  #     never releases a job it did not start.
  t.check("the reclamation of a token this process does not hold is refused",
          not reclaimUnresolvedProbe(9999))
  t.checkEq("the refused unknown token changed no custody",
            unresolvedProbeCount(), 1)

  # (4) **Capacity exhaustion** refuses additional acquisitions through the
  #     same decision the probe takes.
  t.check("an acquisition is admitted while the bound is not reached",
          admissionForUnresolvedAcquisition().len == 0)
  var extras: seq[cint] = @[]
  while unresolvedProbeCount() < unresolvedCapacity():
    let fd = posix.dup(0)
    extras.add fd
    seamRegisterUnresolvedWorker(8000'u64 + uint64(extras.len), fd)
  t.checkEq("the custody reached its bound",
            unresolvedProbeCount(), unresolvedCapacity())
  t.check("an acquisition beyond the bound is refused",
          admissionForUnresolvedAcquisition().len > 0)
  t.check("the refusal of an acquisition beyond the bound states why",
          admissionForUnresolvedAcquisition().contains("unresolved libblkid worker"))

  # (5) The **failure paths conserve custody**: releasing only the workers
  #     observed to have finished leaves every other worker's descriptor open,
  #     and the eventual completion of all of them releases all of them.
  let releasedWhileRunning = releaseUnresolvedCustody()
  t.checkEq("a release over running workers releases none",
            releasedWhileRunning, 0)
  t.checkEq("the release over running workers changed no custody",
            unresolvedProbeCount(), unresolvedCapacity())
  for index in 0 ..< extras.len:
    seamReportWorkerFinished(8000'u64 + uint64(index + 1))
  seamReportWorkerFinished(7002)
  let releasedAtCompletion = releaseUnresolvedCustody()
  t.checkEq("the eventual completion releases every held worker",
            releasedAtCompletion, unresolvedCapacity())
  t.checkEq("the custody is empty after every worker finished",
            unresolvedProbeCount(), 0)
  t.check("the released descriptor is closed after the completion",
          posix.fcntl(second, F_GETFD) < 0)
  seamClearCustody()
  echo "custody-witness: bound=", unresolvedCapacity(),
       " released-at-completion=", releasedAtCompletion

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
  descriptorAuthorityWitnesses(t)
  custodyWitnesses(t)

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




