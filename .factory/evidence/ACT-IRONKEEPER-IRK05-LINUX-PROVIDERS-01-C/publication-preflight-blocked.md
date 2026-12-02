# Publication preflight — why the native CI rows stay unexecuted

One bounded preflight was performed, as the ACT allows when authenticated
publication is unavailable. Nothing else about credentials was probed.

```
$ GIT_TERMINAL_PROMPT=0 git push --dry-run -u origin act/ironkeeper-device-ownership-safety-01
Load key "…/.ssh/id_ed25519": Operation not permitted
git@github.com: Permission denied (publickey).
fatal: Could not read from remote repository.

Please make sure you have the correct access rights,
and the repository exists.
```

The failure is what it looks like: this session cannot read the key file at all
(`Operation not permitted` on the key itself), so there is no authenticated channel
to `git@github.com:s1onique/ironkeeper.git`. That is an environment boundary, not a
product failure, and it was not worked around — no other credential was sought, no
other remote was tried, and no CI verdict was inferred.

One trap worth recording: the shell status of that invocation printed `0`, because
the pipeline ended in `tail` rather than in `git`. The authoritative observation is
the `Permission denied (publickey)` text above. It is written down here so that no
one reads that zero as a successful preflight.

Consequences that stay open and are **not** claimed:

* no CI run id exists for any commit on this branch, so `NATIVE_AMD64_CI`,
  `NATIVE_ARM64_CI` and `KERNEL_QUALIFICATION_RUN_IDS` are unexecuted;
* the `libblkid-qualification` job — owned loop association, `pvcreate` and `mdadm`
  producer fixtures, header and SONAME read-back, artifact linkage and
  writing-interface read-back — has never run, so every native libblkid row stays
  unexecuted and the `zfs-label` row stays a declared gap;
* the Linux secret scan (the `linux_x64` gitleaks build) and the Linux-side
  mutation inventory still owe their own verdicts.

The command that would start all of it, for the operator:

```sh
git push -u origin act/ironkeeper-device-ownership-safety-01
```

Nothing was merged, `main` was not advanced, and no local VM, emulator or
operator-host loop device was used as a substitute for that evidence.

## Superseded by the published run

This file records the state while publication was unavailable. Publication later succeeded with an
operator-provided agent socket, and native CI ran: run ids `46835339330`, `46836980191`,
`46838309916` (`ci`) and `46614039997`, `46835339410`, `46836980256`, `46838309901`
(`kernel-qualification`). The `libblkid-qualification` job has run on both architectures: its
contract, header-compile and linkage steps pass, its witness steps fail. The executed facts are in
`w4-native-ci-published-run.md`; the sentences above are kept as the point-in-time record.

