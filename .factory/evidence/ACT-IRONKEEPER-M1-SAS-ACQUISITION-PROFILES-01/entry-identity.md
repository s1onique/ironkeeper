# Entry identity

| Identity | Value |
|---|---|
| Repository | `s1onique/ironkeeper` |
| Branch | `act/ironkeeper-m1-invariant-closure-01` |
| Entry HEAD | `bbc4ae3377df10c9c8afc940e3842f13b10c8e82` |
| Accepted predecessor | `68b8191959baade6867d09b7e54be7b1a701035e` |
| Qualified CI run of the entry | `46194358769` |
| Implementation head of the coverage correction | `50643ccfd5890dce2e7c6ebf85d72b2ce61365a1` |
| Qualified CI run of the coverage correction | `46202385534` |

The entry HEAD is the commit that the operator qualified on the live
host. The ACT was implemented on top of it, without rebasing and
without rewriting the history of the branch.

The **coverage correction** of the ACT is the implementation head
`50643ccfd5890dce2e7c6ebf85d72b2ce61365a1`. The native CI run
`46202385534` qualified that head natively on `ubuntu-24.04` (amd64) and
on `ubuntu-24.04-arm` (arm64). The commit that carries the exit receipt
is a metadata-only successor of the implementation head and changes only
this evidence directory and the epic board, so the executable source that
the native run qualified is the executable source of the final branch
head as well.
