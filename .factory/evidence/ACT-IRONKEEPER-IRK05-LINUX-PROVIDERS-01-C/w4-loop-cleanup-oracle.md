# The loop teardown oracle

Status category: **executed harness** (stubbed loopdev) running the oracle text read
from the production workflow. No real loop device was involved; see the limitation
at the end.

## The defect

The cleanup step of `kernel-qualification.yml` judged this after detaching:

```sh
if [ -b "${device}" ]; then
  echo "cleanup qualification failed: ${device} is still present after the detach" >&2
  exit 1
fi
```

A persistent `/dev/loopN` node is not a leaked association: the node belongs to the
kernel and the device manager, and it normally outlives the association that used
it. The invocation owns the *association*, so this gate could fail a correct
teardown — and a gate that fails correct behaviour pressures the next change
Towards deleting device nodes the invocation has no authority over.

## The corrected oracle

1. Before detaching, the backing file must resolve to the image this invocation
   created; otherwise the job fails and detaching is refused. Unchanged.
2. `losetup --detach` is issued for that one device only.
3. A **bounded** interval (10 s) observes the loop listing: it must stop carrying
   this device, and if it does not, the job fails naming the elapsed bound.
4. An **independent second read** then asks the device for its `BACK-FILE`; that
   must now fail. A stale or cached listing cannot carry the oracle on its own.
5. A persistent node is recorded as a note, never judged.
6. The final listing must not reference this invocation's image at all, so a
   leaked association reappearing under a different loop index is still caught.

## What was executed, and how

The cleanup step's own text was extracted from the workflow (66 corrected lines
against 23 previous lines) and run against stub `losetup` and `sudo`. One
substitution was made and is stated here rather than hidden: `[ -b ]` became
`[ -e ]`, because macOS offers no block nodes to test. No oracle predicate was
changed. Transcript: `loop-cleanup-oracle-harness.log`.

| Scenario | Oracle | Exit | Observed |
| --- | --- | --- | --- |
| Correct teardown, association gone, node persists | corrected | **0** | `cleanup qualified: the owned association is gone after 0s`, then `note: … remains as a device node; a persistent loop node is not a leaked association` |
| The same correct teardown | **previous** | **1** | `cleanup qualification failed: … is still present after the detach` |
| Detach issued, association never disappears | corrected | 1 | `still reports an association after 10s` — the bound fails the job rather than hanging it |
| Listing stops carrying the device, but the device still reports a backing file | corrected | 1 | `still reports backing file …` — the second read is load-bearing |
| Backing file belongs to another owner | corrected | 1 | `ownership is unresolved and detaching it is refused` |

Row two is the witness that the correction was needed: the previous oracle failed
a teardown that had in fact succeeded. Row four shows the new oracle is not
vacuous — it catches a state that a listing-only check would pass.

## Limitation

The harness proves the *oracle logic*: the workflow's own commands, the bound, the
refusal to touch an unowned device and the two independent reads. It does not
prove real loop-device behaviour — kernel allocation, node persistence and detach
latency — which needs the Linux runners. `kernel-qualification.yml` is configured
for `ubuntu-24.04` (amd64) and `ubuntu-24.04-arm` (arm64), and it has never run:
branch publication has been unavailable, so no run id exists.

## Superseded by the published run

`kernel-qualification.yml` has since run on both architectures at every commit: `46614039997`
(`main`), `46835339410`, `46836980256`, `46838309901` — all failure. Device allocation, allocation-
identity verification and the independent fixture expectations succeed; the device-handle witness step
fails and the owned-cleanup step then reports failure. The corrected teardown oracle has therefore
never been observed passing natively, and the reason for the witness failure needs an authenticated
log read. Facts in `w4-native-ci-published-run.md`.

