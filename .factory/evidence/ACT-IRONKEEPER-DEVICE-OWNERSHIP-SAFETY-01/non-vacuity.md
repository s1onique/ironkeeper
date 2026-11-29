# The non-vacuity of the critical witnesses

The non-vacuity gate reverses each critical check, shows that the
corresponding witness **fails**, and restores the implementation. It never
leaves a broken implementation behind.

## The mutations of this milestone

| Mutation | The reversed behaviour | The witness that caught it | Result |
|---|---|---|---|
| `src/ironkeeper/storage/ownership/graph.nim` | the transitive propagation is removed: only the direct holders of a device are followed | "the transitive consumer of the disk is found" | the witness failed as expected |
| `src/ironkeeper/storage/ownership/reconcile.nim` | an unresolved provider is dropped instead of making the coverage partial | "an unresolved swap source makes the coverage incomplete" | the witness failed as expected |
| `src/ironkeeper/storage/safety/devicehandle.nim` | the disk-sequence mismatch is accepted | "the disk sequence mismatch is refused" | the witness failed as expected |
| `src/ironkeeper/storage/fsauth.nim` | the root descriptor is leaked again during the component-wise traversal | "the component-wise resolution does not leak a descriptor" | the witness failed as expected |

The four mutations were run inside the repository-owned gate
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
gate: ok   descriptor-lifecycle (the witness failed as expected)
gate: ok   restored-binaries (the shipped binaries are the restored ones)
gate: ok   restored-implementation (the suite is green)
```

## A defect that the gate itself found

The first execution of the extended gate **failed** on the
`missing-provider` phase, and the failure was a defect of the *gate*, not
of the implementation: the expected witness phrase named a check that the
mutation does not break, because the mutation drops the **unresolved**
provider handling and not the resolved one. The gate reported the mismatch
instead of accepting it, the expected phrase was corrected to the check
that actually discriminates ("an unresolved swap source makes the coverage
incomplete"), and the gate was run again from the restored sources.

The same run also exposed a shell defect of the gate: the heredoc
delimiters of the new mutation scripts were terminated with a double quote
instead of a single quote, so the scripts were written incorrectly. The
delimiters were corrected and `bash -n` was used to verify the syntax of
the gate before it was run again.

## The authoritative run

The authoritative result of the gate is the run that followed the two
corrections (the heredoc delimiters and the expected witness phrase):

```
gate: ok   transitive-ownership (the witness failed as expected)
gate: ok   missing-provider (the witness failed as expected)
gate: ok   disk-sequence (the witness failed as expected)
gate: ok   descriptor-lifecycle (the witness failed as expected)
gate: ok   restored-binaries (the shipped binaries are the restored ones)
gate: ok   restored-implementation (the suite is green)
gate: PASS storage-non-vacuity
```

The earlier run that reported `FAIL missing-provider` is **superseded**: it
executed the gate with the broken heredoc and with the wrong expected
witness phrase. It is recorded here rather than hidden, because an
observed failure that was corrected must stay visible.

The terminal observations of the gate runs were consumed individually.
They were:

| Observation | Result |
|---|---|
| the polling helper of the first extended run | exited 0; the four new mutation logs were not yet written |
| the polling helper of the second extended run | exited 0; the pre-existing mutations were running |
| the pre-correction extended run | exited 0; `FAIL missing-provider` with the wrong expected witness phrase |
| the post-correction extended run | exited 0; `gate: PASS storage-non-vacuity` with all four new mutations failing their witnesses |

Only the last of them is the authoritative result, and it is the one that
the receipt records.
