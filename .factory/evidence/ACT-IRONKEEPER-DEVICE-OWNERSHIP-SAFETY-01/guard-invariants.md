# The invocation-scoped guard

The guard is the only boundary that owns a descriptor and an
operation-specific authority. It is internal: no public command returns a
guard token, and no public document can be replayed as one.

## The ten conditions

`acquireGuard` establishes, in one scope:

1. an explicit operator intent;
2. an applicable policy version;
3. an operation that actually requires a guard;
4. no unresolved prior probe execution;
5. a usable, authoritative identity;
6. complete mandatory ownership evidence;
7. no positive ownership blocker;
8. a successful exclusive acquisition whose refusal is classified by its
   actual meaning;
9. a verified opened device registration;
10. a post-acquisition ownership revalidation.

## The verification of the opened descriptor

The descriptor is inspected with `fstat`, the native major/minor
extraction, `BLKGETDISKSEQ` and `BLKGETSIZE64`. It must name the **same
registration** as the selected record: the same device number *and* the
same disk sequence number.

* A regular file, a character device, a directory or an unexpectedly
  substituted block device is refused.
* Major/minor equality alone is never sufficient: the kernel reuses
  device numbers.
* When the kernel does not support the disk sequence number, the handle
  is refused and the intrusive policy stays indeterminate.

The ioctl numbers and the major/minor extraction come from the **target
platform's own headers** through a minimal C shim, exactly as the open
flags of the filesystem authority do. A hardcoded numeric ioctl constant
would be wrong on at least one of the supported architectures.

## The exclusive acquisition

`O_EXCL` is used only here, where an explicit guarded acquisition is
authorised. The refusal is classified:

* `EBUSY` — positive conflicting-claim evidence, and the decision is
  `denied`;
* any other failure — `indeterminate`. A permission failure does not prove
  that somebody else owns the device.

The exclusive acquisition is **not** a universal lock. It does not
establish that every existing nonexclusive user has disappeared, it does
not establish that future nonexclusive or remote activity is impossible,
and it does not replace maintenance coordination.

## The lifecycle

The handle is a reference type with a destructor. A copy of the handle
shares one descriptor, so the descriptor is closed exactly once, by
exactly one owner. The descriptor carries `O_CLOEXEC`, so it cannot leak
into a child process. The handle is never serialised and never escapes
through ordinary JSON output.

## The revalidation

`revalidate` is called **after** the acquisition. A guard whose ownership
changed afterwards is revoked: the descriptor is closed and the authority
ends. The ownership may change between the evaluation and the acquisition,
and the preflight of an earlier invocation can never authorise a later
operation.
