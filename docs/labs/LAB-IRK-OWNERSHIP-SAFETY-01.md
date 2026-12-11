# LAB-IRK-OWNERSHIP-SAFETY-01 — live device-ownership acceptance

This runbook is the **operator acceptance** of the device-ownership
subsystem on the storage host. The **operator** executes it; the development
agent does not assume access to the host, does not run it over SSH, and does
not start any intrusive operation through it.

The procedure is **read-only**. Every command below observes. The runbook
authorises no intrusive operation at all — see *What must not happen*.

## Before the run

1. Obtain the qualified Linux executable. The CI build publishes it as the
   artefact `build-evidence-<architecture>`, together with
   `executable-identity.txt`, which records the SHA-256 digest of the binary.
   **No such artefact exists for ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-E
   yet**: this continuation was qualified on a macOS arm64 workstation only,
   so the executable it produced is not the subject of this acceptance. Do not
   substitute it. The acceptance starts when a native CI run of the ACT branch
   publishes the artefact and its digest.

   ```sh
   # After downloading and unpacking the artefact:
   sha256sum build/ironkeeper
   # Compare with the digest in executable-identity.txt.
   ```

2. Verify the digest **before** running the binary. A digest that does not
   match means the artefact is not the qualified subject; stop.

3. Report the native library dependencies of the binary. The residual-signature
   provider links libblkid, and the presence of that link is a fact about the
   artefact, not an assumption:

   ```sh
   ldd build/ironkeeper | grep -E 'libblkid|libpcre'
   libblkid --version
   ```

   The residual-signature obligation is only answerable by a build that
   **links** the library. A build without it reports the backend as
   unavailable, and an unavailable backend is never a negative signature
   observation.

4. Choose the evidence parent directory. It must already exist; the tool
   never creates the parent and never removes anything from it.

   ```sh
   export EVIDENCE_PARENT=/root/irk-evidence
   mkdir -p "$EVIDENCE_PARENT"
   ```

## Stage A — the imported pool inventory

The host carries an imported ZFS pool. The members of that pool are
**owners** of the devices they name, and the acceptance establishes that
**positively**, one member at a time.

```sh
zpool status --json > "$EVIDENCE_PARENT/zpool-status.json"

ironkeeper device ownership --json \
  --evidence-dir "$EVIDENCE_PARENT/ownership" \
  > "$EVIDENCE_PARENT/ownership.json"
```

Check, for **each** member the pool publishes:

* the member resolves to a device of this host, and the device number the
  report names is the device number the kernel names
  (`/sys/class/block/<name>/dev`);
* the member is published as a **member of the imported pool**, not as a
  residual label: the pool membership is read from the ZFS subsystem
  through procfs, and it is an *active* answer, not an on-disk signature;
* the registration the report publishes is the registration the kernel states
  for that device (`diskseq`);
* every member that the pool publishes is **either** bound positively
  **or** reported as unresolved with its conservative blockers. A member
  whose path cannot be resolved must not be reported as a member of
  something else, and must not be dropped.

A member published through a `devid` alias is a **path association**, not a
proven persistent membership. The report must say so, and the acceptance
records which members are positively bound and which are path associations.

## Stage B — the known active consumers

The host's active consumers are established from the **kernel's own**
interfaces and compared with what the report says.

```sh
lsblk -o NAME,TYPE,SIZE,MODEL,SERIAL,HOLDOUT --json > "$EVIDENCE_PARENT/lsblk.json"

# The device-mapper and MD stacks the kernel reports.
dmsetup ls --tree > "$EVIDENCE_PARENT/dmsetup.txt" 2>&1 || true
cat /proc/mdstat > "$EVIDENCE_PARENT/mdstat.txt" 2>&1 || true

# The swap inventory and the mount namespaces.
cat /proc/swaps > "$EVIDENCE_PARENT/swaps.txt"
findmnt -J > "$EVIDENCE_PARENT/mounts.json" 2>&1 || true
```

Check:

* every device-mapper mapping, MD array, swap area and mounted filesystem of
  the host is accounted for by the report, with the same device number and
  the same relationship kind;
* the report's `block_dependencies` traversal reaches the transitive
  consumers — a consumer of a partition is a consumer of the whole disk, and
  a consumer of a device-mapper mapping is a consumer of its backing device;
* the **raw consumers** — the processes that hold a block device open
  themselves, which the kernel block graph does not name — are listed where
  the operator knows of them. The raw-consumer provider enumerates procfs
  and reads the device number of each descriptor, so a process holding the
  device appears as a named consumer with its process id and command.

## Stage C — the unowned candidates and the indeterminate ones

The acceptance separates two things the report must never merge:

* an **unowned candidate** — a device the report says nothing holds;
* an **indeterminate candidate** — a device whose ownership could **not** be
  established, because a provider was unavailable, an observation was
  truncated, a process's descriptor inventory could not be read, or a
  namespace was not observable.

