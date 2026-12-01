# W3 — the descriptor-bound libblkid provider, as implemented and as qualified

Subject: the branch `act/ironkeeper-device-ownership-safety-01`. The provider was
integrated in `c8b79d5`, and the three commits that follow it fix what a Linux
build would have hit first: the order of the emitted C, a duplicate declaration in
`devapi.nim` that made every Linux build of that module a redefinition error, and a
build contract that trusted the compiler's dialect defaults.

## What is now the production path

The handcrafted recogniser is gone — `src/ironkeeper/storage/ownership/signatures.nim`
does not exist on this subject, and no witness exercises it. The residual-signature
obligation runs through `metadataprobe.nim` into `storage/safety/blkidapi.nim`,
which is a thin boundary over the low-level probe of the host's own libblkid.

The boundary compiled into a Linux build with `IRK_BLKID=1`:

* binds the probe to the **already opened, already verified read-only descriptor**
  with `blkid_probe_set_device()`; `blkid_new_probe_from_filename()` is not called
  anywhere in the tree, so no pathname is resolved and no device is reopened;
* reads every return code and flag value **back from the target's header** through
  small accessors, so the module never hard-codes a `BLKID_*` number it has not
  seen on the build host;
* enumerates an ambivalent answer with the iterative probe instead of accepting one
  arbitrary winner, because the library itself refuses to choose;
* owns a worker and a semaphore so that the caller's wait has a bound, and reports
  an expired bound as **unresolved custody** — the worker is not cancelled, not
  detached, and the job token is published so the process keeps what it owns;
* never references a metadata-writing interface.

## The contract, taken from the target rather than assumed

`operator-host-read-only-recon.txt` and the two files beside it are the target's own
answers. Read-only; nothing installed or modified.

| Fact | Observed on the target |
|---|---|
| Distribution | Debian GNU/Linux 13 (trixie) |
| Installed runtime | `libblkid1:amd64 2.41-5`, `util-linux 2.41-5` |
| SONAME | `libblkid.so.1` → `libblkid.so.1.1.0` |
| Library version it reports | `libblkid 2.41.0, 18-Mar-2025` |
| Development header | absent — `libblkid-dev` is not installed |
| Build-dependency candidate | `libblkid-dev 2.41.5-0+deb13u1` |
| Entry points used, with version tags | `blkid_new_probe@@BLKID_2.15`, `blkid_probe_set_device@@BLKID_2.15`, `blkid_probe_enable_superblocks@@BLKID_2.17`, `blkid_probe_set_superblocks_flags@@BLKID_2.17`, `blkid_probe_enable_partitions@@BLKID_2.17`, `blkid_probe_set_partitions_flags@@BLKID_2.17`, `blkid_do_safeprobe@@BLKID_2.15`, `blkid_do_probe@@BLKID_2.15`, `blkid_reset_probe@@BLKID_2.15`, `blkid_probe_numof_values@@BLKID_2.15`, `blkid_probe_get_value@@BLKID_2.15`, `blkid_free_probe@@BLKID_2.15`, `blkid_get_library_version@@BLKID_1.0` |
| Writing interfaces | present in the library (`blkid_do_wipe@@BLKID_2.21`, `blkid_wipe_all@@BLKID_2_40`) and **not called** by this boundary |

## The result contract, and what each answer is allowed to mean

The library's four answers are mapped without interpretation. A negative answer is
**completeness inside the qualified detector set of that library version**, and the
version is published beside the result so that the claim cannot outlive the detector
set it was made against. Anything that did not finish is partial or unavailable, and
a boundary failure is never folded into "nothing was found".

