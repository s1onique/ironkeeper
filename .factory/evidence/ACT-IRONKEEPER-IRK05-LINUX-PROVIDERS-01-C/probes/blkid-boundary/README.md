# Probe, not a build input

Nothing here is compiled by any repository gate, and no gate looks at this
 directory. These files exist so the C block that `blkidapi.nim` emits can be
 compiled and exercised on a host that has no libblkid and no POSIX nameless
 semaphore (macOS: `sem_init` fails with ENOSYS).

- `harness.c` includes the emitted block verbatim and drives it through the
  boundary's scenarios against a stand-in libblkid whose answers the scenario
  supplies. It witnesses the boundary's own state machine, framing, bounds and
  custody handling. It says nothing about the real library.
- `stub/blkid/blkid.h` is a hand-written stand-in header whose numbers are
  placeholders. The production module never hard-codes any of them: it reads each
  code back from the target's own header, so a build against a different util-linux
  gets that library's values. This file must never be mistaken for a vendored copy
  of the real header, and it is not a substitute for compiling against the target.
- `stub/semaphore.h` supplies the semaphore primitives the boundary uses because
  this host does not implement them.

Run it:

```sh
sed -n '/{\.emit: """/,/^  """\.}/p' src/ironkeeper/storage/safety/blkidapi.nim \
  | sed '1d;$d' > emit.c
cc -std=gnu11 -Wall -I probes/blkid-boundary/stub probes/blkid-boundary/harness.c -o harness
./harness
```

The captured run is in `../../blkid-boundary-harness.log`. Native libblkid
qualification is a different thing and happens on Linux.
