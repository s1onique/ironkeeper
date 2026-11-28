# The non-medium error count

## The finding

The operator's `smartmontools` output contains:

```text
Non-medium error count:        0
```

The supported upstream versions print that line but do **not** publish
the quantity in the structured part of their JSON document. The
qualification against the pinned upstream sources confirms it: the
counter is written with `pout(...)` in `scsiPrintErrorCounterLog`, and
no `non_medium_error_count` member is ever added to the document.

The upstream text is written with the fixed-width format
`"Non-medium error count: %8" PRIu64`, so the number is padded with
spaces.

## The recovery

`src/ironkeeper/storage/nonmedium.nim` performs a narrowly scoped
extraction from the preserved original textual output:

* only the exact label `Non-medium error count:` is recognised;
* only a nonnegative decimal literal is accepted as a value;
* no value is ever guessed, defaulted or carried over;
* two occurrences that disagree are a **conflict**;
* two occurrences that agree are reported as an explicit duplicate;
* a malformed occurrence is **invalid**;
* an absent count is **unavailable**, and never a zero.

The provenance of a recovered value is the original textual output: the
observation carries the source field `original textual output`.

When the document carries a structured representation as well, the two
sources are reconciled. A disagreement between them is a conflict, and
neither of them wins.

## The original textual output

`smartctl --json=o` keeps the lines that it printed in the
`smartctl.output` array of its document. That array **is** the original
textual output of the tool, and it is the source of the recovery. A
document without that array carries no original textual output, and the
count is then unavailable.

## The witnesses

| Scenario | Witness |
|---|---|
| a count of zero | `the non-medium error count is an observed zero` |
| an absent count | `a non-medium error count that the tool did not report is unavailable` |
| two counts that disagree | `two sources that disagree are a conflict` |
| two counts that agree | `the duplicate is reported explicitly` |
| a malformed count | `a malformed count is invalid` |
| another label | `another label is never the non-medium count` |
