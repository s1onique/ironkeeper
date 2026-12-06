# Publication preflight — ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 continuation C

Branch: `act/ironkeeper-device-ownership-safety-01`
Local head: `dd5169437adb8a1715e0386e8da9ac11a5911793`

## One bounded push preflight was performed

```
$ git push --dry-run -u origin act/ironkeeper-device-ownership-safety-01
Load key "/Volumes/UserData/Users/chistyakov/.ssh/id_rsa": Operation not permitted
Load key "/Volumes/UserData/Users/chistyakov/.ssh/id_ed25519": Operation not permitted
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.
```

The agent sandbox cannot read the operator's SSH keys (`Operation not permitted` on the key file), so the
authenticated push is **unavailable** from here. No credential reconnaissance was performed beyond this
single bounded preflight.

## Divergence from the published branch

| Measure | Value |
|---|---|
| Commits ahead of `origin/act/ironkeeper-device-ownership-safety-01` | 15 |
| Commits behind | 0 |

The branch is a strict fast-forward over the published remote head: nothing was rewritten and
`main` was neither advanced nor pushed.

## The operator command

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```
