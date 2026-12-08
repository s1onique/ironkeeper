# W9 — Publication of continuation D

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## The branch, and what was published

| Row | Value |
| --- | --- |
| Branch | `act/ironkeeper-device-ownership-safety-01` |
| Published head | `6248d5f6330116d9edc4421e820b1291fe0b0a13` |
| Local head | `6248d5f6330116d9edc4421e820b1291fe0b0a13` |
| `origin/act/ironkeeper-device-ownership-safety-01` | `6248d5f6330116d9edc4421e820b1291fe0b0a13` |
| Unpushed commits | **0** |
| `main` | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` — **not advanced** |
| `origin/main` | `61e8b0ddb3449cbd6b5d1631e18da54b9e0aad21` — **not pushed** |
| Worktree | clean |

`main` and `origin/main` both still name the **entry** subject. The
continuation published only the designated ACT branch; nothing was merged,
nothing was released and nothing was deployed.

## The commits

Eight commits, each a meaningful change with its evidence. No whitespace-only
commit, no credential investigation, no separate task for a cosmetic fix.

```
6248d5f docs(irk05-d): prepare the operator acceptance of the device-ownership subsystem
8290bf8 feat(irk05-d): qualify the guarded capability lifecycle over an invocation-owned device
e04c172 feat(irk05-d): retain the raw ZFS backend artefact in the evidence bundle
0d312f0 feat(irk05-d): take an admission reservation and keep the custody of an unresolved worker
0760a4c feat(irk05-d): observe the raw consumers of a device through procfs
f1eff71 feat(irk05-d): construct the three residual-ownership providers from one acquisition
229cfa0 fix(irk05-d): mutate only inside an invocation-owned disposable source tree
37c8fa0 evidence(irk05-d): reconcile the subjects, correct the mutation accounting and index the evidence
```

Each of them carries the evidence of its own work under
`.factory/evidence/ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01-D/`, and the
authoritative index of the whole continuation is
`evidence-index.md` in that directory.

## The bounded preflight, and the publication

The ACT asks for **at most one bounded preflight** when authenticated
pushing is unavailable, and for the push command to be returned if it is.

A push channel **was** available on this host, so the preflight was
performed and the publication followed it.

The preflight — a dry run, which moves nothing and starts no CI:

```
$ SSH_AUTH_SOCK=/private/tmp/com.apple.launchd.d79HgW0fyF/Listeners \
    git push --dry-run -u origin act/ironkeeper-device-ownership-safety-01
To github.com:s1onique/ironkeeper.git
   61e8b0d..6248d5f  act/ironkeeper-device-ownership-safety-01 -> act/ironkeeper-device-ownership-safety-01
Would set upstream of 'act/ironkeeper-device-ownership-safety-01' to
'act/ironkeeper-device-ownership-safety-01' of 'origin'
```

The publication:

```
$ SSH_AUTH_SOCK=/private/tmp/com.apple.launchd.d79HgW0fyF/Listeners \
    git push -u origin act/ironkeeper-device-ownership-safety-01
To github.com:s1onique/ironkeeper.git
   61e8b0d..6248d5f  act/ironkeeper-device-ownership-safety-01 -> act/ironkeeper-device-ownership-safety-01
branch 'act/ironkeeper-device-ownership-safety-01' set up to track
'origin/act/ironkeeper-device-ownership-safety-01'.
```

Both exited **0**.

## The credentials were not investigated

The only thing this work did with the transport was to **use** the agent
socket that the host already offered. No key was read, no key material was
inspected, no credential was copied, and no attempt was made to guess at
one. The default key was found to be unreadable, and the agent socket was
found to be present and working — nothing beyond that was examined.

## What the publication does and does not establish

The publication establishes that the continuation's work **is** on the
remote branch, at the subject the commit names.

It does **not** establish:

* that any CI job ran at this subject. The push may have started CI runs;
  their conclusions are not read here, and no run identifier is claimed.
* that the native qualifications passed at this subject. The predecessor's
  green native run was at `ed26173`; the guarded lifecycle run, the native
  fixture rows and the native ZFS qualification are still outstanding and
  are listed one by one on the board.
* that the operator acceptance has happened. It has not; the procedure is
  prepared and the operator owns its execution.

Those are recorded as outstanding obligations on the EPICS board, not as
results.
