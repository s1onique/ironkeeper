# Repairs

The corrections keep the architecture and the module boundaries of the
predecessor. No new subsystem was introduced, and no public contract was
changed.

## W1 - the evidence export authority

### The handle-bound filesystem authority

A new production module `src/ironkeeper/storage/fsauth.nim` owns the
handle-bound filesystem primitives. It is the only place that names the
platform constants that the Nim standard library does not export, and
it exposes exactly four operations:

| operation | purpose |
|---|---|
| `openDirectory` | open a directory with `O_DIRECTORY` and `O_NOFOLLOW` and return the **handle** |
| `mkdirAt` | create a directory **relative to a handle** |
| `openAt` | create or open a file **relative to a handle** |
| `renameAt` | publish a file **relative to a handle** |

Every operation reports the errno of a failure, so that the caller can
distinguish a **name collision** (`EEXIST`) from every other error.

`evidence.nim` was rewritten around those primitives:

* the parent directory is opened **once**, and the handle is the
  authority over it. A symbolic link in place of the parent is refused,
  because the export does not follow a link that it did not verify;
* the bundle directory is created with `mkdirat` **relative to the parent
  handle**, with mode 0700 at creation;
* the created directory is opened with `openat` and `O_DIRECTORY |
  O_NOFOLLOW`, and that handle owns the bundle;
* every artefact is created with `openat` **relative to the bundle
  handle**, with `O_EXCL` and `O_NOFOLLOW` and mode 0600 at creation.
  The pathname of the bundle is never used to open a file;
* a write failure **and** a close failure are both reported.

The pre/post pathname comparison of the parent is gone. The authority is
the handle, and the handle cannot be redirected by a replacement of a
pathname.

### The bounded collision retry

The retry now happens **only** on `EEXIST`, and it is bounded by
`MaxDirectoryCollisions` (32). Every other errno is propagated to the
caller as an `IOError` that names the errno. The loop is no longer
capable of running forever.

### The validated and atomically published manifest

The manifest is now validated against `schemas/v1/evidence.schema.json`
through the production validator **before** it is written. It is written
under the temporary name `.manifest.json.partial` and published by an
atomic `renameat` inside the owned directory. The published name
therefore never refers to a partially written manifest, and the manifest
can never precede the completion of its own publication.

### What is not claimed

The bundle is **not crash durable**: no `fsync` of the directory is
performed. The module says so, and the receipt does not claim it.

## W2 - the process execution deadline authority

### The bounded launch handshake

The launch-status pipe is now read through a `poll` that is bound by
the deadline of the invocation. `EINTR` is handled distinctly from a
permanent `poll` or `read` failure. A handshake that does not complete
within its bound terminates the child, reaps it under a bound, and
reports `eoTimedOut` or `eoLaunchFailed` with the message that says so.

### The bounded reaping

The blocking `waitpid(pid, status, 0)` is **gone**. Every reaping
attempt is a `waitpid(..., WNOHANG)` inside a bounded loop, and an
unresolved child is reported as unresolved (`unreaped = true`) instead
of being waited for a second time. The `SIGKILL` is a request; the
result never claims a successful termination because a signal was
requested.

The `reapChild` helper is also the **controlled syscall seam**: when the
seam `simulateUnreapableChild` is set, the kernel is not asked at all,
so the boundedness of the path can be witnessed without inducing
uninterruptible I/O on real storage. Two further seams exist for the
same reason: `simulateSlowLaunch` (the child delays its `execve`, so
the handshake stays open) and `simulateCaptureFailure` (the capture of
the streams fails as a failing `poll` would report it). None of them is
ever set by a production code path.

### The capture failure in the authoritative outcome

`collect.nim` now consults `exec.ioFailed` and marks the acquisition
incomplete. The **process** outcome and the **capture** outcome are kept
apart: the process may have exited with zero, and the capture of its
output still failed.

## W3 - the single continuation authority

`cli/storage.nim` now carries one `Continuation` value instead of a
`changed` flag. The conditions that refuse it are:

* a refused attribution (an identity check before or after an
  invocation, or a contradictory tool-reported identity);