| Library or boundary answer | Outcome the provider publishes | Provider completeness | Coverage |
|---|---|---|---|
| `BLKID_PROBE_OK` | one recognised candidate, with the library's own tags | complete | complete |
| `BLKID_PROBE_NONE` | negative **within the qualified detector set** | complete | complete |
| `BLKID_PROBE_AMBIGUOUS` | every candidate enumerated, plus a conflicting-signature blocker | complete | complete |
| `BLKID_PROBE_ERROR` (errno kept) | library error | partial | partial |
| record or channel bound reached | incomplete, recognised candidates preserved | partial | partial |
| no probe object, refused `set_device`, refused configuration, thread could not start | boundary error | unavailable | unavailable |
| execution bound expired while the worker was inside the library | unresolved, with a live job token | partial | partial |
| build does not link the library | unavailable, with a stated reason | unavailable | unavailable |

Residual metadata stays what it is: a signature recognised on the medium, never
evidence that the corresponding subsystem is active. `zfs_member`, `LVM2_member` and
`linux_raid_member` each carry an explicit blocker for exactly that reason.

## Two defects found before any Linux build was attempted, and their witnesses

`nim check` never looks inside an emitted C block, so the first defect was invisible
to every check on this workstation until the emitted text was extracted and compiled
on its own. `blkid-c-compile-witness.log` shows both sides: the reconstructed
pre-fix ordering fails with five errors naming `IRK_BLKID_THREAD_FAILED`,
`IRK_BLKID_JOB_DONE`, `IRK_BLKID_JOB_UNRESOLVED` and `IRK_BLKID_JOB_FAILED`, because
the statuses were defined below the accessors that read them; the committed ordering
compiles. The same method showed the second: the out-parameters of
`blkid_probe_get_value` are `char **` in the target header, and the locals receiving
them were `const char *`.

The second defect is a Linux-build blocker that has nothing to do with libblkid and
everything to do with why a Linux job has to exist: `devapi.nim` declared the four
ioctl-boundary procs twice, once inside the Linux branch that emits their C and again
in a second `when defined(linux)` block below it. Type-checking that module with
`-d:linux` on this workstation produced eight redefinition errors, and the same check
is clean after the fix. A macOS build cannot see this at all.

## What is witnessed, and what is not

Witnessed on this workstation:

* the focused ownership suite passes on the subject — 382 checks
  (`unit-suite-w3-subject.log`);
* a build **without** the library reports the backend absent and never negative,
  publishes its configuration as unavailable, leaves the provider and the source
  coverage unavailable, and fabricates no signature evidence;
* the production mapping from library tags to evidence category keeps the library's
  own names, treats an untagged candidate as uninterpreted rather than dropping it,
  and preserves a positive finding when a later part of the chain fails;
* the emitted C compiles as its own translation unit, and its state machine —
  framing, record bounds, ambivalent enumeration, error versus negative, boundary
  failure statuses and an expired execution bound leaving a live job — behaves as
  documented when driven through a stand-in library (`blkid-boundary-harness.log`,
  with the probe and its host stand-ins under `probes/blkid-boundary/`).

**Not** witnessed, and not claimed:

* no Linux build has linked the real `libblkid.so.1` on this subject. The operator's
  host has the runtime library but not the development header and no Nim toolchain,
  and installing either is not authorised;
* no producer-created fixture has been probed: no blank image, GPT, MBR, ext4, swap,
  LVM PV, MD metadata, ZFS label, conflicting signature, truncated read. Those need
  the authorized isolated Linux runner, with `libblkid-dev` installed there and
  disposable image-backed loop devices — never the operator's host, never a physical
  device;
* therefore `BLKID_SUBLKS_*`/`BLKID_PARTS_*` flag values on the target, the real
  detector set behind a negative answer, and the descriptor-substitution behaviour
  against a real kernel remain unqualified.

The native witnesses are W4's job: an authorized Linux runner that installs the
build dependency, builds with `IRK_BLKID=1`, runs the suites, and then probes real
fixtures. Until that runs, the disposition of this ACT stays
`PARTIAL_OWNERSHIP_SAFETY`, and the honest status of W3 is "implemented and
integrated, native qualification pending".

