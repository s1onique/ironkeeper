# Non-vacuity

A witness that passes whether or not the behaviour it is meant to pin
down proves nothing. The separation witness of this ACT was therefore
shown to fail against the **predecessor** acquisition.

## The reversal of the acquisition separation

The mutation restores the **monolithic** extended acquisition in
`src/ironkeeper/storage/profiles.nim`: every extended scope asks the
tool for the whole extended output with one command, exactly as the
predecessor did.

```python
old = """  of ssExtendedBackground:
    @["-i", "-l", "background", "--json=ov", devicePath]
  of ssExtendedSasPhy:
    @["-i", "-l", "sasphy", "--json=ov", devicePath]
  of ssExtendedDefects:
    @["-i", "-l", "defects", "--json=ov", devicePath]"""
new = """  of ssExtendedBackground:
    @["-x", "--json=ov", devicePath]
  of ssExtendedSasPhy:
    @["-x", "--json=ov", devicePath]
  of ssExtendedDefects:
    @["-x", "--json=ov", devicePath]"""
```

The compiled-CLI suite then fails, and it fails on the witnesses of
this ACT:

```text
FAIL storage-profiles (13 of 46 checks failed)
  - T: the failing extended scope is partial: expected partial but got complete
  - T: the failing extended scope is not reported as unsupported: expected partial but got complete
  - T: the collection of a failing extended scope is partial: expected partial but got complete
  - T: the process reports the incomplete collection: expected 3 but got 0
  - T: the unsupported scope is unsupported: expected unsupported but got complete
  - T: the unsupported scope is never a fabricated success: expected unsupported but got
  - T: the attribution of a contradicted extended scope is refused: expected refused but got bound
  - T: the extended scope that was not run is not invoked
  - T: the extended scope that was not run is not complete
```

The mutation is part of the repository gate
`tools/gate_storage_non_vacuity.sh`, which reverses it, shows the
failure, restores the implementation and shows that the restored
implementation is green again:

```text
=== non-vacuity: the extended scopes are separately bounded ===
gate: ok   acquisition-separation (the witness failed as expected)
```

The mutation of the predecessor that lived in
`src/ironkeeper/storage/collect.nim` now lives in
`src/ironkeeper/storage/smartcollect.nim`, because the SMART
collection moved into its own module. The mutation itself is unchanged.

## The restoration

The implementation was restored from the saved copy, the shipped
binaries were rebuilt and the suites were run again:

```text
ok   storage-integration (129 checks, 3932 ms)
ok   storage-profiles (46 checks, 883 ms)
ok   integration-suites
```

## The coverage of a scope that obtained no quantity

The coverage correction added a second critical check: the coverage of
an extended scope is decided by a scope-specific predicate and never by
the length of the normalised observation sequence. The mutation
restores the sequence-length coverage in
`src/ironkeeper/storage/smartcollect.nim`:

```python
old = """  of ssExtendedBackground:
    for o in observations:
      if o.name == BackgroundScanObservation and
         (o.status == osObserved or o.status == osDerived):
        return true
    return false"""
new = """  of ssExtendedBackground:
    return observations.len > 0"""
```

The compiled-CLI suite then fails, and it fails on the witness of the
coverage correction:

```text
FAIL storage-profiles (1 of 101 checks failed)
  - T: a background scope without a background scan result is partial: expected partial but got complete
```

## The pending defect count is never fabricated

The mutation fabricates the pending defect count from the length of the
pending defect table in `src/ironkeeper/storage/smartnorm.nim`. The
unit suite then fails, and it fails on the witnesses of the pending
defect count:

```text
FAIL storage-coverage (2 of 39 checks failed)
  - T: a pending defect list without a count is unavailable: expected osUnavailable but got osObserved
  - T: a pending defect list without a count is not a zero: expected  but got 1
```

Both mutations are part of the repository gate
`tools/gate_storage_non_vacuity.sh`, which reverses them, shows the
failure, restores the implementation and shows that the restored
implementation is green again.
