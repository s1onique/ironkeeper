# Receipt — ACT-IRONKEEPER-DEVICE-OWNERSHIP-SAFETY-01-AMENDMENT-01

## The identity of the subject

| Item | Value |
|---|---|
| Entry HEAD | `69031ac2939f06ec5718a005cfff1f3ba1d81073` |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| Implementation subject | `4267704e40c62649897a18abc2284e2ad640f288` (the source correction) |
| Final branch HEAD | `523a8908432777613ec8400d575f15c16c750cb0` (the source correction plus the evidence) |
| Tested tree identity | the tree of `523a8908432777613ec8400d575f15c16c750cb0`, clean |
| Native CI subject and run ID | **none** — the workflow exists, but no run was executed from this workspace |
| Kernel qualification status | **not qualified** — the native witnesses are prepared and were not executed (macOS workspace) |
| Operator acceptance status | **not executed** — operator-owned |
| Push status | **not pushed** — `git push -u origin act/ironkeeper-device-ownership-safety-01` was attempted and the remote refused the public key (`git@github.com: Permission denied (publickey)`). No credential investigation was performed, as the amendment requires. The branch is local and the operator can push it with the exact command. |

The entry HEAD was resolved before any change: `git rev-parse HEAD` returned
`69031ac2939f06ec5718a005cfff1f3ba1d81073` on the branch
`act/ironkeeper-device-ownership-safety-01`.

## The counterexamples and their discriminators

| Item | Discriminator | Where |
|---|---|---|
| ABI01 | The C wrappers take an explicit output pointer; the ioctl numbers come from the target headers | `src/ironkeeper/storage/safety/devicehandle.nim` |
| ABI02 | The disk sequence is stored in a `uint64` with its own support flag | `src/ironkeeper/storage/safety/devicehandle.nim` |
| COV01 | `evaluateCompleteness` over the closed provider manifest | `src/ironkeeper/storage/ownership/providers.nim` |
| COV02 | The compiled-CLI witness with an unreadable `/proc/swaps` | `cov02-swap-provider.md`, `tests/unit/storage_ownership_tests.nim`, `tests/integration/storage_cli_tests.nim` |
| COV03 | An unreadable namespace link increments `namespacesInaccessible` | `src/ironkeeper/storage/ownership/mounts.nim` |
| COV04 | `parseMountInfo` reports `truncated`; the coverage carries it | `src/ironkeeper/storage/ownership/mounts.nim` |
| GRD01 | The guard performs the revalidation and publishes the capability afterwards | `src/ironkeeper/storage/safety/guard.nim` |
| GRD02 | The guard refuses a wrong target, a wrong report subject, a wrong registration and a wrong policy version | `tests/unit/storage_ownership_tests.nim` |
| PRB01 | The probe verifies the opened descriptor against the selected device | `src/ironkeeper/cli/ownership.nim` |
| PRB02 | A short read is a failed probe with a reason | `src/ironkeeper/storage/ownership/signatures.nim`, `tests/unit/storage_ownership_tests.nim` |
| PRB03 | The backup region is classified | `src/ironkeeper/storage/ownership/signatures.nim` |
| GRF01 | The graph node carries the registration identity | `src/ironkeeper/storage/ownership/graph.nim` |
| GRF02 | An unreadable relationship directory makes the graph incomplete | `src/ironkeeper/storage/ownership/graph.nim` |
| SIG01 | The recogniser no longer carries the authority of an absence: a completed probe leaves the obligation **unsupported** | `src/ironkeeper/cli/ownership.nim` |

## The non-vacuity of the correction

The corrections were reversed temporarily, the corresponding witnesses were
shown to fail, and the implementation was restored.

The swap-provider classification:

```text
# mutation: the unreadable swap inventory is classified complete
FAIL storage-ownership (1 of 103 checks failed)
  - T: the unreadable swap inventory is an unavailable provider:
      expected poUnavailable but got poComplete
```

The derived provider completeness:

```text
# mutation: the completeness of a required provider set is always complete
FAIL storage-ownership (3 of 104 checks failed)
  - T: a missing required provider is indeterminate:
      expected dIndeterminate but got dEligible
  - T: an unsupported required provider is indeterminate:
      expected dIndeterminate but got dEligible
  - T: expected an unresolved swap source makes the coverage incomplete
```

The exact policy version of the guard:

```text
# mutation: the guard accepts any nonempty policy version
FAIL storage-ownership (1 of 104 checks failed)
  - T: expected the refusal names the enforced policy version
```

The mutations are part of the repository-owned non-vacuity gate
(`tools/gate_storage_non_vacuity.sh`), so CI performs the same reversals.

## The local gates that were executed

| Gate | Result |
|---|---|
| Type-check of the application, the unit, contract and integration trees | passed |
| Unit suite | passed (`storage-ownership (103 checks)`, all suites ok) |
| Contract suite | passed (`ownership-contract (8 checks)`, `contracts (90 checks)`) |
| Integration suite (the compiled CLI) | passed (`storage-integration (151 checks)`) |
| Schema drift (`tools/embed_schemas.nim --check`) | passed, no drift |

The workspace is macOS. The Linux-only branches of the source were
type-checked with `--os:linux`, but the **native kernel behaviour was not
executed**.

## The provider coverage after the change

| Provider | State in this build |
|---|---|
| `block_graph` | complete (when the sysfs tree is readable) |
| `block_dependencies` | complete (when the traversal is bounded and acyclic) |
| `mount_namespaces` | complete (when every namespace is readable and no record set was truncated) |
| `swap` | complete / partial / unavailable, exactly as the inventory was read |
| `lvm_active`, `md_active`, `multipath` | covered by the sysfs graph |
| `zfs_active_membership` | **absent** |
| `zfs_residual_label` | **absent** |
| `lvm_residual` | **absent** |
| `md_residual` | **absent** |
| `raw_consumers` | **absent** |
| `residual_signature` | **unsupported** (the recogniser is not a qualified provider) |

An absent required provider is an **incomplete obligation**, so the
intrusive eligibility is **indeterminate** and unavailable. The exit
disposition of this change is therefore
`PARTIAL_OWNERSHIP_SAFETY`: the accepted M1 functionality is preserved
and the concrete authority defects are corrected, but the mandatory
ownership providers, the qualified residual-signature provider, the
evidence bundles and the native kernel qualification are absent.

## The unresolved limitations

* **W6** — the qualified residual-signature provider (a narrow libblkid
  low-level probe against a verified descriptor) is absent.
* **W7** — the ZFS, residual-LVM, residual-MD, multipath and
  raw-consumer/maintenance-scope providers are absent.
* **W8** — the ownership and preflight evidence bundles are absent.
* **W10** — the native Linux kernel qualification is prepared but not
  executed; no CI run ID exists.
* **W11** — this receipt is the receipt of the **partial** subject; it
  does not claim the qualification of the whole amendment.
* The public-history privacy issue of the predecessor remains separate
  and unresolved.

## The board

`EPICS.md` records IRK-05 as **implementation partial**; the mandatory
ownership and authority workstreams are named as open.
