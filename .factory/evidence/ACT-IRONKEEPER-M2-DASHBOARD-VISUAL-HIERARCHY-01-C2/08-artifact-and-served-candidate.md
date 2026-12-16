# C2 - W7: qualified artifact and served candidate

DISPOSITION: NOT_EXECUTED. No qualified artifact exists and no candidate was
replaced.

## What was built

One scratch witness binary: `/root/irk-c2-w2/build/ironkeeper`, 4248528 bytes,
built from commit 2356870ac7a316c3cb5f89f697e050dee0f3a249 with Nim 2.4.2,
ORC, Linux amd64, and the build's own provenance line
`embedded source subject: 2356870... (qualified=0, dirty=0)`. The executable
reported its own digest as
`153f927a09d0bf60087fa99894f122af9b36c59c7bebfc5279f5ea5b3bfca0ef`.

This binary is a **witness fixture**. It was built without `IRK_BLKID=1`, it is
not staged, its linkage and seam exclusion were not verified, and it is not
offered as a release candidate. Its only purpose was to serve the W2 campaign.

## What was NOT done

* no authoritative successor built with the production variant requirements;
* no ELF/Build-ID, libblkid linkage or metadata-writer exclusion verification;
* no seam-detection detecting control;
* no detector-record applicability reconciliation against the linked libblkid
  (the conserved record does not name `sas-used-v2` or any SAS candidate);
* no staging under `/root/ironkeeper-staging/<commit>/`;
* no replacement of the 19188 successor, and no restart of it;
* no live HTTP/RPC campaign against a real candidate route set.

The 19187 comparison instance and the 19188 successor are both UNCHANGED and
still running as observed at entry (0a81b159... and 4b15eea8... respectively).
Nothing was stopped, because replacing a preview requires an isolated boundary
that W1 did not establish.

## Consequence

C223, C224, C225, C226 and C227 are unestablished. `IRONKEEPER_DASHBOARD_SERVING_
CONTRACT_INCOMPLETE` would not even be claimable: there is no qualified artifact
whose serving could be incomplete.
