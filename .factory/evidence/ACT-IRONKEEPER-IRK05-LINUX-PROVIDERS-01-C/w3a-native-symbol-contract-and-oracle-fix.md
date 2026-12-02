# W3A — the libblkid symbol contract as the library really names it, and the CI oracle that could not see it

## What the published native job did

At the published tip `10db553…`, run `46835339330` (ci #122) the two
`libblkid provider (${arch})` jobs reached a terminal conclusion on the requested native runners:

```
libblkid provider (arm64)  completed failure  GitHub Actions 1000020070 [ubuntu-24.04-arm]
libblkid provider (amd64)  completed failure  GitHub Actions 1000020074 [ubuntu-24.04]
   step  5 Record the native contract before the build dependency   completed success
   step  6 Install the build dependency and the fixture producers   completed success
   step  7 Record the native contract after the build dependency    completed failure
   steps 8-13, 15 (dependency resolution, header compile, linkage verification,
           invocation-owned device allocation, the native witnesses, the
           mandatory-mode refusal)                              completed skipped
   step 14 Release the invocation-owned device                      completed success
```

The consequence matters more than the red mark: **the whole native witness set was skipped**, not
failed — the header compile, the linkage read-back and the producer-created fixtures never ran.
Steps 5 and 6 succeeding means the runner really does have the runtime `libblkid.so.1` and installs
`libblkid-dev`, `e2fsprogs`, `util-linux`, `lvm2`, `mdadm`, `pkg-config` successfully.

## The defect is in the observation, not in the provider

Step 7 recorded the contract with:

```sh
nm -D --defined-only "${runtime}" |
  grep -E 'blkid_(new_probe|…|do_wipe|wipe_all)$' | …
```

under `set -euo pipefail`. A shared library's dynamic symbol table names each symbol **with its
version tag**, so the line ends with the tag rather than with the symbol name and the `$`-anchored
pattern matches nothing; `grep` exits 1 and the pipeline fails the step. Everything downstream is
then skipped. The library was offering the entry points all along.

## Where that was established, and how

Read-only observation on the operator's Linux host (x86_64, runtime library present, no development
package — `pkg-config: command not found`, which is itself the W3A "a host with the runtime library
and no header cannot build this provider" case, now observed rather than asserted):

```
runtime=[/lib/x86_64-linux-gnu/libblkid.so.1]      arch=[x86_64]
nm -D --defined-only "$runtime" | grep blkid_ | head -6
  000000000000cb30 T blkid_dev_devname@@BLKID_1.0
  000000000000eae0 T blkid_devno_to_devname@@BLKID_1.0
  …
anchored pattern as written in ci.yml -> 0 matches
version-tolerant form (awk last field, strip @-suffix, ^…$) -> 15 matches
  blkid_do_safeprobe, blkid_do_wipe, blkid_get_library_version, blkid_new_probe, blkid_wipe_all …
```

A synthetic-input control separates the pattern from the host: on the same five-line `nm` output
the old pattern yields **0** matches and the corrected pattern yields **3**. So the failure is
attributable to the pattern with the host ruled out.

## The correction (`6297e7d`)

`ci.yml` now strips the version tag before matching, records the tagged form as part of the contract
(`native-contract-symbol-form.txt`), and states how many of the 15 named entry points the library
offers. The pattern is anchored at the start of the stripped name, so an unexpected symbol cannot
slip through, and `grep` exiting 1 when nothing matches is kept deliberately: a library that offers
none of the named entry points must fail the step rather than proceed to a probe that would mean
nothing. No mandatory gate was weakened — the same 15 entry points and the same later assertions
about `blkid_do_wipe` / `blkid_wipe_all` being absent from the produced executable remain in force.

`YAML_OK jobs= ['build-test', 'validator-qualification', 'libblkid-qualification', 'secret-scan']`
after the edit.

## What is still not claimed

This correction makes the native witnesses *reachable*; it does not make them pass. The verdict for
the corrected run is recorded in `w4-native-ci-published-run.md` only from the terminal conclusion
of that run, and until then the W3E rows remain unexecuted.

## Terminal outcome at `519cb65`

The corrected symbol-contract step (step 7) and the corrected library-absent type-check (step 9) both
conclude **success** on `ubuntu-24.04` and `ubuntu-24.04-arm` in run `46838309916` (jobs
`143312155418`, `143312155619`), followed by success at step 10 (compile against the runner's real
`<blkid/blkid.h>`) and step 11 (linkage read-back on the produced artefact). That closes the
dependency-and-contract obligation of this workstream natively: the header exists on the runners, the
boundary compiles against it, the linked artefact passes the read-back, and the loop association the
witnesses need is allocated.

The next step, step 13 `Run the native libblkid witnesses`, fails with exit 1 on both architectures,
step 14 (release of the owned device) reports failure, and step 15 (mandatory-mode refusal of a build
without the library) is skipped. So **W3E stays open**: no producer-created fixture row has passed
natively. Full step tables, the artefact digests and the differential across `10db553` / `6297e7d` /
`519cb65` are in `w4-native-ci-published-run.md`. Nothing in this file claims W3 or W3E closure.

The second correction was itself justified by a local measurement rather than by inference, and the
measurement belongs with this record: `nim check tests/unit/all_unit_tests.nim` with no define exits 1
with 81 `Error:` lines naming seam-only identifiers such as `simulateCaptureFailure`; the same command
with `-d:ironkeeperTestSeams` and still no `-d:ironkeeperBlkid` exits 0 with zero `Error:` lines. The
step is about the absence of the **library**, and the flag set is now printed into its log so the path
under qualification is auditable.

