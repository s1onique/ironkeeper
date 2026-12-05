# W4 round 6 — two hard results, and the real reason the crash was unobservable

Runs were read while the API budget lasted; `cbe8b82` could not be read.

## Result 1 — the teardown fix is durable (confirmed twice more)

`kernel-qualification` concluded **success** at `945ae3a` (run `47572361051`) and
again at `0057a47` (run `47572911706`). The oracle correction is therefore confirmed
across three subjects and two architectures, not a single lucky run.

## Result 2 — the descriptor guard did NOT fix the SIGSEGV (hypothesis disproven)

At `0057a47` the libblkid job still fails identically on both architectures:

```
libblkid witnesses failed exit=139 missing=[^ok   storage-blkid-native
  ^blkid-fixture lvm-pv: outcome=  ^blkid-fixture md-member: outcome=
  ^blkid-gap declared zfs-label: ]  log_lines=12
```

So `probeDescriptor(cint -1)` reaching `blkid_probe_set_device(pr, -1, 0, 0)` was
**not** the cause either. The guard remains correct on the boundary's own contract
terms — a boundary that probes "the already opened, already verified descriptor"
should refuse one it was never given as open — but it is a **disproven** crash
hypothesis. Two hypotheses are now disproven by native observation.

## Result 3 — why two rounds of widening produced nothing

At `0057a47` step 13 emitted exactly **10** annotations: the summary plus nine
`witness log:` lines. The `witness traceback:` block, emitted *after* the tail, never
appeared in any run. GitHub caps annotations **per step**, and the cap was already
spent by the summary and the tail. That is why widening the tail from 12 to 40 lines
added no information: the frames were being dropped, not truncated.

`cbe8b82` emits the traceback frames **first**, then a short tail, so the per-step
budget is spent on what can actually attribute a `SIGSEGV`.

## What is not observed

`cbe8b82` has **no observation**: the API budget was exhausted again before its run
could be read (0 of 60, `403`). Whether the reordered capture finally shows the frames
is **unknown**. `LIBBLKID_NATIVE_QUALIFICATION` stays **not passed**.
