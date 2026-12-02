# The production build gate for the libblkid backend

Status category: **executed witness of the build gate**; no native libblkid
behaviour is claimed here.

## The defect this closes

`nimble build` runs `tools/build.sh`, and until now that script never applied the
native contract that `ironkeeper.nimble` defines behind `IRK_BLKID=1`. The
defect was invisible to every existing witness: the test binary could be built
with the library and pass, while the **shipped** executable was compiled with the
provider silently absent. Such an artefact would then report "backend
unavailable" on a host that does have libblkid, i.e. a fact about the build line
would be published as a fact about the machine.

## What was executed, and how

The script was driven on this macOS workstation with a stub toolchain
(`NIM=` a script that prints the arguments it received and creates the `-o`
target; stubs for `uname`, `pkg-config`, `ldd`, `nm`), so that the flag
composition and the read-back logic could be observed without pretending to have
a Linux host. Full transcript: `build-gate-blkid-scenarios.log`.

| Scenario | Observed |
| --- | --- |
| default build, `IRK_BLKID` unset | exit 0, five compiler invocations, **zero** carrying a blkid flag — the ordinary build is unchanged |
| `IRK_BLKID=1` on this non-Linux host | exit 1 **before any compilation** (zero invocations): "the libblkid boundary is Linux-only" |
| `IRK_BLKID=1` on a Linux-like host | exit 0, all **five** invocations carry `--define:ironkeeperBlkid --passC:-D_GNU_SOURCE --passC:-pthread --passL:-pthread --passL:-lblkid` plus the header flag, and both application artefacts pass the read-back |
| NEGATIVE CONTROL — artefact that does not resolve `libblkid.so.1` | exit 1: "build/ironkeeper does not resolve libblkid.so.1 although IRK_BLKID=1 was requested" |
| NEGATIVE CONTROL — artefact that references `blkid_do_wipe` | exit 1, naming the symbol: "U blkid_do_wipe" |

The last two rows are what make the gate non-vacuous: the linkage check fails when
the linkage is absent, and the writing-interface check fails when a writing
interface is referenced. Neither check was weakened to obtain a pass.

## What remains unproven here

The Linux-like scenario exercised the **flags and the checks**, not a real
compile. A real `clang` invocation against a real `<blkid/blkid.h>`, and a real
`ldd`/`nm` reading of a real artefact, require the Linux qualification job, which
has been added to `.github/workflows/ci.yml` but has never run: branch
publication has been unavailable. No native libblkid fixture has been executed and
no run id exists.

## Superseded by the published run

The job has since run on `ubuntu-24.04` and `ubuntu-24.04-arm`. The `ldd`/`nm` read-back of the real
artefact now passes on both architectures (run `46838309916`, jobs `143312155418` / `143312155619`):
`libblkid.so.1` present, zero references to the metadata-writing interfaces. The producer-created
fixture witnesses still fail, so no native fixture row has passed. Facts in
`w4-native-ci-published-run.md`; the paragraph above is the point-in-time record.

