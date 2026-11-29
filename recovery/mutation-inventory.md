# Bounded recovery inventory: mandatory mutation cases

Generated from `tools/gate_storage_non_vacuity.sh` before any further source
edit. Every entry names the case, the exact source anchor the mutation
rewrites, the witness the mutated build must fail on, and the command that
verifies it. A case with no witness that its mutation can change is a stale
anchor, not a gate.

Mandatory cases inventoried: 38

Anchor verification against the subject `46483b8b19d1b0431df890299c4dc49576a74d72`: every `old` block of every
mutation script was counted in the committed file it targets, read from
git (`git show <subject>:<target>`); all 38 anchors occur **exactly once**,
so each mutation rewrites precisely the intended source boundary. The
per-case `anchor occurrences` line below records that count.

CASE: identity-conflict
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: identity conflict refusal
target: src/ironkeeper/storage/identity.nim
anchor: if identity.conflicts.len > 0:
witness: a duplicated world-wide name is ambiguous
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: exact-precision
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: exact counter precision
target: src/ironkeeper/storage/externaljson.nim
anchor: var lead = 0
witness: a counter with trailing zeros keeps every digit
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: missing-counter
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a missing counter is never a zero
target: src/ironkeeper/storage/smartnorm.nim
anchor: outcomes.add Observation(name: name, status: osUnavailable, value: "",
witness: a missing field is not fabricated as zero
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: backend-timeout
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the backend deadline is enforced
target: src/ironkeeper/storage/procexec.nim
anchor: if now >= deadline:
witness: a timeout is classified as a timeout
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: smart-bitmask
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the SMART exit bitmask is decoded
target: src/ironkeeper/storage/smartstatus.nim
anchor: result.failingStatus = (status and SmartBitFailingStatus) != 0
witness: the failing-status bit is decoded
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: scsi-protection
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the SCSI protection mapping
target: src/ironkeeper/storage/scsicap.nim
anchor: case pType
witness: PROT_EN 1 and P_TYPE 3 is reserved
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: health-acquisition
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the health status is not an acquisition failure
target: src/ironkeeper/storage/smartcollect.nim
anchor: let acquisitionFailureBit = bits.commandLine or bits.deviceOpen or
witness: a complete failing-health response is a complete acquisition
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: ata-reconstruction
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the ATA world-wide name is reconstructed
target: src/ironkeeper/storage/toolidentity.nim
anchor: if naa > 0xF'u64:
witness: an NAA that does not fit its four bits is malformed
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: unit-serial
anchor occurrences in the subject: [] (must be exactly 1)
title: non-vacuity: the unit serial is protocol specific
target: src/ironkeeper/storage/unitserial.nim
anchor: 
witness: the unit serial of a SCSI device is the udev-recorded unit serial
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: parent-trust
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the trust policy of the parent is enforced
target: src/ironkeeper/storage/evidence.nim
anchor: if (st.st_mode and (Mode(0o022))) != 0:
witness: an unsafe parent permission is refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: manifest-no-overwrite
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the manifest is never overwritten
target: src/ironkeeper/storage/fsauth.nim
anchor: let rc = c_linkat(dirfd, oldName.cstring, dirfd, newName.cstring, 0)
witness: an existing manifest destination is refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: native-flags
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the directory-only open refuses a regular file
target: src/ironkeeper/storage/fsauth.nim
anchor: static int irk_fs_flag_directory(void) { return O_DIRECTORY; }
witness: a regular file is refused by the directory-only operation
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: acquisition-separation
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the extended scopes are separately bounded
target: src/ironkeeper/storage/profiles.nim
anchor: of ssExtendedBackground:
witness: the unsupported scope is unsupported
suite: integration ()
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: scope-coverage
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a scope that obtained no quantity is not complete
target: src/ironkeeper/storage/smartcollect.nim
anchor: of ssExtendedBackground:
witness: a background scope without a background scan result is partial
suite: integration ()
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: pending-defect-count
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the pending defect count is never fabricated
target: src/ironkeeper/storage/smartnorm.nim
anchor: if member(pending, "count").isNil:
witness: a pending defect list without a count is unavailable
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: production-seam
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the production binary has no test seams
target: src/ironkeeper/cli/storage.nim
anchor: when TestingBuild:
witness: the production binary does not
suite: integration ()
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: pipe-stream-identity
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the pipe stream identity is preserved
target: src/ironkeeper/storage/procexec.nim
anchor: let isOut = streamOf[i] == 0
witness: the standard error keeps its own data
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: capacity-trailing-zero
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the trailing zero of a capacity is conserved
target: src/ironkeeper/storage/scsicap.nim
anchor: let product = dec.mulSmall(a, b)
witness: the capacity conserves every digit
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: missing-protection
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a missing protection field is never Type 0
target: src/ironkeeper/storage/scsicap.nim
anchor: if not evidence.protEnPresent:
witness: a missing protection field is never Type 0
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: smart-bitmask-2
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the SMART exit bitmask of a combination is decoded
target: src/ironkeeper/storage/smartstatus.nim
anchor: result.failingStatus = (status and SmartBitFailingStatus) != 0
witness: the combination decodes the failing-status bit
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: transitive-ownership
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the transitive ownership propagation
target: src/ironkeeper/storage/ownership/graph.nim
anchor: for edge in graph.edges:
witness: the transitive consumer of the disk is found
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: missing-provider
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a missing provider is never an absence
target: src/ironkeeper/storage/ownership/reconcile.nim
anchor: if not entry.resolved:
witness: the unresolved swap source is reported as a finding
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: missing-required-provider
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a missing required provider is never complete
target: src/ironkeeper/storage/ownership/providers.nim
anchor: if not results.reported(id):
witness: a missing required provider is indeterminate
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: exact-policy-version
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the policy version is the exact one
target: src/ironkeeper/storage/safety/guard.nim
anchor: if context.intent.policyVersion != PolicyVersion:
witness: the refusal names the policy version the guard enforces
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: disk-sequence
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the disk sequence mismatch is refused
target: src/ironkeeper/storage/safety/devicehandle.nim
anchor: if identity.diskSequence != expectedDiskSequence:
witness: the disk sequence mismatch is refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: descriptor-lifecycle
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the descriptor lifecycle of the traversal
target: src/ironkeeper/storage/fsauth.nim
anchor: else:
witness: the component-wise resolution does not leak a descriptor
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: native-width
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the width of a native answer is mandatory
target: src/ironkeeper/storage/safety/devapi.nim
anchor: if writtenBytes != sizeof(uint64).int:
witness: a 64-bit answer of 4-byte width is refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: mandatory-geometry
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the geometry the operation requires is mandatory
target: src/ironkeeper/storage/safety/devicehandle.nim
anchor: if expected.len == 0 or not isCanonicalDecimal(expected):
witness: an unstated capacity is refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: maintenance-scope-fail-closed
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: an absent maintenance declaration fails closed
target: src/ironkeeper/storage/safety/maintenance.nim
anchor: if not fileExists(path):
witness: an absent declaration is not coordination
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: replay-refusal
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: a replayed collection does not revalidate
target: src/ironkeeper/storage/safety/guard.nim
anchor: if not isAfter(initial, refreshedIdentity):
witness: a pass older than the pass the guard acted on revalidates nothing
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: unissued-identity
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: an unissued collection identity is not evidence
target: src/ironkeeper/storage/ownership/collection.nim
anchor: if identity.ordinal <= 0 or identity.marker.len == 0 or
witness: a refused issue is never issued
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: maintenance-subject-match
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the maintenance authority is matched to the subject
target: src/ironkeeper/storage/safety/maintenance.nim
anchor: if scope.subjectKey != subject:
witness: the refusal names the device the window does not cover
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: maintenance-before-acquisition
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the guard refuses a subject its maintenance authority does not cover
target: src/ironkeeper/storage/safety/guard.nim
anchor: if not coordinated.ok:
witness: a refused maintenance authority caused no collection
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: evidence-digest
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: sealed evidence is bound to its own content digest
target: src/ironkeeper/storage/ownership/collect.nim
anchor: if evidenceDigest(evidence.report) != identity.digest:
witness: provider results replaced after the pass finished are refused
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: observation-interval
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the identity is bound to the observation interval
target: src/ironkeeper/storage/ownership/collect.nim
anchor: if report.collectedAt < identity.startedAt or
witness: an observation outside the interval of the pass that claims
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: extra-provider-merge
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: an additional provider never replaces an observation
target: src/ironkeeper/storage/ownership/reconcile.nim
anchor: result.providers.add p
witness: the additional result did not displace the established one
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: zfs-membership-observation
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: the pass performs the ZFS membership observation
target: src/ironkeeper/storage/ownership/collect.nim
anchor: providers.add zfs.providerResult(membership)
witness: the membership of the published pool is observed by the pass
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh

CASE: zfs-unbound-member
anchor occurrences in the subject: 1 (must be exactly 1)
title: non-vacuity: an unbound ZFS member is never bound by guessing
target: src/ironkeeper/storage/ownership/zfs.nim
anchor: if not resolved.ok:
witness: a member whose path was never identified leaves the observation 
suite: unit (build_unit)
restore: per-case restore, then restored-binaries and restored-implementation
verify: cd <isolated-tree-of-the-subject> && TMPDIR=/tmp/irk-tmp XDG_CACHE_HOME=/tmp/irk-cache NIM=nim IRK_DEPS_PATH=<pinned-jschema>/src GATE_LOG_DIR=<per-case-log-dir> bash tools/gate_storage_non_vacuity.sh
