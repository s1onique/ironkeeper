# Entry identity

| Property | Value |
|---|---|
| Repository | `https://github.com/s1onique/ironkeeper` |
| Expected predecessor branch | `act/ironkeeper-m1-invariant-closure-01` |
| Expected predecessor HEAD | `fd614cd722a838acde8953ac546db46236da241b` |
| Entry HEAD | `fd614cd722a838acde8953ac546db46236da241b` |
| Entry branch | `main` (the entry HEAD was the tip of `main`) |
| Development branch | `act/ironkeeper-device-ownership-safety-01` |
| Accepted M1 implementation | `50643ccfd5890dce2e7c6ebf85d72b2ce61365a1` |
| Native qualification run of M1 | `46202385534` |
| Working tree at entry | clean; no stashes; one worktree |

## M1 in `main`

The accepted M1 implementation is an ancestor of the entry HEAD:

```
$ git merge-base --is-ancestor 50643cc HEAD   # exit status 0
```

`main` and `act/ironkeeper-m1-invariant-closure-01` carried the same
commit at the entry, so the accepted M1 source is present in `main` and no
intervening change had to be classified. The M1 branch was **not** merged
by this ACT, and `main` was not modified by this ACT.

The development branch was created from the verified entry HEAD, not from
a later commit.