* a changed or missing device;
* an incomplete rediscovery;
* an unresolved process ownership (`unreaped`);
* a contradictory tool-reported identity.

The capacity command runs only when the continuation is allowed, so a
refused attribution prevents every subsequent active command. The
existing serial-contradiction witness carries the same assertion now.

### The reconciliation of the tool-reported identity

A new production module `src/ironkeeper/storage/toolidentity.nim`
reconciles the identifiers that the tool reported against the identity of
the selected device:

* the serial number is compared with the protocol-appropriate
  normalisation (case and whitespace insensitive), and the original
  value is preserved;
* a world-wide name is compared with the normalisation of **its own**
  representation (the `naa.` prefix, the `0x` prefix and the bare
  digits denote the same identifier);
* a **contradiction** is a refusal. A serial number that agrees does
  not rescue a persistent identifier that disagrees.

## W4 - the acquisition completeness authority

`acquisition.nim` now derives the completeness from the mandatory
coverage:

* `require` makes the result **incomplete** immediately, so a
  requirement that is never fulfilled cannot leave a complete
  acquisition behind;
* `obtained` **recomputes** the completeness from the coverage: the
  result is complete only when every declared mandatory observation was
  obtained and no explicit failure was recorded;
* an explicit failure or a contradiction is **sticky**: `missing`,
  `contradicted`, `refuseAttribution` and `incomplete` set the sticky
  flag, and a later successful observation of the same name does not
  restore the completeness.

`collect.nim` now also refuses completeness for:

* a signalled execution;
* a nonzero exit of the capacity tool, even when it produced JSON;
* a failed capture;
* an unresolved process;
* a kernel/device capacity disagreement, which is a contradiction
  between two normalised observations under ADR-0011;
* a `smartctl` exit status that carries a failure bit. A status that
  carries **only** the failing-status bit is a device-reported health
  observation and does not break the coverage: a failing disk may
  accompany a complete acquisition.

## W5 - the normalisation consumers and the identifier namespaces

### The numeric authority

`addNumber` in `smartnorm.nim` now reads a number through the
companion-aware reader, so that no counter bypasses the comparison with
its `KEY_s` and `KEY_le` companions. A string that is not a decimal
literal is reported as an **invalid** observation and never becomes
observed numeric telemetry. The exact decimal representation of a value
is preserved digit by digit; the new `isDecimalText` in
`json/exactdecimal.nim` validates the representation and does not
convert the value.

### The invocation of the tool

The qualified invocation remains `smartctl -x --json=o DEVICE`. The
production build does **not** claim that `--json=ov` is qualified. The
documentation of `smartfields.nim` said that the companions arrive with
`--json=ov`; that statement was corrected, and the module now states
that it does not rely on the companions being present.

### The identifier namespaces

A new production module `src/ironkeeper/storage/identifierforms.nim`
owns the protocol-specific representation of an identifier:

| kind | representation |
|---|---|
| SCSI logical-unit WWN | 16 hexadecimal digits (32 for the extended NAA formats) |
| ATA WWN | 16 hexadecimal digits, with an optional `0x` prefix |
| NVMe EUI-64 | 16 hexadecimal digits |
| NVMe NGUID | 32 hexadecimal digits |
| NVMe UUID | the canonical 8-4-4-4-12 form |

`identity.nim` uses it:

* the kind of a world-wide name is decided by the **protocol** of the
  device, not by the length of the text. A SCSI device reports a SCSI
  WWN, an ATA device reports an ATA WWN, and the `wwid` of an NVMe
  device names the **namespace**, not a logical unit;
* the NVMe namespace identifiers are classified by their own
  representation. An EUI-64 is not an NGUID, and neither of them is a
  UUID. An observation that does not satisfy its representation names
  nothing and is reported as a conflict;
* `isUsableWwn` no longer accepts "at least eight hexadecimal digits".
  A usable world-wide name satisfies the representation of its protocol,
  and the all-zero sentinel names nothing.

No durable registry, no multipath management and no enrolment were
implemented; the ACT does not authorise them.
