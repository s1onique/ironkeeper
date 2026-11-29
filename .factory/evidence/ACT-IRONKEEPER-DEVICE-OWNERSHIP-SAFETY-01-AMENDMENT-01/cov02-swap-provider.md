# COV02 — the unreadable swap provider

## The counterexample

The review reported that an unreadable swap provider can become **complete
empty coverage**. The claim is about the production swap-provider path, so
it is reproduced against the **unchanged entry tree** (`69031ac`), not
against a description of the code.

The entry tree is materialised read-only from the entry commit:

```sh
git archive 69031ac | tar -x -C /tmp/irk-entry
cd /tmp/irk-entry
nim c --hints:off --mm:orc -d:ironkeeperTesting --path:src \
  -o:build/ironkeeper-testing src/ironkeeper.nim
```

The fixture is the repository-owned synthetic host
(`tests/fixtures/storage/ownership`), copied to a scratch tree with the
swap inventory made unreadable:

```sh
cp -R tests/fixtures/storage/ownership /tmp/swapfix/unreadable
chmod 000 /tmp/swapfix/unreadable/proc/swaps
```

The compiled CLI exercises the production path:

```sh
IRONKEEPER_SYSFS_ROOT=/tmp/swapfix/unreadable/sys \
IRONKEEPER_DEV_ROOT=/tmp/swapfix/unreadable/dev \
IRONKEEPER_UDEV_ROOT=/tmp/swapfix/unreadable/run/udev/data \
IRONKEEPER_PROC_ROOT=/tmp/swapfix/unreadable/proc \
/tmp/irk-entry/build/ironkeeper-testing device ownership \
  --wwn 5000c500a1b2c3d4 --json
```

Exit status: `0`. The document is
`cov02-entry-unreadable-swaps.json`:

```text
complete   true
coverage   block_graph      complete
           block_dependencies complete
           mount_namespaces complete
           swap             complete
```

**Reproduced.** The swap provider could not read `/proc/swaps`, and the
report nevertheless claims `complete: true` with the swap coverage
`complete`. An unavailable provider became a complete empty coverage.

## The correction

The correction keeps the outcome of the swap provider at the boundary
that produced it. `readSwaps` now returns the **typed provider result**
together with its `ok` flag and its `reason`, and the reconciliation
derives the swap coverage from that result instead of manufacturing a
`complete` coverage for an absent record set:

- `src/ironkeeper/storage/ownership/collect.nim` — `readSwaps` returns
  `provider: ProviderResult`; a missing inventory is `unavailable`, a
  malformed inventory is `partial`, an empty successful inventory is
  `complete`.
- `src/ironkeeper/storage/ownership/reconcile.nim` — the swap coverage and
  the `pvSwap` provider result follow the outcome of the provider; the
  completeness of the report is **derived** from the required provider
  set by `evaluateCompleteness`.
- `src/ironkeeper/storage/ownership/providers.nim` — the closed provider
  vocabulary and the completeness evaluation.

## The witness after the correction

The same command against the corrected tree:

```text
exit status  0
complete     false
coverage     swap  unavailable
providers    swap  unavailable
findings     the required provider swap did not cover its obligation
             completely: unavailable
```

The document is `cov02-fixed-unreadable-swaps.json`.

**Corrected.** The unreadable provider is classified `unavailable`, the
required obligation stays incomplete, and the report no longer claims
complete coverage.

## Classification

`COV02`: **reproduced** against the unchanged entry tree and **corrected**
in the working tree. The witness is the compiled CLI, that is, the
production swap-provider path, not a reimplementation of it.
