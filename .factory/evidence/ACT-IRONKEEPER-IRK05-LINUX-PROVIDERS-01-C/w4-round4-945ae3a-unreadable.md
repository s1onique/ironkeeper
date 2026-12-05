# W4 round 4 — `945ae3a` published, but its runs could NOT be read

## What was published

`945ae3a` widened the libblkid witness's crash context: the tail grew from 12 to 40
lines and the Nim stack-trace frames are extracted separately, because Nim writes its
trace to stderr and that interleaves with the buffered stdout of the passing suites.
It was verified locally (`ci.yml` parses under `yaml.safe_load`; all 44 `run:` blocks
pass `bash -n`) and pushed:

```
2f88ca7..945ae3a  act/ironkeeper-device-ownership-safety-01 -> act/ironkeeper-device-ownership-safety-01
```

It triggered `ci` run `47572360981` and `kernel-qualification` run `47572361051`.

## The runs were NOT read to a terminal conclusion

The unauthenticated GitHub API answered `403`:

```
{"message":"API rate limit exceeded for 91.108.240.12. ...
           Authenticated requests get a higher rate limit."}
HTTP=403
core: {'limit': 60, 'remaining': 0, 'used': 60}
```

This session has no API credential — the git key path is unreadable
(`Operation not permitted`) and the operator agent socket carries SSH keys, not an API
token — and the ACT forbids credential reconnaissance, so no other credential was
sought. The rate limit resets at epoch `1796509984`.

**Nothing is claimed about `945ae3a`.** Whether the widened capture now shows the
traceback frames, and whether the crash is diagnosable from them, is **unobserved**.
`LIBBLKID_NATIVE_QUALIFICATION` remains **not passed**, and this record exists so that
no later reader mistakes an unread run for a passing one.

## What IS established, from runs that were read

* `2f88ca7` — `kernel-qualification` **completed success** on both architectures
  (jobs `145837155179` amd64, `145837155377` arm64), confirmed twice: by a direct API
  read and by the terminal output of the bounded waiter. This is the first green
  `kernel-qualification` on this branch. `NATIVE_DEVICE_ABI_QUALIFICATION` is **passed**.
* `2f88ca7` — the libblkid witness's crash context became visible for the first time
  (check run `145837155806`, 12 annotations): six suites pass in order, then a Nim
  `Traceback (most recent call last)` and `SIGSEGV` as `storage-blkid-native` begins,
  before any fixture row prints. The crash is **located** to that suite's entry and
  **not diagnosed**.
