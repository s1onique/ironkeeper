/* The pinned-namespace boundary of the mount-namespace provider.
 *
 * This header carries the **definition** of the pinned acquisition, so that
 * every translation unit which calls it sees the definition. Nim places an
 * emitted block into the translation unit of the module that *uses* the
 * symbol it declares, so a block emitted at module scope of the Nim module
 * lands in that module's own unit while the call is emitted into the unit of
 * whoever calls the procedure - two different units, and the definition
 * would be invisible to the call. A header is the arrangement that puts
 * them in the same unit.
 *
 * The acquisition enters the namespace on the given descriptor and
 * publishes that namespace's own `mountinfo` into the given descriptor. The
 * parent process never enters the namespace itself: only the forked child
 * does, and the child exists only for the duration of the read.
 *
 * The namespace flag is the system's own `CLONE_NEWNS`, read back from the
 * Linux headers rather than written from memory. `CLONE_NEWNS` is a Linux
 * constant and is not declared by POSIX `<sched.h>`, so a platform that
 * does not declare it does not compile this boundary at all.
 *
 * The return code is the child's own answer: 0 when the namespace was
 * entered and its document was published, and a negative value when it was
 * not. A namespace that was not entered truthfully stays **unknown** in the
 * parent - it is never reported as having no mounts.
 */

#ifndef IRONKEEPER_MOUNTS_H
#define IRONKEEPER_MOUNTS_H

#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#if defined(__linux__)
#include <fcntl.h>
#include <linux/sched.h>

static int irk_pinned_mountinfo(int ns_fd, int out_fd) {
  if (setns(ns_fd, CLONE_NEWNS) != 0) return -1;
  /* The `mountinfo` is read through the **procfs descriptor** that was
   * opened against the host's `/proc`, not through the pathname
   * `/proc/self/mountinfo`.
   *
   * A member of a namespace may be **chrooted**: its root may not contain a
   * `/proc` at all, or may contain one that belongs to another tree. After
   * `setns` the child's root is unchanged, so the pathname `/proc/self/...`
   * resolves inside that root - and the document that answers is the
   * chroot's view of the procfs, or no document at all when the chroot has
   * no `/proc`. That is the case this boundary exists for: a chrooted
   * representative publishes **zero** records of a namespace whose pinned
   * observation establishes the whole of it.
   *
   * The descriptor is opened **before** the namespace is entered, so it
   * keeps referring to the host's procfs. The child is in the namespace it
   * entered, so the document the descriptor yields is the namespace's own
   * `mountinfo` - the whole of it, not the chroot's view of it.
   *
   * The descriptor is inherited from the parent, which opens it before the
   * fork; the child closes it after the read and the parent closes it after
   * the child is reaped. */
  int proc_fd = open("/proc", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (proc_fd < 0) return -2;
  int mountinfo_fd = openat(proc_fd, "self/mountinfo", O_RDONLY | O_CLOEXEC);
  close(proc_fd);
  if (mountinfo_fd < 0) return -3;
  FILE *stream = fdopen(mountinfo_fd, "r");
  if (!stream) {
    close(mountinfo_fd);
    return -3;
  }
  char buffer[65536];
  size_t got;
  while ((got = fread(buffer, 1u, sizeof(buffer), stream)) > 0u) {
    ssize_t written_bytes = write(out_fd, buffer, got);
    if (written_bytes < 0) { fclose(stream); return -4; }
  }
  fclose(stream);
  return 0;
}
#endif

#endif /* IRONKEEPER_MOUNTS_H */
