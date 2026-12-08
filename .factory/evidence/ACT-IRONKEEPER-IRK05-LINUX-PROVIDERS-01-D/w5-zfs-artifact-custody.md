# W5 — The ZFS artifact custody

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## The gap that was closed

The collection pass published the SHA-256 digest of the bytes the qualified
`zpool status --json` invocation produced, and the digest travelled with the
provider result:

```
version = version & " sha256:" & status.artifactDigest
```

But the **bytes themselves were retained nowhere**. This was established by
reading the production path, not by assumption:

```
$ grep -rn 'zpool' src/ironkeeper/cli/ownership.nim src/ironkeeper/storage/evidence.nim
(no output)
```

The raw backend output reached neither the evidence bundle nor the manifest.
A digest over bytes that nobody can obtain is a **claim**, not a check: a
reader had nothing to hash and nothing to compare.

## The custody path, end to end

Each step below was verified by reading the production source at the
commit that carries it.

**1. The observation captures the bytes.**
`src/ironkeeper/storage/ownership/zfsstatus.nim:384`

```nim
result.artifact = status.exec.stdout
```

The new `artifact*: string` field on `ZfsStatusObservation` carries the bytes
**exactly as the qualified invocation produced them** — not a
re-serialisation of the decoded document, which would describe this
project's interpretation rather than the artifact.

**2. The pass retains them with the evidence.**
`src/ironkeeper/storage/ownership/collect.nim:913`

```nim
result.rawArtifacts.add OwnershipArtifact(
  name: "zfs-status.json", backend: "zpool status --json",
  content: status.artifact, digest: status.artifactDigest,
  toolVersion: status.toolVersion)
```

The new exported type `OwnershipArtifact{name, backend, content, digest,
toolVersion}` and the new `rawArtifacts*: seq[OwnershipArtifact]` field on
`OwnershipReport` carry them.

The artefact is documented as **not authority**: it is the raw output of a
backend, and what it means is decided by the pass that read it. It is
carried so that the bundle can retain it, not so that a consumer can
interpret it.

**3. The invocation-owned bundle retains it.**
`src/ironkeeper/cli/ownership.nim:269`

```nim
for artifact in ownership.rawArtifacts:
  artifacts.add EvidenceArtifact(name: artifact.name,
    content: artifact.content, kind: "raw_backend_output",
    tool: artifact.backend, outcome: "captured", ...)
```

**4. The bundle writes the file and records an independently computed
digest.**
`src/ironkeeper/storage/evidence.nim:399` and `:405`

```nim
if not writeExclusiveAt(bundleFd, a.name, a.content): ...
entry["sha256"] = newJString(sha256Hex(a.content))
```

The manifest's digest is computed by the **bundle writer** over the bytes it
wrote — not copied from the pass. So a reader retrieves the artefact from
the bundle, hashes it, and compares it with the digest the collection pass
published. That is an independent check, and it is the one the ACT asks
for.

**No content-addressed storage service was created.** The bundle holds the
bytes and the manifest names them; the artefact travels as an ordinary
evidence artefact.

## The independent expected-digest witness

The ACT asked for more than "two different inputs produce two different
digests" — that only proves the digest is *a* function of the input, not
that it is the *right* function. Three witnesses were added:

```
ok   the digest of the empty artifact is the expected value
ok   the observation digest is the digest of the retained artifact
ok   the retained artifact is the bytes the backend produced
```

The first compares the SHA-256 of the empty string against the **published
constant**:

```
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
```

The second recomputes the digest over the retained bytes. The third
establishes that the retained bytes are the document the producer wrote.

## The local result

```
ok   storage-zfs-real-interface (261 checks, 1741 ms)
ok   unit-suites
exit 0
```

The ZFS suite rose from 258 to 261 checks.

## What was preserved

* The existing **OpenZFS document decoder** (`zfsdocument.nim`) and the
  **conservative path-association semantics** (`zfsmembership.nim`) were not
  modified.
* No second persistent identity subsystem was introduced. The recorded
  `devid` is still read as the udev by-id **alias** it is, never as a
  world-wide name: `zfsmembership.nim` reads it as an alias, and a member
  published that way stays a path association with its conservative
  blockers.

## The native ZFS qualification remains pending

`NATIVE_ZFS_QUALIFICATION_PENDING` is retained.

This host has no ZFS kernel module, no imported pool and no authorised
ZFS-capable runner. The native ZFS witnesses must be executed **only** in
an authorised ZFS-capable qualification environment, and **no pool may be
created or modified on the operator's Proxmox host**.

The precise missing environment prerequisite is:

* a Linux runner with the **OpenZFS kernel module loaded**;
* an **imported pool** whose members resolve to real devices;
* the `zpool` utility of a version whose `zpool status --json` speaks the
  qualified interface (`zpool`, major 0, minor 1).

This continuation did not create that environment and must not.

## What is still owed in W5

The qualified production paths for the imported-pool cases — whole-device
members, partition members and parent propagation, a qualified empty
imported-pool inventory, a ZFS subsystem that is unavailable or
unobservable, unknown or incomplete topology, path replacement, and missing
or contradictory persistent identity — and the qualification of the mapping
of the recorded `devid` into the accepted identity vocabulary.

Several of these are already witnessed by the existing unit suite, but the
mapping qualification and the native run belong to the authorised native
environment and to the final qualification item.
