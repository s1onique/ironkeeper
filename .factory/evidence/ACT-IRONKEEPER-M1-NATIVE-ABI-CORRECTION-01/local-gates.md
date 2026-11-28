# The local gates

The following gates were run locally on the corrected subject:

| gate | result |
|---|---|
| the build of the two application variants and the three test binaries | green |
| the unit suite | green, 77 checks of the new `storage-native` suite |
| the contract suite | green |
| the compiled-CLI integration suite | green, 113 checks |
| the schema drift check | green, 10 schemas without drift |
| the storage non-vacuity gate | green, 16 mutations |

The non-vacuity gate reverses each correction and shows that its
witness fails:

  * the identity conflict refusal;
  * the exact counter precision;
  * a missing counter is never a zero;
  * the backend deadline;
  * the SMART exit bitmask;
  * the SCSI protection mapping;
  * the production binary has no test seams;
  * the pipe stream identity;
  * the trailing zero of a capacity;
  * a missing protection field;
  * the health status is not an acquisition failure;
  * the ATA world-wide name is reconstructed;
  * the trust policy of the parent is enforced;
  * the manifest is never overwritten;
  * the directory-only open refuses a regular file.

The last five mutations are new: they are the non-vacuity witnesses of
the corrections of this ACT.

## The gates that need CI

The authoritative validator qualification, the independent schema
validation and the secret scan need the pinned dependency and the
upstream conformance corpus. They run in the CI workflow of the branch.
