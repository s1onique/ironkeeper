# LAB-IRK-OWNERSHIP-SAFETY-01 — the operator acceptance procedure

The coding agent must not execute this lab. The procedure below is for the
operator on the Proxmox storage host and the SAS DAS.

## Preconditions

* A qualified production artefact of this milestone, with its SHA-256
  digest recorded.
* Operator-supplied device identities, kept **local**. They must not be
  embedded in the public repository.
* A maintenance window in which the operator accepts that the passive
  commands read the kernel interfaces of the host.

## Stage A — passive positive ownership controls

Select operator-confirmed examples of:

* the system or root storage;
* a mounted backing device or its physical parent;
* an active ZFS member;
* an active LVM or device-mapper backing device, if one is present.

For each control:

```sh
ironkeeper device ownership --wwn <operator-supplied-wwn> --json
ironkeeper device preflight --wwn <operator-supplied-wwn> \
  --operation surface_read --json
```

Expected: the ownership relationships are correct, the transitive
propagation is visible, and the hypothetical surface read is denied.

**Do not** perform an active metadata probe against a known busy positive
control merely to prove a denial. The passive evidence already carries
the denial.

## Stage B — the candidates

Inspect the five previously observed SAS candidates with the passive
ownership command. If the operator authorises the bounded read-only
metadata probe, add `--probe-metadata` and inspect the residual metadata
as well.

Expected:

* explicit ownership evidence for each candidate;
* explicit residual-metadata evidence for each probed candidate;
* no fabricated negative observations;
* an honest `eligible`, `denied` or `indeterminate` advisory decision.

The acceptance expectation is **correct classification**, not five green
decisions. A candidate that carries an old partition table, a foreign ZFS
label or another ownership signature keeps that blocker: the metadata must
not be removed.

## Stage C — the guard qualification handoff

Do **not** acquire an intrusive-operation guard on the storage host
without a separate, explicit operator authorisation.

When the operator does authorise a narrow read-only guard exercise:

1. select one explicitly authorised candidate;
2. verify its current identity;
3. establish the required maintenance scope with the operator;
4. evaluate the ownership;
5. acquire and verify a read-only descriptor;
6. execute **no** data-plane operation;
7. release the descriptor.

No SMART test. No surface read. No storage modification.

If the deployment does not provide sufficient ownership visibility or
maintenance coordination, report the guard as unavailable or
indeterminate. That is a correct result, not a failure of the procedure.

## Stage D — the evidence verification

* Validate every generated document independently against the published
  contracts.
* Verify every artefact hash.
* Compare the positive ownership results with the independently known host
  storage relationships.
* Ensure that every negative or incomplete result is reported with its
  actual limitation.

The raw host graph stays private. The operator may provide a sanitised
summary for the repository.

## The Tier B kernel fixture (optional, isolated runner)

The kernel block-device behaviour of the descriptor path can be qualified
on an isolated runner with an invocation-owned file-backed loop device:

1. create an empty file owned by the invocation;
2. attach it to a **new** loop device and record the allocated device
   identity;
3. verify that the allocated identity belongs to this invocation before
   every cleanup operation;
4. exercise the descriptor acquisition, the `fstat` identity, the disk
   sequence retrieval, the read-only geometry ioctls and the descriptor
   cleanup;
5. detach the loop device and remove the file.

Never attach an existing user file, never operate on an existing loop
device, never clean up loop devices globally, and never touch a physical
disk. A loop device does not establish SAS firmware behaviour.
