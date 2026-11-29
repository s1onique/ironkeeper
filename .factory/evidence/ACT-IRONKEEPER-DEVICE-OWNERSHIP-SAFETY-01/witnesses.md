# The regression witnesses

## The unit witnesses

`tests/unit/storage_ownership_tests.nim` (79 checks) exercises the
production modules:

| Witness | Scenario | Outcome |
|---|---|---|
| mount record | a plain record | the device number, the mount point and the filesystem type are read |
| mount record | an escaped path | the escaped space is decoded |
| mount record | a read-only mount | the read-only mount is recognised |
| mount record | a record without a separator | the record is refused |
| mount record | an unknown escape | the escape is preserved |
| swap | a direct swap device | the source and the kind are read |
| graph | a disk with a partition, a logical volume and a mounted filesystem | the transitive consumer is found |
| graph | the partition ancestry | the partition descendant is found |
| ownership | the same host | the logical volume, the mounted filesystem and the swap area are evidence records |
| policy | a positive blocker | the operation is denied |
| policy | a missing intent | the operation is denied |
| policy | unresolved ownership | the decision is indeterminate |
| policy | an ambiguous multipath target | the operation is refused |
| policy | a registration mismatch | the operation is refused |
| policy | a passive inventory | no identity is required |
| preflight | an owned device | the decision is denied and no authority is granted |
| guard | no intent | the guard is refused and owns no descriptor |
| guard | an ownership blocker | the guard is refused and owns no descriptor |
| guard | no metadata probe | the guard is refused |
| handle | a disk-sequence mismatch | the handle is refused |
| handle | no disk sequence | the handle is refused |
| handle | a regular file | the handle is refused |
| provider | an unresolved swap source | the coverage is partial and the source is preserved |
| probe | a LUKS header | the signature is recognised |
| probe | the byte bound | the probe stays within its bound |

## The contract witnesses

`tests/contract/ownership_contract_tests.nim` (8 checks) validates the
published documents: a valid ownership document, a valid preflight
document, the three preflight decisions, the rejection of an unknown
authoritative property, and the rejection of a preflight that claims
execution authority.

## The compiled-CLI witnesses

`tests/integration/storage_cli_tests.nim` exercises the compiled binary
against the synthetic ownership fixture: the ownership document, the
denied preflight, the absence of execution authority, the refusal of an
unknown operation.

## The gates

| Gate | Command | Result |
|---|---|---|
| Type check | `nimble check` | see `native-ci.md` |
| Unit suite | `nimble test` | see `native-ci.md` |
| Integration suite | `nimble integrationTest` | see `native-ci.md` |
| Schema drift | `nim r tools/embed_schemas.nim --check` | PASS (12 schemas, no drift) |
| Non-vacuity | `tools/gate_storage_non_vacuity.sh` | see `non-vacuity.md` |
