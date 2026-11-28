# Entry identity

| item | value |
|---|---|
| ACT | `ACT-IRONKEEPER-M1-INVARIANT-CLOSURE-01` |
| expected entry HEAD | `d7461238234e3e4e31afbf38c610e3e3153f2e20` |
| predecessor | `ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01` |
| review disposition | `PARTIAL_INVENTORY` |
| qualified CI head of the predecessor | `11824b7701cc9104944be8ec49f66132f54c2a4c` (run `46141549489`) |

The entry head was read from the repository before any change:

```
$ git rev-parse HEAD
d7461238234e3e4e31afbf38c610e3e3153f2e20
$ git rev-parse act/ironkeeper-readonly-inventory-01-amendment-01
d7461238234e3e4e31afbf38c610e3e3153f2e20
```

## The two identities

The predecessor receipt used one field for two different things. They are
separated here:

* **the qualification subject** is the complete tree that the qualified
  native run exercised: `11824b7701cc9104944be8ec49f66132f54c2a4c`. The
  range `0f88bae..11824b7` is **not** documentation-only: it changes the
  workflow, the tests and the gate scripts as well as the documentation.
* **the executable source identity** is the state of the production code
  under `src/` that the qualified run built. In the predecessor, that
  state is `0f88baefbba610bb492ad4fe9fa7cef701941ab2` - the last commit
  that changed `src/`. Every commit of the predecessor branch after that
  one changed only evidence documents.

This ACT changes the production code, so the qualification subject and
the executable source identity of this ACT are the same commit: the final
head of the branch. The two fields of the receipt carry the same value
for this ACT, and the receipt says so explicitly.

## Historical failures and conclusions are preserved

The predecessor's run history, including the failures and their
conclusions, is preserved in
`.factory/evidence/ACT-IRONKEEPER-READONLY-INVENTORY-01-AMENDMENT-01/native-ci.md`
and is not rewritten by this ACT.