```sh
ironkeeper device ownership --json \
  --evidence-dir "$EVIDENCE_PARENT/ownership" \
  | python3 -c '
import json, sys
report = json.load(sys.stdin)
for p in report.get("providers", []):
    if p.get("outcome") != "complete":
        print(p.get("provider"), p.get("outcome"), p.get("reason", ""))
'
```

Every provider that is not `complete` is an **indeterminate** candidate, and
the reason it gives must be one the operator can check. A provider that
reports `complete` for a device nothing holds is a claim about the host that
the operator has to believe; a provider that reports `partial` is a
statement that the answer is not known.

## Stage D — the raw observations and the independent validation

The raw observations stay on the host and are **not** committed. The
acceptance preserves them and validates the reports independently of the
tool that produced them.

```sh
# The raw backend artefact is retained in the bundle and can be hashed
# independently of the collection that captured it.
sha256sum "$EVIDENCE_PARENT"/ownership/*/zfs-status.json
```

The manifest of the bundle carries its own digest of the artefact, computed
by the bundle writer over the bytes it wrote. The two digests must agree.
A digest that disagrees means the artefact was replaced after the
collection — which is exactly what the check exists to catch.

```sh
# Every public JSON document validates against the schema of the
# qualified build.
for f in "$EVIDENCE_PARENT"/ownership.json "$EVIDENCE_PARENT"/ownership/*/*.json; do
  check-jsonschema --schemafile schemas/v1/observation.schema.json "$f" || exit 1
done
```

## What must **not** happen

* No self-test may be started, aborted or modified.
* No surface read may be initiated.
* No disk may be qualified, admitted, retired or erased.
* No pool may be created, imported, exported, renamed or destroyed.
* No device may be detached or reset.
* No maintenance window may be written, and no service may be stopped.
* No Proxmox configuration may be changed.

This procedure establishes **who holds the devices**. It authorises no
operation on them.

## The supported operational threat model

The acceptance is meaningful only against the threat model this build
actually supports. It is stated here so that a reader of the report knows
what a `complete` answer does and does not mean.

**What is established.**

* The **kernel's exclusive claim** on the opened descriptor excludes the
  device's other users while the descriptor is held. This is the only
  exclusion of an *external* consumer this build establishes. It is **not** a
  universal exclusion: it excludes a consumer that would have to open the
  device, and says nothing about one that already holds it open elsewhere.
* The **admission reservation** coordinates *this programme's own
  invocations*: two Ironkeeper runs cannot work on the same medium at the
  same time. The reservation binds the **whole disk** as the observed
  canonical dependency graph attributed it, so a partition and its disk
  resolve to the same reservation, and a subject whose parent attribution the
  graph could not resolve is **refused** rather than guessed at. The
  reservation file is **kept** after release, so every invocation locks the
  same inode; the lock directory comes from the trusted environment
  (`IRONKEEPER_STATE_ROOT`, default `/var/lib/ironkeeper`), is verified to be
  a directory owned by the invoking user and not writable by group or other,
  and the reservation is **mandatory** for every guarded operation.

**What is not established.**

* A process that never opens the device is **not** excluded by the
  kernel's claim.
* A process that never looks at the lock file is **not** excluded by the
  reservation. Neither the claim nor the reservation is a universal exclusion
  of unrelated raw consumers.
* The **operator's** exclusion of other consumers — stopping a service, for
  example — is outside this build entirely.
* A **completed** raw-consumer observation is a point-in-time view of a
  moving host. It does not establish that a device has no consumer.
* The raw-consumer provider excludes the **exact descriptors this invocation
  opened**, and only those. Another descriptor in the same process on the same
  device — an unrelated open, a leaked handle, another subsystem reading it —
  is reported as a consumer and blocks.

**The consequence.** An operation whose safety depends on excluding a
consumer this build cannot reach stays **unavailable**. The operator's
declaration of intent through a maintenance scope document is not an
exclusion, and the report must never be read as one.

## Live acceptance criteria

* Every member of the imported pool is accounted for: positively bound, or
  unresolved with its conservative blockers. No member is dropped and none
  is attributed to another device.
* The active consumers the kernel reports — mappings, arrays, swap areas,
  mounts — are all accounted for with the same device numbers and the same
  relationship kinds.
* The known raw consumers of the selected devices are named.
* Every device is classified as an unowned candidate or an indeterminate
  candidate, and never as both and never as neither.
* Every provider that is not `complete` gives a reason the operator can
  check against the host.
* The raw backend artefact is retained in the bundle, and its digest agrees
  with the manifest's independently computed digest.
* Every public JSON document validates against the schema of the qualified
  build.
* The report states the scope it was made from — `host` or `test-fixture` —
  and the operator confirms it is `host`.
* **No unauthorised storage operation occurred.**

## Recording the result

The observations stay **outside** the public repository. Only a sanitised
summary may be committed: the counts, the classifications and the verdicts,
never the serials, the WWNs, the host names, the pool names or the raw
captures.

The summary must state, for each stage, whether it ran, and it must record
any stage that did **not** run as not run. A green verdict that permits a
stage that was skipped is not a result.

