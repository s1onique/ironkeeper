# The ownership-evidence model

## The concepts

The ownership subsystem keeps four things apart:

| Concept | Where it lives | What it is |
|---|---|---|
| Ownership evidence | `storage/ownership/types.nim` | What was observed about the use of a device. |
| Evidence completeness | the `status` of a record and the `coverage` of a source | Whether the required coverage was obtained. |
| Operation intent | `storage/safety/policy.nim` | What an operator asked for. |
| Operation eligibility | the `Decision` of the policy | What the policy derives from the first three. |

A device can be healthy, correctly identified, an active pool member and
ineligible for a surface qualification at the same time. None of the four
concepts is a health claim.

## The evidence categories

The closed vocabulary lives in `EvidenceCategory`:

`mount`, `swap`, `partition`, `block_holder`, `block_dependency`,
`lvm_pv`, `lvm_lv`, `md_member`, `md_array`, `dm_mapping`, `multipath`,
`zfs_active_member`, `zfs_label`, `filesystem_signature`,
`partition_table`, `raw_device_consumer`, `kernel_exclusive_claim`,
`unsupported_storage_relationship`.

## The evidence status

The closed vocabulary of `EvidenceStatus`:

| Status | Meaning |
|---|---|
| `present` | The relationship was positively observed. |
| `absent_within_scope` | The relationship was looked for in a named scope and not found. |
| `unavailable` | The source could not be read or was not reachable. |
| `unsupported` | The source cannot cover this relationship for this device. |
| `invalid` | The source provided a value that could not be interpreted. |
| `conflicting` | Two sources provided contradictory values. |

Absence is always scoped. An entry that is missing from one mount
namespace does not establish that the disk has no mounts anywhere.

## The coverage of a source

Each source reports `complete`, `partial`, `unavailable` or `not_requested`.
A `partial` or `unavailable` coverage makes the ownership report
incomplete, and an incomplete ownership report never produces an
`eligible` decision.

## The decision

`eligible`, `denied` or `indeterminate`.

* `eligible` — every required check of the declared operation passed at
  the evaluation boundary. It never means "permanently safe", "universally
  unowned" or "admitted into service".
* `denied` — positive evidence established a policy violation or a
  conflicting owner.
* `indeterminate` — the available evidence is insufficient.

**An indeterminate decision prevents a future intrusive execution exactly
as a denial does.**

## The published contracts

`schemas/v1/ownership.schema.json` and `schemas/v1/preflight.schema.json`
are strict and versioned: they reject unknown authoritative properties,
they carry the exact integer values as strings, and they are validated at
the production publication boundary and independently in CI.
