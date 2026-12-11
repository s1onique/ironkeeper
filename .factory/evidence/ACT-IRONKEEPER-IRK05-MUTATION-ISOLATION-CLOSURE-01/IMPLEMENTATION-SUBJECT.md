# Implementation subject

**Entry HEAD:** `ba7765b80aebdf49890d3c2cca822df514967572`
**Preserved predecessor implementation subject:** `8582223dd2664c6ed04c6d43707718148558ed3a`
**Remote branch HEAD observed at entry:** `4e2214acd1c38f12e1da204548754409f8cf463e`

The commit that introduces the correction is the commit immediately following
the entry HEAD on `act/ironkeeper-device-ownership-safety-01`, i.e.

    git log --format=%H -1  ba7765b8..HEAD   # the correction subject
    git log --format=%H -2  ba7765b8..HEAD   # the correction subject and this record

`IMPLEMENTATION-SUBJECT.txt` in this directory carries the resolved identities
verbatim, written by the commit that follows the correction.

## What changed

| Path | Change |
| --- | --- |
| `tools/gate_storage_non_vacuity.sh` | publication consolidated into one terminal stage after the last restoration; publication withheld on a failed campaign; mutation obligation discharged after verification; selection verdict states targeted vs complete |
| `tools/mutation_publication_probe.sh` | **new** — executes a whole campaign of the real runner with an instrumented `cp`/`mv` and a digest-baking stand-in compiler, and reports the publication boundary |
| `tools/gate_mutation_isolation.sh` | obsolete textual assertion replaced by executable observations plus three negative controls, a structural assertion with an explicit missing-result diagnostic, and an unknown-selection refusal witness |
| `EPICS.md` | the terminal ACT recorded separately from the still-open IRK-05 epic |
| `.factory/evidence/ACT-IRONKEEPER-IRK05-MUTATION-ISOLATION-CLOSURE-01/` | this record, the witnesses, and the executed logs |

## Publishing this branch (no usable credential on this workstation)

No credential is created and no other repository is substituted. The operator
command, run from the repository root:

    git push origin act/ironkeeper-device-ownership-safety-01

The remote is a **public repository** whose `git` operations answer `Permission
denied (publickey)`. The unauthenticated contents API cannot create a ref, and
the token previously tried by the predecessor was rejected. Publication is
therefore an operator action.
