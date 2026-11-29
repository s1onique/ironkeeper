# The non-vacuity of the critical witnesses

The non-vacuity gate reverses each critical check, shows that the
corresponding witness **fails**, and restores the implementation. It never
leaves a broken implementation behind.

## The mutations of this milestone

| Mutation | The reversed behaviour | The witness that caught it | Result |
|---|---|---|---|
| `src/ironkeeper/storage/ownership/graph.nim` | the transitive propagation is removed: only the direct holders of a device are followed | "the transitive consumer of the disk is found" | the witness failed as expected |
| `src/ironkeeper/storage/ownership/reconcile.nim` | an unresolved provider is dropped instead of making the coverage partial | "the active swap area is an evidence record" | the witness failed as expected |
| `src/ironkeeper/storage/safety/devicehandle.nim` | the disk-sequence mismatch is accepted | "the disk sequence mismatch is refused" | the witness failed as expected |

The three mutations were run inside the repository-owned gate
`tools/gate_storage_non_vacuity.sh`, which rebuilds the unit suite for
every mutation and restores the sources afterwards.

## The focused ablation of the transitive propagation

The transitive propagation was also reversed by hand, outside the gate,
and the failure was observed directly:

```
$ cp src/ironkeeper/storage/ownership/graph.nim /tmp/graph.bak
$ # the mutation: only the `block_holder` edges are followed
$ nim c -r ... tests/unit/storage_ownership_tests.nim
FAIL storage-ownership (4 of 65 checks failed)
  - T: expected the disk has a transitive consumer
  - T: expected the transitive consumer of the disk is found
  - T: expected the logical volume is an evidence record
  - T: expected the mounted filesystem is an evidence record
$ cp /tmp/graph.bak src/ironkeeper/storage/ownership/graph.nim
```

The restoration was verified by the green suite that followed.

## The gate result

```
gate: ok   transitive-ownership (the witness failed as expected)
gate: ok   missing-provider (the witness failed as expected)
gate: ok   disk-sequence (the witness failed as expected)
gate: ok   restored-implementation (the suite is green)
```
