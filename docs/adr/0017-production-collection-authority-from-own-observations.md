# ADR-0017 — The authority of a collection pass comes from its own observations

**Status:** accepted
**Date:** 2026-11-30
**Epic:** IRK-05
**ACT:** ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01

## Context

ADR-0016 gave a collection pass an issued identity and made replay of a stale
pass a refusal. The request that starts a collection still carried the
conclusions of that collection: a kernel name, a registration, the confidence of
a persistent identity, a map from path to device number, extra provider results,
extra coverage claims, extra blockers and extra findings. The preflight command
of the CLI assembled those from a device record it had selected itself and handed
them to the collector. A caller could therefore state what a collection was
required to conclude, and the collector had no way to tell a stated conclusion
from an observed one. A second identity subsystem (`subjectidentity.nim`) had
started to grow beside the accepted discovery and identity implementation, which
would have made identifier normalisation and uniqueness a duplicated authority.

## Decision

* `CollectionRequest` carries **selection and operation parameters only**: the
  subject to observe, the providers the operation undertakes, the roots to
  observe them at, and the operator's authorisation of the bounded active probe.
  It carries no identity, no registration, no confidence, no path map and no
  evidence of any kind.
* The pass **establishes its own selected identity**. It discovers the inventory
  at the roots it reads, reconciles it with `storage/identity.nim`, and publishes
  the kernel name, the registration and the confidence of that observation. The
  caller is never asked about a device it did not observe, and the accepted
  discovery and identity implementation is the only identity authority in the
  tree: `subjectidentity.nim` is removed rather than kept as a parallel
  subsystem.
* Registration authority is what the kernel states for the observed device
  (`diskseq`), read by the pass. A device with no stated registration is a
  refusal, never an empty observation. The subject is resolved again **inside**
  the interval of the pass, and a registration that changed between the
  resolution that began the pass and the observation of the pass is a
  substitution and refuses the pass.
* Provider execution, evidence generation, completeness evaluation and blocker
  derivation belong to the pass. Synthetic roots, substituted backends, published
  fixture identities and additional provider contributions exist only behind the
  compile-time test seam of ADR-0011: a build without `ironkeeperTestSeams` does
  not compile those fields at all, which is what makes the boundary a property of
  the artefact rather than a property of a code review.
* The bounded metadata probe is an **operator authorisation**, not a contribution.
  `ProbeRequest` says only that the operator allowed the active read; the pass
  performs it in `metadataprobe.nim` over the descriptor of the device it
  resolved, and verifies that descriptor against the device number, the
  registration and the geometry the pass itself observed before a single byte is
  read. A probe that completes still leaves absence of a signature unsupported
  until the residual-signature provider is qualified.
* One device-number authority serves every ownership provider: the native
  `major()`, `minor()` and - in fixtures only - `makedev()` of
  `storage/safety/devapi.nim`. A hand-written mask or shift of a `dev_t` is not
  permitted anywhere in the ownership tree, because the layout of `dev_t` is a
  property of the target C ABI and not of this source.

## Consequences

* A witness changes what a host states - a fixture sysfs tree, a `zpool`
  executable, a synthetic node - and never what a pass concludes. A test that
  wants a different conclusion has to change the host.
* The absence of caller authority in production is witnessed by the compiler: the
  production type-check (`nim check` and `tools/build.sh` without the seam
  definition) compiles a request of exactly four fields.
* The native device-number ABI must be qualified on native Linux `amd64` and
  `arm64`; a non-Linux host cannot state a Linux kernel `dev_t` honestly, so the
  extended fixture set for majors and minors, including minor 4096 and above, is
  compiled only on Linux.
* Replacing a caller's assertion with an observation moves work into the pass:
  the pass now discovers, reconciles and re-observes, and an unobservable subject
  is a refusal rather than a report.
