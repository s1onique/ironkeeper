# Entry identity

| Item | Value |
|---|---|
| ACT | `ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01` |
| Entry head of the wire-format correction | `2bed3660a3c75203256fb7da6c3d118ca0f50dec` |
| Implementation head of the predecessor | `8451b9c9d5c6639ff5ecb59677720d741e6bebfb` |
| Qualified predecessor | `8451b9c9d5c6639ff5ecb59677720d741e6bebfb` |
| Branch | `act/ironkeeper-m1-invariant-closure-01` |
| Native CI run of the predecessor | `46181415772` (four jobs successful, head `2bed366`) |
| Implementation head of the correction | `e972c3afd56be74026189ee4d8f0e399a9f3ab41` |
| Native CI run of the correction | `46182873515` (four jobs successful, head `e972c3a`) |

The entry head of the correction and the implementation head of the
predecessor are both ancestors of the branch that carries this ACT. The
exit-receipt commit `2bed366` is a **metadata-only** successor of
`8451b9c`: it changes only the evidence documents of this directory, so
the executable source that the run `46181415772` qualified is the
executable source of `8451b9c` as well.

The subject of the correction changes the **production code** — the
decoder of the cached page and the boundary of its read — so the
qualification subject of the correction is **not** the qualification
subject of the predecessor: a native run of this correction must
exercise the tree that this correction produces. The run
`46181415772` qualifies the predecessor and cannot qualify the changed
implementation.

The run `46182873515` executed the implementation head of the
correction and it qualified the changed implementation. The commit
that carries the exit receipt of this ACT is a **metadata-only**
successor of it: it changes only the evidence documents of this
directory, so the executable source that the run qualified is the
executable source of the final branch head as well.
