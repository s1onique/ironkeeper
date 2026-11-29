# The operation-specific policy

The policy version is `irk-ownership-policy-1` and it is carried by every
preflight document.

## The operation vocabulary

`passive_inventory`, `read_only_observation`, `metadata_probe`,
`smart_short_self_test`, `smart_extended_self_test`, `surface_read`.

The last three are **policy-evaluation intents only**. No command in this
build performs them, and there is no escape hatch (`--force`,
`--ignore-ownership`, `--unsafe`) that bypasses the policy.

## The matrix

| Condition | Passive inventory | Read-only observation | Future SMART test | Future surface read |
|---|---|---|---|---|
| Authoritative identity | not mandatory | required | required | required |
| Active filesystem | report | explicit observation policy | deny | deny |
| Active swap | report | explicit observation policy | deny | deny |
| Active ZFS membership | report | explicit observation policy | deny | deny |
| LVM or MD membership | report | explicit observation policy | deny | deny |
| Residual ownership metadata | report | explicit observation policy | deny | deny |
| Unresolved relevant ownership | report | no intrusive authority | indeterminate | indeterminate |
| Unsupported multipath | report | refuse ambiguous interrogation | deny/indeterminate | deny/indeterminate |
| Registration mismatch | report | refuse attribution | deny | deny |
| Missing operator intent | allow discovery | deny active probe | deny | deny |
| Missing live guard | not applicable | operation-dependent | deny execution | deny execution |

The initial policy is deliberately conservative. It is **not** a statement
that a SMART self-test is universally unsafe on a mounted disk: it is a
statement that Ironkeeper does not authorise such an operation under its
initial admission model.

## The decision rules

The judgement is the pure function `PolicyDecisionFor`. In order:

1. no explicit intent → `denied`;
2. an operation that requires an identity, without a usable authoritative
   identity → `denied`;
3. a registration mismatch → `denied`;
4. an ambiguous multipath target → `denied` for the intrusive operations,
   `indeterminate` otherwise;
5. a positive ownership blocker → `denied` for the intrusive operations,
   `indeterminate` otherwise;
6. unresolved relevant ownership → `indeterminate`;
7. an incomplete coverage → `indeterminate`;
8. an intrusive operation whose residual metadata was not probed →
   `indeterminate`;
9. otherwise → `eligible`.
