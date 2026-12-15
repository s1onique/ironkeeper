# W3 — Final source freeze

## Published identities

```text
FINAL_IMPLEMENTATION_COMMIT=f78078b861447bd6e72bcc13f6f9d56f6e577d69
FINAL_IMPLEMENTATION_TREE=eead65722c0239a9fd2b26c151024f7a58885114

PRODUCT_SUBTREE_IDENTITY=(src)    dae65b77a8e05ecd23f6c0d44854f007edcc5a26
TEST_SUBTREE_IDENTITY=(tests)     da489b75ee51495624846afc2c8f07608050dc3d
SCHEMA_SUBTREE_IDENTITY=(schemas) 05ceda8c2ecc2cee2eba83161fb136f13acef7ca
GATE_TOOL_SUBTREE_IDENTITY=(tools) 8bd978800b517c1362fcb64204b65dfb7c5af130
EVIDENCE_SUBTREE_IDENTITY=(.factory/evidence)
                                  5fe3f97d832dfc31a098fb280e4178c51c5fe11e

ENTRY_HEAD=da0543ff32ea161c8d5636c91826dbd7c9fd3e80
PARENT_OF_FREEZE=17adc94   (W0 evidence commit)
```

## Frozen flags

```text
DASHBOARD_SOURCE_FROZEN=true
EVIDENCE_CONTRACT_FROZEN=true
OPERATIONAL_ORACLE_FROZEN=true
QUALIFICATION_RUNNER_FROZEN=true
```

## What the freeze commit contains

Thirteen paths, added by explicit pathspec — no blanket `git add`:

```text
src/ironkeeper/service/dashboard.nim                F13 diagCacheAdmissible
src/ironkeeper/service/state.nim                    F12 diagnosticReceiptFailure, F14 linkEscape
tests/operational/w2_witness.py                     F15 unparsed conservation
tests/unit/service_evidence_finalization_tests.nim  RV10-RV18, SY09-SY14
tools/gate_mutation_isolation.sh                    F16 canonical root
tools/mutation_publication_probe.sh                 F16 canonical root
.framework evidence (7 files)                       W2 witnesses, logs, reversals, authored accounts
```

## Pre-freeze gates actually executed

```text
F12/F14 Nim suite (pinned Nim 2.4.2, --mm:orc, -d:IRK_BLKID=1)   198 checks, exit 0
  same suite with the F14 guard neutralised                       exit 1, 4 SY assertions RED
  restored                                                       198 checks, exit 0
F13 FC01-FC12 against the served script (jsc)                    12/12 PASS; 6 RED with the old guard
W2 L01-L16 against the served script (jsc)                       16/16 PASS
R01-R04 reversals                                                RED with verified restoration
py_compile tests/operational/w2_witness.py                       clean
bash -n both mutation tools                                      clean
```

## Hygiene

Every one of the thirteen paths was scanned byte-level: zero trailing
whitespace, one final newline, no CRLF. Raw captured evidence was not modified.

## Tracked-artefact check

```text
git ls-files | grep -E '(__pycache__|\.orig$|\.rej$|\.pyc$|/tmp/|oracle-R0|served-R04)'
  -> no matches
git status --porcelain -> empty
```

`gitleaks-report.json` is tracked at the repository root, but it was already
present at `ENTRY_HEAD` (introduced by `37c8fa0`) and was **not** touched by this
freeze commit. It is conserved, not introduced here.

## Clean qualification checkout

```text
path              /tmp/irk-qual  (git clone --no-hardlinks --no-local)
HEAD              f78078b861447bd6e72bcc13f6f9d56f6e577d69
tree              eead65722c0239a9fd2b26c151024f7a58885114
src/tests/schemas/tools subtrees identical to the frozen identities
git status        empty
```

A complete checkout with all fixtures, not a partial source export.

## Descendant policy

This document is committed as an **evidence-only descendant**. If a later commit
adds it, the qualified subtrees above remain identical and
`FINAL_IMPLEMENTATION_COMMIT` stays the product subject for W4. Any change to
`src`, `tests`, `schemas` or `tools` supersedes the subject and requires explicit
supersession plus requalification.
