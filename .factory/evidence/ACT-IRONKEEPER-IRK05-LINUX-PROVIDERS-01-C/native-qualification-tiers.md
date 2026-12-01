# Native qualification tiers

Five kinds of evidence exist in this project, and the failure mode they invite is
substitution: a run of one kind being reported as if it were another. Each tier
below states what it can support and what it must never be used to support. The
status column is the state at the time of writing; it is not a claim that a tier
has been satisfied.

| Tier | What the fixture is | What it can support | What it must never be used to support | Status |
| --- | --- | --- | --- | --- |
| **1. Synthetic document qualification** | Hand-written documents and hand-built values fed to decoders, mappers and eligibility logic | That this project's parsing, mapping, coverage arithmetic and refusal logic agree with its own contracts | That any real producer emits those documents, that any kernel behaves as modelled, or that any signature exists on any medium | **Executed.** The unit and contract suites, including the ZFS document/membership witnesses and the libblkid absence-and-refusal suite |
| **2. Real producer-generated fixtures** | Disposable image files written by `mkfs.ext4`, `mkswap`, `sfdisk`, `pvcreate`, then probed by the **linked** libblkid through a descriptor | That the library recognises what a real producer wrote, and that this project's mapping agrees with the library's answer | Any statement about a physical device, a real pool, or the operator's host | **Prepared, never executed.** The `libblkid-qualification` job in `.github/workflows/ci.yml` (amd64, arm64) |
| **3. Native kernel execution** | A loop association this invocation owns, plus expectations read from kernel interfaces: sysfs `dev`, `uevent` `DISKSEQ`, queue block sizes, capacity | That the device-number and geometry decoders agree with what the kernel reports, and that the owned association is torn down within a bound | That any signature or pool exists; it deliberately probes no filesystem at all | **Prepared, never executed.** `kernel-qualification.yml` (amd64, arm64). Its cleanup oracle has been corrected and harness-witnessed (tier 1 evidence about the oracle, not tier 3 evidence about a kernel) |
| **4. Real imported-pool observation** | Reading an operator host's already-imported pools and their own property output, read-only | That the ZFS provider's documents and identity joins correspond to a real imported pool, including the `devid`/GUID vocabulary question | Any active operation, any mutation, any claim about health; it is an observation of one host at one instant | **Partially captured.** Build/library facts for that host are committed; the bounded read-only ZFS property capture is not yet inspected and decided, so W2B remains open |
| **5. Operator-host acceptance** | The operator's own acceptance of results obtained on their hardware | That the product has been accepted against real SAS devices in the real environment | Nothing — it is the only tier that can close acceptance | **Not started.** Requires tiers 2–4 executed with recorded run ids, then the operator's decision |

## The substitutions to refuse

- A tier-1 pass reported as native qualification. This project has already been
  bitten by exactly that, which is why the native suites report `not-executed`
  rather than silently passing.
- A tier-2 pass reported as tier 3. The libblkid job deliberately allocates no
  block device: probing an image's descriptor answers the detector question, not
  the kernel-interface question.
- A tier-3 pass reported as tier 4. A loop device is a synthetic association; it
  says nothing about an imported pool.
- A tier-4 capture reported as acceptance. Reading a host is not operating it, and
  the operator's acceptance is a separate decision.
- Any of tiers 2–4 reported as executed when the job never ran. The workflow files
  parse and their run blocks pass `bash -n`; that is a statement about YAML, not a
  qualification, and no run id exists for any of them.

## What closing tiers 2 and 3 needs

Publication of the branch so the prepared jobs can run on authorized GitHub-hosted
Linux runners (`git push -u origin act/ironkeeper-device-ownership-safety-01`), and
then reading their terminal results — job ids, artifacts and logs — rather than a
wrapper exit code. Neither tier needs a workstation VM, emulation or a change to
the operator host, and none of them should be satisfied by any of those.
