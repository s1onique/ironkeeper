# Entry identity

| Item | Value |
|---|---|
| ACT | `ACT-IRONKEEPER-M1-SAS-SERIAL-CORRECTION-01` |
| Entry head | `7d29948df8992f6e4aca8b50da7b94ac9651f7db` |
| Qualified predecessor | `669028b153fda7edc532889cf5c77dc4de007ae2` |
| Branch | `act/ironkeeper-m1-invariant-closure-01` |
| Native CI run of the predecessor | `46174397136` (four jobs successful) |

The entry head and the qualified predecessor are both ancestors of the
branch that carries this ACT. The entry head is the subject that the
operator tested live; the qualified predecessor is the commit whose
production code the entry head carries unchanged.

The subject of this ACT changes the production code, so the qualification
subject of this ACT is **not** the qualification subject of the
predecessor: a native run of this ACT must exercise the tree that this
ACT produces.
