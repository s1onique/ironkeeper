# C2 - W4 / F15 and F16: interaction lifecycle, receipt cache, exact arithmetic

DISPOSITION: NOT_EXECUTED (all three properties)

## F15 asynchronous focus race - NOT_EXECUTED

No delayed-response fixture was built and no FO01-FO15 witness was run. The
sequence the ACT requires (start a refresh with Surface focused, hold the
response, change tab or device, release the response, observe the restored
focus) was never exercised, so no claim is made about where the restoration
context is captured, whether a stale focus signature can override a later
operator decision, or whether pager/filter focus survives a rebuild.

A DOM shim could only establish interaction logic in any case; it could not
establish real-browser focus movement, focus-ring visibility, layout or the
accessibility tree. Nothing of that kind is claimed.

## F16 surface receipt cache admission - NOT_EXECUTED

RC01-RC18 were not run. No claim is made that a semantically invalid document
is refused, that contradictory job identifiers are refused, that a diagnostic
receipt is refused as a surface receipt, that an invalid positive response is
retried rather than retained, that occupancy is bounded, or that eviction is
described truthfully (an insertion-order eviction is not an LRU and no such
claim is made).

## Exact numeric boundary - NOT_EXECUTED

RC13-RC18 were not run. One related property *was* established incidentally by
the W2 witnesses: served LBAs are exact decimal strings and values above
9007199254740991 are carried without float conversion (PG10/PG10b). That is a
serving property; it is not the frontend admission property this workstream
owes, and it is not offered as a substitute.
