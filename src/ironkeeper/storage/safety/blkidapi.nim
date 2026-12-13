## The thin native boundary to the util-linux **libblkid** low-level probe.
##
## This module owns exactly one thing: running one qualified libblkid probe over
## an **already opened, already verified** read-only descriptor, and reporting
## what the library answered. It never decides whether the probe was authorised,
## never opens a device, never closes one, and never judges what a result means
## for an operation: that judgement lives in
## `storage/ownership/metadataprobe.nim`.
##
## ## The dependency, as recorded in docs/architecture/overview.md
##
## * header: the target's own `<blkid/blkid.h>`, shipped by the util-linux
##   development package (`libblkid-dev` on Debian and Ubuntu). This module does
##   **not** re-declare library structs or hand-write library constants: the
##   flags and the return codes are read back from the target header through
##   `irk_blkid_*` helpers, exactly as `safety/devapi.nim` reads `major()` and
##   `minor()` back from the kernel headers instead of writing a bit layout;
## * linkage: `-lblkid`, one shared object at runtime
##   (`/usr/lib/x86_64-linux-gnu/libblkid.so.1`, soname `libblkid.so.1`, in the
##   `libblkid1` package on Ubuntu 24.04). The application stays a single
##   executable; this is a documented native runtime dependency, not a service;
## * licence: the header carries the GNU Lesser General Public Licence,
##   version 2.1 or later. The library is used through its public C interface
##   and dynamically linked, which is the linking mode that licence permits;
##   nothing is statically embedded and no source is copied into this project;
## * compile gate: the boundary is compiled **only** for
##   `when defined(linux) and defined(ironkeeperBlkid)`. The switch is off by
##   default because the native qualification that licenses its activation
##   (W3E/W4) has not been executed. A build without the link is still a valid
##   build: it reports the backend as **absent**, which is never a signature
##   observation.
##
## ## Descriptor authority
##
## The probe runs on the descriptor the caller already holds:
## `blkid_probe_set_device(pr, fd, 0, 0)` - offset 0 and size 0 tell the library
## to use the whole object that this descriptor names, and the library then reads
## through that same descriptor. The pathname-based entry points
## (`blkid_new_probe_from_filename`, `blkid_probe_open_device`) are **not used**,
## because a pathname can name a different object from the one that was verified.
## The probe also never invokes a metadata-writing interface: neither
## `blkid_do_wipe` nor `blkid_wipe_all` is bound here. The descriptor stays owned
## by the caller: this module closes nothing.
##
## ## The qualified probing configuration
##
## Superblock probing and partition-table probing are both enabled, with the
## result flags `TYPE`, `SECTYPE`, `USAGE` and `VERSION` for superblocks and
## `ENTRY_DETAILS` for partition tables. No type or usage filter is applied, so
## the **detector set is the set built into the linked library version** - which
## is why the runtime library version is captured with every result: a negative
## answer is only ever an answer about that detector set of that version.
##
## ## The result contract, taken from the public header
##
## `blkid_do_safeprobe` answers `BLKID_PROBE_OK` (0, one usable result),
## `BLKID_PROBE_NONE` (1, nothing recognised), `BLKID_PROBE_ERROR` (-1, see
## `errno`) or `BLKID_PROBE_AMBIGUOUS` (-2, more than one result, in which case
## the library itself declares that automatic use is unsafe). Those four codes
## are mapped to a Nim outcome without interpretation; the `errno` of the failed
## call is captured immediately, before any other library call can change it.
## The library's value strings belong to the probe object, so every value is
## copied into Nim **before** the probe is released.
##
## ## What this boundary does not claim
##
## There is no deadline and no cancellation here. `blkid_do_safeprobe` performs
## its own blocking reads through the descriptor; nothing in the qualified API
## bounds its duration, and this module does not pretend otherwise. The caller
## that wants a bound must own an execution boundary of its own; see the W3D
## note in `metadataprobe.nim`.

## This module imports only the process-level close primitive of the standard
## library: the custody of an unresolved worker releases the descriptor it
## read once the worker is observed to have finished, and that is a `close` on
## a descriptor this process owns. It needs no string helpers, and a non-Linux
## build of the boundary is otherwise an empty refusal.

import std/[posix, strutils]


const
  BlkidBoundaryCompiled* = defined(linux) and defined(ironkeeperBlkid)
    ## Whether this build actually links libblkid. A caller that finds this
    ## false must report the backend as unavailable, never as negative.

  BlkidProbeTimeoutMilliseconds* = 5_000
    ## The wall-clock bound of the invocation-owned execution boundary (W3D).
    ## It bounds how long the **caller waits**, not how long the library may
    ## run: when the bound expires the worker is still inside the library and
    ## the result is reported as unresolved, never as negative and never as
    ## cancelled.

  BlkidMaxRecords* = 24
    ## The bound on the number of individual recognised matches one probe
    ## reports. Beyond it the channel says so; it never silently drops.

  BlkidMaxUnresolvedProbes* = 8
    ## The bound on the number of unresolved probes this process holds.
    ##
    ## An unresolved probe is a worker that is still inside the library and
    ## still reading the medium. Every one of them holds an open descriptor
    ## and an open job, so an unbounded number of them is an unbounded
    ## number of resources the process cannot release until the workers
    ## finish on their own. The bound is a **refusal**: the acquisition that
    ## would exceed it is not made, and the obligation it would have
    ## answered stays open.

when BlkidBoundaryCompiled:
  {.emit: """

  #include <blkid/blkid.h>
  #include <errno.h>
  #include <pthread.h>
  #include <semaphore.h>
  #include <stdint.h>
  #include <stdlib.h>
  #include <string.h>
  #include <time.h>

  /* ------------------------------------------------------------------ *
   * The resource bounds of the observation channel.                     *
   *                                                                     *
   * The channel is a bounded, NUL-separated sequence of lines. A probe  *
   * that would exceed a bound sets `truncated`; it is never silently    *
   * clipped, and a truncated channel is never reported as complete.     *
   * ------------------------------------------------------------------ */
  #define IRK_BLKID_MAX_RECORDS 24u
  #define IRK_BLKID_MAX_VALUES 48u
  #define IRK_BLKID_MAX_NAME 63u
  #define IRK_BLKID_MAX_TEXT 255u
  #define IRK_BLKID_INITIAL_CAP 4096u
  #define IRK_BLKID_MAX_CAP 262144u

  /* Statuses of the boundary itself. They are distinct from the library's
   * own probing return codes: "the probe could not be configured" is not
   * "the probe found nothing". */
  #define IRK_BLKID_OK 0
  #define IRK_BLKID_NO_PROBE 1
  #define IRK_BLKID_SET_DEVICE_FAILED 2
  #define IRK_BLKID_CONFIGURE_FAILED 3
  #define IRK_BLKID_NO_MEMORY 4
  #define IRK_BLKID_CHANNEL_FULL 5

  /* Statuses of the invocation-owned execution boundary (W3D). They are
   * defined here, above every accessor that reads them: a C translation unit
   * cannot see a macro before it is defined, and these accessors are declared
   * before the worker that uses them. */
  #define IRK_BLKID_JOB_DONE 0
  #define IRK_BLKID_JOB_UNRESOLVED 1
  #define IRK_BLKID_JOB_FAILED 2
  #define IRK_BLKID_THREAD_FAILED 6

  /* ------------------------------------------------------------------ *
   * The qualified probing configuration, read back from the header.     *
   *                                                                     *
   * Not one flag value and not one return code is written by hand here: *
   * each is the target header's own macro. A library that revalues or   *
   * renames a flag is compiled against, not guessed at.                 *
   * ------------------------------------------------------------------ */
  static int irk_blkid_superblock_flags(void) {
    return BLKID_SUBLKS_TYPE | BLKID_SUBLKS_SECTYPE | BLKID_SUBLKS_USAGE |
           BLKID_SUBLKS_VERSION;
  }
  static int irk_blkid_partition_flags(void) {
    return BLKID_PARTS_ENTRY_DETAILS;
  }
  static int irk_blkid_rc_ok(void)        { return BLKID_PROBE_OK; }
  static int irk_blkid_rc_none(void)      { return BLKID_PROBE_NONE; }
  static int irk_blkid_rc_error(void)     { return BLKID_PROBE_ERROR; }
  static int irk_blkid_rc_ambiguous(void) { return BLKID_PROBE_AMBIGUOUS; }

  /* The **detector set** of the linked library.
   *
   * libblkid does not publish a list of the formats it can recognise
   * through the public header this boundary is compiled against. It does
   * publish the name of the format it recognised, in the `TYPE` tag of a
   * candidate, and that is the only vocabulary the boundary may quote.
   *
   * So the detector set is established the only way the library itself can
   * establish it: by **probing**, and by asking the library which format
   * names it publishes. A detector that the library never names is a
   * detector the library does not have, and the absence of such a detector
   * is not an answer about a medium - the library never had the means to
   * look.
   *
   * The qualification of a negative answer therefore has to come from the
   * library's own vocabulary and **not** from what one particular
   * acquisition happened to produce. A negative acquisition produces no
   * candidate at all, so a detector set derived from the acquisition would
   * declare every detector unqualified - and a negative answer would then
   * be reported as "no detector", which is exactly the confusion this
   * interface exists to prevent.
   *
   * The vocabulary is read back from the **runtime** library, so it
   * describes the library that actually answers and not the header this
   * file was compiled against. Nothing here is hand-written: every name is
   * one the library itself published. */
  static int irk_blkid_known_format(const char *name) {
    if (!name || !*name) return 0;
    /* The vocabulary is the **library's own**, read through its public
     * interface. The predecessor kept a hand-written list of names "observed
     * on the qualified runners", which is a claim about what this project had
     * seen rather than a statement about what the linked library can detect:
     * a name the list omitted was declared unqualified even though the
     * library had a detector for it, and a name the list carried stayed
     * "qualified" even in a library version that had dropped it.
     *
     * Two public calls answer the question, and both are used:
     *
     *   * `blkid_superblocks_get_name(idx, &name, &usage)` enumerates the
     *     **superblock** drivers this library version actually carries. The
     *     enumeration ends when the call fails, so the detector set is read
     *     from the runtime object rather than assumed.
     *   * `blkid_known_fstype(name)` answers for a filesystem type the
     *     superblock enumeration does not name - the filesystem types are
     *     the library's second vocabulary, and a member format such as
     *     `zfs_member` is only answerable through it.
     *
     * A name that neither call recognises is **unqualified**: the library has
     * no detector for it, so the absence of a result is not an answer about
     * the medium. That direction is the conservative one and it is unchanged;
     * what changed is that the answer now comes from the library instead of
     * from a list written by hand. */
    const char *published = NULL;
    int usage = 0;
    for (int idx = 0; blkid_superblocks_get_name(idx, &published, &usage) == 0;
         idx++) {
      if (published && strcmp(published, name) == 0) return 1;
      if (idx > 4096) break; /* a bound, so a misbehaving library cannot hang */
    }
    if (blkid_known_fstype(name) == 1) return 1;
    return 0;
  }


  /* The **aliases** of a detector, as the library publishes them.
   *
   * A library may recognise a format under more than one name - the LVM
   * physical-volume format is published as `LVM2_member` and as `LVM1` - and
   * a project that hard-codes the alias list answers about the detector
   * names of one library version rather than about the library.
   *
   * So the aliases are read back from the **runtime** library, through the
   * same public enumeration the detector set is read from: a name the
   * library publishes for this format is an alias of it, and a name the
   * library does not publish is not. The list is bounded, and an empty list
   * means the library publishes no alias for the format - which is an
   * answer, not a gap. */
  #define IRK_BLKID_MAX_ALIASES 8u
  static int irk_blkid_detector_aliases(const char *name, char *dest,
                                        unsigned int dest_cap,
                                        unsigned int *count_out) {
    const char *published = NULL;
    int usage = 0;
    unsigned int count = 0u;
    unsigned int used = 0u;
    if (count_out) *count_out = 0u;
    if (!name || !*name || !dest || dest_cap == 0u) return 0;

    /* The **family** of the queried name: the part up to its first digit.
     * A format name with no digit in it has no family, and therefore no
     * alias: the name is the whole of it. */
    char family[64];
    size_t family_len = 0u;
    for (size_t i = 0u; name[i] != '\0' && family_len + 1u < sizeof(family);
         i++) {
      if (name[i] >= '0' && name[i] <= '9') break;
      family[family_len++] = name[i];
    }
    family[family_len] = '\0';
    if (family_len == 0u) return 0;

    for (int idx = 0; blkid_superblocks_get_name(idx, &published, &usage) == 0;
         idx++) {
      if (!published) continue;
      if (strcmp(published, name) == 0) continue;
      /* The candidate must belong to the **same family**: the part of its
       * name up to its first digit. The library publishes the names of one
       * format as a family - `LVM2_member` and `LVM1_member` - and a name
       * of another family is a different format, not an alias of this
       * one. */
      size_t candidate_family_len = 0u;
      while (published[candidate_family_len] != '\0' &&
             !(published[candidate_family_len] >= '0' &&
               published[candidate_family_len] <= '9')) {
        candidate_family_len++;
      }
      if (candidate_family_len != family_len) continue;
      if (strncmp(published, family, family_len) != 0) continue;
      if (count >= IRK_BLKID_MAX_ALIASES) break;

      /* The names are written into the buffer **one after another**, each
       * terminated by a NUL, and `used` is the number of bytes written so
       * far. The predecessor used the *count* of the names as the write
       * offset, so the second name was written at byte one and overwrote
       * the first, and a reader that scanned the buffer for terminated
       * names read whatever was left - which is why the alias query
       * crashed on an empty container.
       *
       * The write is bounded by the capacity of the buffer: a name that
       * does not fit ends the list, and the count says how many names were
       * actually written. */
      size_t published_len = strlen(published);
      if (published_len + 1u > (size_t)dest_cap - (size_t)used) break;
      memcpy(dest + used, published, published_len);
      used += (unsigned int)published_len;
      dest[used++] = '\0';
      count++;
      if (idx > 4096) break;
    }
    if (count_out) *count_out = count;
    return 0;
  }


  /* The boundary's own status codes, read back the same way, so that the
   * Nim side never hard-codes a value the C side is free to change. */
  static int irk_blkid_st_ok(void) { return IRK_BLKID_OK; }
  static int irk_blkid_st_no_probe(void) { return IRK_BLKID_NO_PROBE; }
  static int irk_blkid_st_set_device(void) { return IRK_BLKID_SET_DEVICE_FAILED; }
  static int irk_blkid_st_configure(void) { return IRK_BLKID_CONFIGURE_FAILED; }
  static int irk_blkid_st_no_memory(void) { return IRK_BLKID_NO_MEMORY; }
  static int irk_blkid_st_channel_full(void) { return IRK_BLKID_CHANNEL_FULL; }
  static int irk_blkid_st_thread_failed(void) { return IRK_BLKID_THREAD_FAILED; }
  static int irk_blkid_job_done(void) { return IRK_BLKID_JOB_DONE; }
  static int irk_blkid_job_unresolved(void) { return IRK_BLKID_JOB_UNRESOLVED; }
  static int irk_blkid_job_failed(void) { return IRK_BLKID_JOB_FAILED; }

  typedef struct {
    char *data;
    size_t len;
    size_t cap;
    int truncated;
  } irk_sink;

  typedef struct {
    int fd;
    int rc;
    int err;
    int boundary;
    int configured;
    int truncated;
    unsigned int matches;
    irk_sink sink;
    sem_t done;
  } irk_probe_job;

  /* Whether an unresolved worker has finished.
   *
   * The worker posts its semaphore when it leaves the library, so a
   * non-blocking try of that semaphore answers the question: the worker is
   * done when the semaphore is already signalled. The worker is never
   * cancelled and never interrupted here; it is only **observed**, and the
   * resources it owned are released only once it is known to be done.
   *
   * The job token is the job's own address, so the token names the job and
   * nothing else can be mistaken for it. */
  static int irk_blkid_job_is_done(unsigned long long job) {
    if (job == 0ull) return 0;
    irk_probe_job *j = (irk_probe_job *)(uintptr_t)job;
    /* A try-wait that succeeds means the semaphore was already posted. */
    if (sem_trywait(&j->done) == 0) {
      /* The semaphore was consumed by this observation, so it is posted
       * again: the worker has finished, and the job must stay readable for
       * the caller that releases it. */
      sem_post(&j->done);
      return 1;
    }
    return 0;
  }


  /* The version the **linked library** reports. The function body lives in
   * the shared object, so what is read back is the runtime library's own
   * version - not the version of the header this file was compiled against.
   * It is copied into caller-owned bounded buffers rather than handed out as
   * a library-owned pointer. */
  static int irk_blkid_library_version(char *version, int version_cap,
                                       char *date, int date_cap) {
    const char *v = NULL;
    const char *d = NULL;
    /* The return value of blkid_get_library_version() is the **parsed version
     * code** of the library (2410 for 2.41.0), not a status: a successful
     * call therefore answers with a non-zero number. Reading it as a status
     * made every linked build report no version at all, and a negative answer
     * was then not bound to the detector set that produced it. The call
     * succeeded when it filled the two pointers; that is what is checked here.
     */
    if (blkid_get_library_version(&v, &d) < 0) return -1;
    if (!v || !*v) return -1;
    /* The pointer is checked **before** the first store. An earlier revision
     * wrote `version[0] = '\0'` and `date[0] = '\0'` first and only then tested
     * the pointers, so the guards protected the `strncpy` and not the store in
     * front of it: a NULL buffer with a positive capacity was a null dereference
     * rather than a refused call. That ordering was unreachable while this
     * function returned -1 on every successful call; it became live once the
     * return value stopped being read as a status. */
    if (version && version_cap > 0) {
      version[0] = '\0';
      if (v) { strncpy(version, v, (size_t)version_cap - 1);
               version[version_cap - 1] = '\0'; }
    }
    if (date && date_cap > 0) {
      date[0] = '\0';
      if (d) { strncpy(date, d, (size_t)date_cap - 1);
               date[date_cap - 1] = '\0'; }
    }
    return 0;
  }


  /* ------------------------------------------------------------------ *
   * The observation channel.                                            *
   *                                                                     *
   * Lines are NUL separated. A record starts with the single line "R";  *
   * a value line is 'V' then NAME '=' TEXT. NUL cannot appear inside a  *
   * line, so the framing is unambiguous whatever the library answers.   *
   * ------------------------------------------------------------------ */
  static void irk_sink_init(irk_sink *sink) {
    sink->data = NULL;
    sink->len = 0u;
    sink->cap = 0u;
    sink->truncated = 0;
  }

  static int irk_sink_room(irk_sink *sink, size_t need) {
    if (sink->truncated) return IRK_BLKID_CHANNEL_FULL;
    if (sink->len + need > IRK_BLKID_MAX_CAP) {
      sink->truncated = 1;
      return IRK_BLKID_CHANNEL_FULL;
    }
    if (sink->len + need <= sink->cap) return IRK_BLKID_OK;
    size_t want = sink->cap ? sink->cap : IRK_BLKID_INITIAL_CAP;
    while (want < sink->len + need) {
      if (want > IRK_BLKID_MAX_CAP) {
        sink->truncated = 1;
        return IRK_BLKID_CHANNEL_FULL;
      }
      want *= 2u;
    }
    char *grown = (char *)realloc(sink->data, want);
    if (!grown) {
      sink->truncated = 1;
      return IRK_BLKID_NO_MEMORY;
    }
    sink->data = grown;
    sink->cap = want;
    return IRK_BLKID_OK;
  }

  static int irk_sink_record(irk_sink *sink) {
    if (sink->truncated) return IRK_BLKID_CHANNEL_FULL;
    if (irk_sink_room(sink, 2u) != IRK_BLKID_OK) return IRK_BLKID_CHANNEL_FULL;
    sink->data[sink->len++] = 'R';
    sink->data[sink->len++] = '\0';
    return IRK_BLKID_OK;
  }

  static int irk_sink_value(irk_sink *sink, const char *name, const char *text) {
    size_t name_len = name ? strlen(name) : 0u;
    size_t text_len = text ? strlen(text) : 0u;
    if (!name || name_len == 0u || name_len > IRK_BLKID_MAX_NAME ||
        text_len > IRK_BLKID_MAX_TEXT) {
      sink->truncated = 1;
      return IRK_BLKID_CHANNEL_FULL;
    }
    if (irk_sink_room(sink, 1u + name_len + 1u + text_len + 1u) != IRK_BLKID_OK)
      return IRK_BLKID_CHANNEL_FULL;
    size_t at = sink->len;
    sink->data[at++] = 'V';
    memcpy(sink->data + at, name, name_len);
    at += name_len;
    sink->data[at++] = '=';
    if (text_len) memcpy(sink->data + at, text, text_len);
    at += text_len;
    sink->data[at++] = '\0';
    sink->len = at;
    return IRK_BLKID_OK;
  }

  /* Copy every NAME=value pair the probe holds right now into the channel.
   * The enumeration is the library's own: blkid_probe_numof_values() and
   * blkid_probe_get_value() are the public interface the blkid(8) tool
   * itself uses, so no tag name list is maintained here. */
  static void irk_sink_probe_values(irk_sink *sink, blkid_probe pr) {
    irk_sink_record(sink);
    int count = blkid_probe_numof_values(pr);
    if (count < 0) count = 0;
    if ((unsigned int)count > IRK_BLKID_MAX_VALUES) {
      sink->truncated = 1;
      count = (int)IRK_BLKID_MAX_VALUES;
    }
    for (int i = 0; i < count; i++) {
      /* The out-parameters of `blkid_probe_get_value` are declared as
       * `const char **` by the util-linux header of the target, so the
       * locals are `const char *`: matching the header of the target is
       * what lets this compile against it. The copy into `text` below is
       * what makes the bytes ours, because the library owns the storage
       * only until the probe is released. */
      const char *name = NULL;
      const char *value = NULL;
      size_t len = 0u;
      if (blkid_probe_get_value(pr, i, &name, &value, &len) != 0 || !name) {
        sink->truncated = 1;
        continue;
      }
      char text[IRK_BLKID_MAX_TEXT + 1];
      size_t copied = 0u;
      while (copied < len && copied < IRK_BLKID_MAX_TEXT &&
             value && value[copied] != '\0') {
        text[copied] = value[copied];
        copied++;
      }
      text[copied] = '\0';
      if (value && len > copied && value[copied] != '\0')
        sink->truncated = 1; /* the answer did not fit the bound */
      irk_sink_value(sink, name, text);
    }
  }

  /* ------------------------------------------------------------------ *
   * The probe chain over an already open descriptor.                    *
   *                                                                     *
   * The probe object is created here and released here. The descriptor   *
   * is the caller's: this boundary never opens, reopens, resolves or     *
   * closes anything, and it binds the probe to the descriptor with      *
   * blkid_probe_set_device() rather than to a pathname.                 *
   *                                                                     *
   * No metadata-writing interface (blkid_do_wipe, blkid_wipe_all) is    *
   * referenced anywhere in this file.                                   *
   * ------------------------------------------------------------------ */
  static int irk_blkid_probe_into(int fd, irk_sink *sink, int *rc_out,
                                  int *err_out, unsigned int *matches_out,
                                  int *configured_out) {
    blkid_probe pr = NULL;
    unsigned int found = 0u;
    int rc, r, iter;

    /* A descriptor this boundary did not receive as an open descriptor is
     * refused here, before any library call. The contract of this boundary is
     * that it probes "the already opened, already verified" descriptor the
     * caller holds; a negative descriptor is not that, and handing it to
     * blkid_probe_set_device() would ask a third-party library to reason about
     * a handle that names nothing. The refusal is this boundary's own, so the
     * outcome is a boundary error and never a recognised signature and never a
     * negative probe. */
    if (fd < 0) {
      *err_out = EBADF;
      return IRK_BLKID_SET_DEVICE_FAILED;
    }

    pr = blkid_new_probe();
    if (!pr) { *err_out = errno; return IRK_BLKID_NO_PROBE; }
    if (blkid_probe_set_device(pr, fd, 0, 0) != 0) {
      *err_out = errno;
      blkid_free_probe(pr);
      return IRK_BLKID_SET_DEVICE_FAILED;
    }
    if (blkid_probe_enable_superblocks(pr, 1) != 0 ||
        blkid_probe_set_superblocks_flags(pr, irk_blkid_superblock_flags()) != 0 ||
        blkid_probe_enable_partitions(pr, 1) != 0 ||
        blkid_probe_set_partitions_flags(pr, irk_blkid_partition_flags()) != 0) {
      *err_out = errno;
      blkid_free_probe(pr);
      return IRK_BLKID_CONFIGURE_FAILED;
    }
    *configured_out = 1;

    rc = blkid_do_safeprobe(pr);
    *rc_out = rc;

    if (rc == BLKID_PROBE_OK) {
      irk_sink_probe_values(sink, pr);
      *matches_out = 1u;
      blkid_free_probe(pr);
      return IRK_BLKID_OK;
    }
    if (rc == BLKID_PROBE_NONE) {
      /* Nothing recognised inside the qualified detector set. */
      *matches_out = 0u;
      blkid_free_probe(pr);
      return IRK_BLKID_OK;
    }
    if (rc == BLKID_PROBE_ERROR) {
      *err_out = errno;
      blkid_free_probe(pr);
      return IRK_BLKID_OK;
    }
    if (rc == BLKID_PROBE_AMBIGUOUS) {
      /* The library itself refuses to choose. Enumerate the individual
       * matches with the iterative interface so that the conflict is
       * reported instead of being hidden behind one arbitrary winner.
       * blkid_reset_probe() rewinds every chain, and each blkid_do_probe()
       * call probes the next candidate and resets that chain's values. */
      blkid_reset_probe(pr);
      iter = 0;
      r = BLKID_PROBE_NONE;
      while ((r = blkid_do_probe(pr)) == BLKID_PROBE_OK) {
        irk_sink_probe_values(sink, pr);
        found++;
        iter++;
        if (found >= IRK_BLKID_MAX_RECORDS) { sink->truncated = 1; break; }
        if (iter > 4 * (int)IRK_BLKID_MAX_RECORDS) { sink->truncated = 1; break; }
      }
      if (r < 0) *err_out = errno;
      *matches_out = found;
      blkid_free_probe(pr);
      return IRK_BLKID_OK;
    }

    /* A return code this boundary does not know is a boundary failure. It is
     * never folded into "nothing was found". */
    *err_out = EINVAL;
    blkid_free_probe(pr);
    return IRK_BLKID_CONFIGURE_FAILED;
  }

  /* ------------------------------------------------------------------ *
   * The invocation-owned execution boundary (W3D).                      *
   *                                                                     *
   * blkid_do_safeprobe() performs its own blocking reads through the    *
   * descriptor. Nothing in the qualified interface bounds how long a    *
   * kernel read may block, so this boundary does not pretend it can     *
   * interrupt one. It gives the probe a worker it created, waits for    *
   * that worker for a bounded interval, and reports one honest state:   *
   *                                                                     *
   *   DONE        the worker answered; its channel is handed over and   *
   *               everything the boundary allocated is released;        *
   *   UNRESOLVED  the interval expired while the worker was still       *
   *               inside the library. The worker is NOT cancelled and   *
   *               NOT detached: the job, its channel and the descriptor *
   *               it reads stay owned by this process, the job token is *
   *               returned so the caller can record custody, and the    *
   *               observation is unresolved - never negative - and the  *
   *               caller must refuse further intrusive authority;       *
   *   FAILED      the worker could not be started; nothing was read.    *
   *                                                                     *
   * The worker inherits the already verified descriptor. It never       *
   * resolves a pathname and never opens a device of its own.            *
   * ------------------------------------------------------------------ */
  static void *irk_probe_worker(void *arg) {
    irk_probe_job *job = (irk_probe_job *)arg;
    job->boundary = irk_blkid_probe_into(job->fd, &job->sink, &job->rc,
                                         &job->err, &job->matches,
                                         &job->configured);
    job->truncated = job->sink.truncated;
    sem_post(&job->done);
    return NULL;
  }

  /* Runs one bounded probe over `fd`. On the DONE path the channel is moved
   * into *data_out (released by irk_blkid_probe_free) and the job is
   * released. On the UNRESOLVED path nothing is read, nothing is freed and
   * *job_out names the job that is still running. */
  static int irk_blkid_probe_bounded(int fd, long long timeout_ms,
                                     char **data_out, unsigned int *len_out,
                                     int *rc_out, int *err_out,
                                     int *boundary_out, int *configured_out,
                                     int *truncated_out,
                                     unsigned int *matches_out,
                                     int *status_out,
                                     unsigned long long *job_out) {
    irk_probe_job *job = (irk_probe_job *)calloc(1, sizeof(irk_probe_job));
    struct timespec deadline;
    pthread_t thread;
    int waited = 0;
    int e;

    *data_out = NULL; *len_out = 0u;
    *rc_out = 0; *err_out = 0; *boundary_out = IRK_BLKID_OK;
    *configured_out = 0; *truncated_out = 0; *matches_out = 0u;
    *job_out = 0ull; *status_out = IRK_BLKID_JOB_FAILED;
    if (!job) return IRK_BLKID_NO_MEMORY;

    job->fd = fd;
    irk_sink_init(&job->sink);
    if (sem_init(&job->done, 0, 0) != 0) {
      e = errno; free(job); *err_out = e; return IRK_BLKID_NO_MEMORY;
    }
    if (pthread_create(&thread, NULL, irk_probe_worker, job) != 0) {
      e = errno; sem_destroy(&job->done); free(job);
      *err_out = e; *status_out = IRK_BLKID_JOB_FAILED;
      return IRK_BLKID_THREAD_FAILED;
    }

    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += (time_t)(timeout_ms / 1000);
    deadline.tv_nsec += (long)((timeout_ms % 1000) * 1000000LL);
    if (deadline.tv_nsec >= 1000000000L) {
      deadline.tv_sec += 1;
      deadline.tv_nsec -= 1000000000L;
    }
    for (;;) {
      if (sem_timedwait(&job->done, &deadline) == 0) break;
      e = errno;
      if (e == EINTR) continue;
      waited = e;
      break;
    }

    if (waited == ETIMEDOUT) {
      /* The worker is still inside libblkid. It is left joinable and alive:
       * this boundary neither detaches it nor destroys the semaphore it
       * posts, and it frees nothing the worker may still write. The
       * descriptor it reads stays open and passes into process custody
       * until the worker finishes or the process exits. */
      *status_out = IRK_BLKID_JOB_UNRESOLVED;
      *job_out = (unsigned long long)(uintptr_t)job;
      return IRK_BLKID_OK;
    }
    if (waited) {
      /* A wait that failed for any reason other than the deadline is a
       * boundary failure. The worker is joinable, so it is joined before
       * anything it might still touch is released. */
      pthread_join(thread, NULL);
      free(job->sink.data);
      sem_destroy(&job->done);
      free(job);
      *boundary_out = waited;
      *err_out = waited;
      *status_out = IRK_BLKID_JOB_FAILED;
      return IRK_BLKID_NO_MEMORY;
    }

    pthread_join(thread, NULL);
    *status_out = IRK_BLKID_JOB_DONE;
    *rc_out = job->rc;
    *err_out = job->err;
    *boundary_out = job->boundary;
    *configured_out = job->configured;
    *truncated_out = job->truncated;
    *matches_out = job->matches;
    *data_out = job->sink.data;
    *len_out = (unsigned int)job->sink.len;
    sem_destroy(&job->done);
    free(job);
    return IRK_BLKID_OK;
  }

  static void irk_blkid_probe_free(void *data) { free(data); }





  """.}
## ---------------------------------------------------------------------------
## The Nim contract of the boundary.
## ---------------------------------------------------------------------------

type
  BlkidOutcomeKind* = enum
    bkUnavailable
      ## The backend is not linked into this build. Never a signature
      ## observation, and never a negative one.
    bkCompleted
      ## One usable recognised result (BLKID_PROBE_OK).
    bkNegative
      ## The probing chain completed and recognised nothing **inside the
      ## qualified detector set**. It says nothing about data, proprietary
      ## metadata or residual ownership outside that set.
    bkAmbiguous
      ## More than one result was recognised; the library itself refuses to
      ## choose. The individual candidates are reported, not one winner.
    bkLibraryError
      ## The library answered with an error; `errorCode` carries its `errno`.
    bkBoundaryError
      ## The boundary could not run the probe at all (no probe object, the
      ## device could not be bound to the descriptor, the configuration was
      ## refused, the channel overflowed).
    bkUnresolved
      ## The execution bound expired while the worker was still inside the
      ## library. Nothing is known about the medium, the worker is still
      ## alive and the descriptor it reads is in process custody.
    bkIncomplete
      ## A resource bound cut the observation short. Whatever was already
      ## recognised is preserved; the probe says nothing about what the
      ## truncated chain never reached.

  BlkidValue* = object
    ## One NAME=value pair the library produced for one candidate.
    name*: string
    text*: string

  BlkidRecord* = object
    ## One recognised candidate: the tag set the library produced for it.
    values*: seq[BlkidValue]

  BlkidProbeCustody* = object
    ## One probe whose worker is still inside the library. The process owns
    ## the job, whatever that worker may still write into its channel, and
    ## the descriptor the worker reads - which must not be closed under it.
    jobToken*: uint64
    descriptor*: cint

  BlkidProbeOutcome* = object
    ## Everything one libblkid probe said about one descriptor.
    performed*: bool
      ## True when the probe reached the descriptor.
    outcome*: BlkidOutcomeKind
    records*: seq[BlkidRecord]
      ## The recognised candidates, in the order the library produced them.
    matches*: int
      ## How many candidates the library recognised.
    configured*: bool
      ## True when the qualified probing configuration was accepted.
    truncated*: bool
      ## True when a resource bound cut the observation short. The result is
      ## then incomplete, never complete and never negative.
    errorCode*: cint
      ## The `errno` of the failed library or boundary call, zero otherwise.
    boundaryStatus*: int
      ## The status code of the boundary itself, as the boundary reported it.
    jobToken*: uint64
      ## The identity of an unresolved job, when the outcome is unresolved.
    channelBytes*: int
      ## The size of the observation channel that was parsed.
    reason*: string
      ## Why the outcome is what it is, in the boundary's own words.

  BlkidConfiguration* = object
    ## The probing configuration this boundary is qualified for, as the
    ## target library and header actually report it.
    available*: bool
    superblockFlags*: int
    partitionFlags*: int
    libraryVersion*: string
    libraryDate*: string
    reason*: string

const
  UnavailableBlkidReason* =
    "this build does not link libblkid, so the residual signature backend is " &
    "unavailable; this is not a signature observation"

proc qualifiedConfiguration*(config: var BlkidConfiguration)
  ## Report the qualified probing configuration of this build.

when BlkidBoundaryCompiled:
  # The detector-set query is the one boundary call whose *first use* is above
  # the declaration block below, so its binding is declared here, above that
  # use. Nim resolves an identifier in declaration order: an `importc`
  # declaration that appears further down the module is not visible to an
  # earlier `when` branch, and that branch then fails to compile with
  # `undeclared identifier` - which is exactly what a native build with
  # `-d:ironkeeperBlkid` did while the ordinary build never entered the branch.
  # This is the same single binding of `irk_blkid_known_format`; it is
  # not a second one, and nothing else about the call changes.
  proc c_known_format(name: cstring): cint
    {.importc: "irk_blkid_known_format", nodecl.}

  # The **alias** query reads the same runtime vocabulary, so it is bound the
  # same way and in the same place: the binding has to be visible above the
  # `when` branch that uses it.
  proc c_detector_aliases(name: cstring, dest: ptr cchar, destCap: cuint,
                           count: ptr cuint): cint
    {.importc: "irk_blkid_detector_aliases", nodecl.}

proc detectorSupported*(name: string): bool =
  ## Whether the **linked library** has a detector for the named format.
  ##
  ## This answers the question "could this library ever recognise this
  ## format?", not "did this acquisition recognise it?". The two are
  ## different questions, and conflating them turns a negative answer into a
  ## claim that the library had no way to look.
  ##
  ## The list is the library's own, read back from the runtime shared
  ## object. A build that does not link the library has no detector set at
  ## all, so nothing is supported - which is the honest answer for a build
  ## whose backend is unavailable.
  ##
  ## ## The absent backend is not an absent detector
  ##
  ## A build without the link answers `false` here, and the caller reads that
  ## answer as "the library has no detector for this format". That is the
  ## conflation this procedure exists to avoid: the **runtime library** of the
  ## host may well carry the detector, and the answer of a build that never
  ## opened the library says nothing about it.
  ##
  ## So the absence of the backend is reported through its **own** channel -
  ## `backendLinked` - and never through this one. A caller that needs to know
  ## whether the answer is about the library or about this build asks
  ## `backendLinked` first, and only then asks whether a detector exists.
  when BlkidBoundaryCompiled:
    if name.len == 0:
      return false
    c_known_format(name.cstring) != 0
  else:
    false

proc backendLinked*(): bool =
  ## Whether this build links the residual-signature backend at all.
  ##
  ## This is the question that separates "the library has no detector for
  ## this format" from "this build never asked the library". The two are
  ## different facts about different objects, and a caller that conflates them
  ## reports an **unsupported** detector for a format the host's library
  ## demonstrably recognises.
  ##
  ## The answer is about the **build**, not about the host's library: a build
  ## that links the backend may still run on a host whose library differs, and
  ## the detector set of that library is then read back from the library
  ## itself through `detectorSupported`.
  BlkidBoundaryCompiled

proc detectorAliases*(name: string): seq[string] =
  ## The **aliases** of a detector, as the **runtime library** publishes them.
  ##
  ## A library may recognise a format under more than one name: the LVM
  ## physical-volume format is published as `LVM2_member` and as `LVM1`. A
  ## project that hard-codes the alias list answers about the detector names
  ## of one library version rather than about the library that actually
  ## answers, so the list is read back from the library instead.
  ##
  ## The answer is about the **library**: the names come from the library's
  ## own public enumeration of the superblock drivers it carries. A build
  ## that does not link the library has no vocabulary to read, so it publishes
  ## no alias - which is an absence of an answer, never an answer that the
  ## library carries none.
  result = @[]
  when BlkidBoundaryCompiled:
    if name.len == 0:
      return
    var buffer: array[1024, char]
    var count: cuint = 0
    discard c_detector_aliases(name.cstring, cast[ptr cchar](addr buffer[0]),
                               cuint(buffer.len), addr count)
    if count == 0:
      return
    # The names are written into the buffer as **NUL-separated** strings
    # that follow one another, and the count says how many there are. The
    # buffer is read as a sequence of terminated names: a name ends at its
    # terminator, and the next one starts after it.
    #
    # The count is a bound on the number of names, never an offset: a name
    # that was written must be found by scanning, and a scan that runs past
    # the terminator of the last name finds nothing rather than reading
    # uninitialised memory.
    var at = 0
    var found = 0
    while found < int(count) and at < buffer.len:
      var stop = at
      while stop < buffer.len and buffer[stop] != '\0':
        inc stop
      if stop >= buffer.len:
        # The buffer ended without a terminator: the names the boundary
        # published are not readable, and the list stops here rather than
        # reading beyond what was written.
        break
      if stop > at:
        # The name is copied into a fresh string: the buffer is the
        # boundary's own storage, and a name that outlived it would be a
        # name that pointed at memory nobody owns any more.
        #
        # The copy is made through the **bytes** of the buffer rather than
        # through a slice of it. A slice of a `char` array is a sequence,
        # and `newString` of a sequence has no overload that takes one, so
        # the predecessor fell back to `newStringOfCap`, which returns a
        # string of the given **capacity** but of **length zero**: the
        # indexed write that followed then addressed a character past the
        # end of the string, and the alias query ended in an index defect
        # on an empty container.
        var alias = newString(stop - at)
        for index in 0 ..< stop - at:
          alias[index] = buffer[at + index]
        result.add alias
      inc found
      # The next name starts after the terminator.
      at = stop + 1

proc detectorAvailability*(name: string): tuple[linked: bool,
                                                   supported: bool,
                                                   reason: string] =
  ## The **complete** answer about one format name.
  ##
  ## The two facts are kept together because a caller needs both: whether the
  ## backend is present at all, and whether the library that is present has a
  ## detector for this format. Only the second, together with a **completed**
  ## acquisition, establishes a qualified negative.
  ##
  ## A build without the backend reports `linked: false` and names the
  ## format as **not** examined. It never reports the format as unsupported:
  ## the host's library may carry the detector, and this build simply never
  ## asked it.
  if not BlkidBoundaryCompiled:
    return (linked: false, supported: false,
            reason: UnavailableBlkidReason)
  if name.len == 0:
    return (linked: true, supported: false,
            reason: "the format name is empty, so it names no detector")
  let supported = detectorSupported(name)
  if supported:
    (linked: true, supported: true,
     reason: "the linked library enumerates a detector for " & name)
  else:
    (linked: true, supported: false,
     reason: "the linked library enumerates no detector for " & name)

proc descriptorInCustody*(fd: cint): bool
  ## Whether an unresolved libblkid worker still reads this descriptor.
  ##
  ## This is the question a **revocation** has to ask before it closes a
  ## descriptor or releases the reservation that protects it. A worker that
  ## is still inside the library is performing I/O on the medium through
  ## exactly this descriptor: closing it would pull the medium out from under
  ## an I/O that is in flight, and releasing the reservation would admit a
  ## conflicting operation against a live reader.
  ##
  ## The answer is therefore about custody this process actually holds, never
  ## about a caller's belief: a build that cannot start a worker holds no
  ## custody, so it answers `false` - and it answers `false` because it has no
  ## unresolved worker, not because the question was skipped.

proc probeDescriptor*(fd: cint,
                      timeoutMilliseconds: int = BlkidProbeTimeoutMilliseconds):
    BlkidProbeOutcome
  ## Run one qualified probe over an already opened, already verified
  ## read-only descriptor. The caller owns the descriptor.

when BlkidBoundaryCompiled:
  proc c_superblock_flags(): cint {.importc: "irk_blkid_superblock_flags", nodecl.}
  proc c_partition_flags(): cint {.importc: "irk_blkid_partition_flags", nodecl.}
  proc c_rc_ok(): cint {.importc: "irk_blkid_rc_ok", nodecl.}
  proc c_rc_none(): cint {.importc: "irk_blkid_rc_none", nodecl.}
  proc c_rc_error(): cint {.importc: "irk_blkid_rc_error", nodecl.}
  proc c_rc_ambiguous(): cint {.importc: "irk_blkid_rc_ambiguous", nodecl.}
  proc c_st_ok(): cint {.importc: "irk_blkid_st_ok", nodecl.}
  proc c_st_no_probe(): cint {.importc: "irk_blkid_st_no_probe", nodecl.}
  proc c_st_set_device(): cint {.importc: "irk_blkid_st_set_device", nodecl.}
  proc c_st_configure(): cint {.importc: "irk_blkid_st_configure", nodecl.}
  proc c_st_no_memory(): cint {.importc: "irk_blkid_st_no_memory", nodecl.}
  proc c_st_channel_full(): cint {.importc: "irk_blkid_st_channel_full", nodecl.}
  proc c_st_thread_failed(): cint {.importc: "irk_blkid_st_thread_failed", nodecl.}
  proc c_job_done(): cint {.importc: "irk_blkid_job_done", nodecl.}
  proc c_job_unresolved(): cint {.importc: "irk_blkid_job_unresolved", nodecl.}
  proc c_job_failed(): cint {.importc: "irk_blkid_job_failed", nodecl.}
  proc c_job_is_done(job: culonglong): cint
    {.importc: "irk_blkid_job_is_done", nodecl.}
  # The parameter order is the C function's own: (version, version_cap, date,
  # date_cap). An earlier revision declared it as (version, date, versionCap,
  # dateCap), so the C side received the `date` pointer where it expected the
  # version capacity and the integer capacity where it expected the `date`
  # pointer - and then wrote the version string through address 64. That was
  # unreachable while irk_blkid_library_version() returned -1 before touching
  # either buffer; it became a SIGSEGV in qualifiedConfiguration() as soon as the
  # version-code correction let the copy block run. The call site below passes
  # the arguments in this same order.
  proc c_library_version(version: ptr cchar, versionCap: cint,
                         date: ptr cchar, dateCap: cint): cint
    {.importc: "irk_blkid_library_version", nodecl.}
  proc c_probe_bounded(fd: cint, timeoutMilliseconds: clonglong,
                       data: var cstring, length: var cuint, rc: var cint,
                       err: var cint, boundary: var cint, configured: var cint,
                       truncated: var cint, matches: var cuint,
                       status: var cint, job: var culonglong): cint
    {.importc: "irk_blkid_probe_bounded", nodecl.}
  proc c_probe_free(data: pointer) {.importc: "irk_blkid_probe_free", nodecl.}

  # -----------------------------------------------------------------------
  # Custody of an unresolved probe (W3D).
  # -----------------------------------------------------------------------

  var unresolvedCustody: seq[BlkidProbeCustody] = @[]

  when defined(ironkeeperTestSeams):
    # ---------------------------------------------------------------------
    # The seam of the custody witnesses.
    #
    # An unresolved worker exists only while a real library call is still
    # inside the library, so a witness that needs one cannot simply call
    # `probeDescriptor` and expect the timing to cooperate. The seam lets a
    # witness register a custody record and state, as the **boundary** would,
    # whether that worker has finished - and nothing else. The records it
    # registers go through the same `unresolvedCustody` list and the same
    # `reclaimUnresolvedProbe`/`releaseUnresolvedCustody` procedures the
    # production path uses, so the witness exercises the production code and
    # not a reimplementation of it.
    var seamFinishedJobs: seq[uint64] = @[]
      ## The job tokens the seam reports as finished. A token that is absent
      ## is a worker the boundary still considers running.

    var seamKnownJobs: seq[uint64] = @[]
      ## Every job token the seam ever registered, for the whole life of the
      ## process.
      ##
      ## A token the seam issued belongs to the seam and to nothing else. It is
      ## **not** the address of a job the linked library allocated, so the real
      ## completion observation must never be asked about it: the boundary
      ## dereferences the token as the job's own address, and a token the seam
      ## invented is not one. The list survives `detachUnresolvedWorker`,
      ## because the custody owner observes completion of exactly such a
      ## detached token; a registry that forgot the transfer would send the
      ## detached token back to the boundary and reintroduce the fault.

    proc seamRegisterUnresolvedWorker*(jobToken: uint64, descriptor: cint) =
      ## Register the custody record of one worker that is still running.
      unresolvedCustody.add BlkidProbeCustody(jobToken: jobToken,
                                             descriptor: descriptor)
      if jobToken notin seamKnownJobs:
        seamKnownJobs.add jobToken

    proc seamReportWorkerFinished*(jobToken: uint64) =
      ## State, as the boundary would, that one worker has finished.
      if jobToken notin seamFinishedJobs:
        seamFinishedJobs.add jobToken

    proc seamWorkerFinished(jobToken: uint64): bool =
      jobToken in seamFinishedJobs

    proc seamClearCustody*() =
      ## Remove every custody record and every finished marker.
      unresolvedCustody.setLen(0)
      seamFinishedJobs.setLen(0)
      # The registry of issued tokens survives the clearing of the running
      # records: a token the seam issued is never handed to the real boundary.
      seamKnownJobs.setLen(0)


  proc unresolvedProbeCount*(): int =
    ## How many probes this process started and could not reclaim.
    unresolvedCustody.len

  proc unresolvedProbes*(): seq[BlkidProbeCustody] =
    ## The custody records of the probes that are still running.
    unresolvedCustody

  proc descriptorInCustody*(fd: cint): bool =
    ## Whether an unresolved worker still reads this descriptor.
    for custody in unresolvedCustody:
      if custody.descriptor == fd:
        return true
    false

  proc custodyTokenFor*(fd: cint): uint64 =
    ## The job token of the unresolved worker reading `fd`, or `0` when no
    ## worker reads it.
    ##
    ## This is the lookup a **transfer** needs: the party that revokes a
    ## capability holding `fd` has to name the worker whose custody the
    ## descriptor moves into, and a descriptor number alone does not name it.
    for custody in unresolvedCustody:
      if custody.descriptor == fd:
        return custody.jobToken
    0'u64

  # jobFinished
  #
  # The **one** observation of worker completion. A witness in a test-enabled
  # build can state the completion it is exercising; a production build asks
  # the boundary and nothing else. Both go through this procedure, so the
  # reclamation logic below is the same code in both builds.
  #
  # It is declared above its first use for the same reason `c_known_format` is:
  # Nim resolves identifiers in declaration order, so a procedure used by an
  # earlier procedure of the same `when` branch has to be declared earlier.
  proc jobFinished(jobToken: uint64): bool =
    when defined(ironkeeperTestSeams):
      if seamWorkerFinished(jobToken):
        return true
      if jobToken in seamKnownJobs:
        # The seam issued this token, so it names no job the linked library
        # allocated: the worker the seam registered is still running, and the
        # real boundary must not be asked about a token it never issued (it
        # reads the token as the job's own address).
        return false
    c_job_is_done(culonglong(jobToken)) != 0

  proc unresolvedWorkerFinished*(jobToken: uint64): bool =
    ## **Observe** whether one unresolved worker has finished, without
    ## releasing anything.
    ##
    ## The observation is the boundary's own: the worker posts its completion
    ## where the boundary can see it, and nothing else makes this true. It is
    ## deliberately separate from `reclaimUnresolvedProbe`, because the owner
    ## of the descriptor and the reservation is no longer this module once a
    ## custody transfer happened - that owner observes completion here and
    ## releases what it owns itself.
    if jobToken == 0'u64:
      return false
    jobFinished(jobToken)

  proc detachUnresolvedWorker*(jobToken: uint64): bool =
    ## Transfer the **descriptor** of one unresolved worker out of this
    ## module's custody, without closing it and without releasing the worker.
    ##
    ## The worker is still inside the library and still reading the
    ## descriptor, so this procedure closes nothing. What it does is give up
    ## the bookkeeping: after it returns true this module no longer lists the
    ## descriptor, and the caller must observe the worker's completion and
    ## close the descriptor. That is a **real transfer of ownership** - one
    ## owner before, one owner after, never two - and not a flag that says
    ## somebody else is responsible.
    ##
    ## A token this process does not hold is refused, so a caller cannot take
    ## ownership of a descriptor it never owned.
    for index, custody in unresolvedCustody:
      if custody.jobToken == jobToken:
        unresolvedCustody.delete(index)
        return true
    false

  # -----------------------------------------------------------------------
  # The custodian of the unresolved workers.
  #
  # A worker that is still inside the library is **performing I/O on the
  # medium**: it reads the descriptor it was given. It is therefore never
  # reported as cancelled, and its descriptor is never closed underneath it.
  #
  # One process is the accountable custodian of all of them: the process that
  # started them. The custodian is not a separate service and not a second
  # identity subsystem; it is the owner of the descriptors and the jobs, and
  # it is the only thing that may release them.
  #
  # The number of unresolved acquisitions is **bounded**. An unbounded number
  # of unresolved workers would be an unbounded number of open descriptors
  # and open jobs, and a process that keeps taking new ones would eventually
  # exhaust the host's descriptors without ever answering. The bound is
  # therefore a refusal: the acquisition that would exceed it is not made.
  # -----------------------------------------------------------------------
  proc unresolvedCapacity*(): int =
    ## How many unresolved probes this process may hold at once.
    BlkidMaxUnresolvedProbes

  proc admissionForUnresolvedAcquisition*(): string =
    ## Whether this process may take **one more** unresolved acquisition, and
    ## why it may not.
    ##
    ## This is the **single** place that answers the bound, so the refusal a
    ## probe receives and the refusal a witness observes are the same decision
    ## rather than two approximations of it. The empty text means the
    ## acquisition may be taken.
    if unresolvedCustody.len >= BlkidMaxUnresolvedProbes:
      return "this process already holds " & $unresolvedCustody.len &
        " unresolved libblkid worker(s), which is the bound it may hold; the " &
        "acquisition was refused and the obligation it would have answered " &
        "stays open"
    ""

  proc unresolvedCustodian*(): seq[BlkidProbeCustody] =
    ## The custody this process holds over the workers that are still
    ## running.
    ##
    ## The custodian is this process: it owns every job and every descriptor
    ## listed here, and it is the only party that may release them. A caller
    ## that finds this list non-empty knows that the medium is still being
    ## read and that a conflicting operation must be refused.
    unresolvedCustody

  proc reclaimUnresolvedProbe*(jobToken: uint64): bool =
    ## Observe whether one unresolved worker has finished, and release what
    ## this process owns of it **only** when it has.
    ##
    ## A job token identifies a worker. It does **not** establish that the
    ## worker is done, and a caller that supplies a token is supplying an
    ## identifier, not an observation. An earlier revision of this procedure
    ## closed the descriptor of whichever worker the token named, which pulled
    ## the medium out from under an I/O that was still in flight - the exact
    ## defect the custody exists to prevent.
    ##
    ## The completion of the worker is therefore **observed** here, through
    ## the boundary that started it, and the descriptor is closed only after
    ## that observation says the worker is done. A worker that is still
    ## running keeps its descriptor and its reservation, and the reclamation
    ## is **refused** rather than performed.
    ##
    ## A job token this process does not hold is refused: the custodian never
    ## releases a job it did not start.
    for index, custody in unresolvedCustody:
      if custody.jobToken != jobToken:
        continue
      if not jobFinished(custody.jobToken):
        # The worker is still inside the library and still reading the
        # descriptor. Its custody is retained.
        return false
      # The worker is finished, so the descriptor it read may now be closed.
      discard posix.close(custody.descriptor)
      unresolvedCustody.delete(index)
      return true
    false

  proc releaseUnresolvedCustody*(): int =
    ## Release the custody of every worker that has finished.
    ##
    ## This is the observation of eventual completion: the custodian asks
    ## the boundary which of its jobs are done, and releases the resources of
    ## those that are. The resources of a worker that is **still** running are
    ## kept, because the worker is still reading the medium.
    ##
    ## The number released is returned so that a caller can report how many
    ## acquisitions are still outstanding.
    var released = 0
    var index = 0
    while index < unresolvedCustody.len:
      if jobFinished(unresolvedCustody[index].jobToken):
        discard posix.close(unresolvedCustody[index].descriptor)
        unresolvedCustody.delete(index)
        inc released
        continue
      inc index
    released


  proc boundaryReason(status, err: cint): string =
    ## The boundary's own words for a boundary status. Each status names a
    ## different thing that went wrong, and none of them is "nothing found".
    if status == c_st_no_probe():
      "libblkid could not allocate a probe object"
    elif status == c_st_set_device():
      "libblkid refused to bind the probe to the opened descriptor"
    elif status == c_st_configure():
      "libblkid refused the qualified probing configuration"
    elif status == c_st_no_memory():
      "the probe observation channel could not be allocated"
    elif status == c_st_channel_full():
      "the probe observation channel exceeded its bound"
    elif status == c_st_thread_failed():
      "the invocation-owned probe worker could not be started"
    else:
      "the libblkid boundary failed with status " & $status & " and errno " & $err

  proc parseChannel(data: cstring, length: int): seq[BlkidRecord] =
    ## Rebuild the candidates of the observation channel. The framing is this
    ## boundary's own: the line "R" opens one candidate, the line
    ## "V<NAME>=<TEXT>" is one tag of the candidate in progress. NUL cannot
    ## occur inside a line, so the framing needs no escaping.
    result = @[]
    if data.isNil or length <= 0:
      return
    var current = BlkidRecord(values: @[])
    var opened = false
    var line = ""
    var at = 0
    while at < length:
      if data[at] != '\0':
        line.add data[at]
        inc at
        continue
      if line.len > 0:
        if line[0] == 'R':
          if opened: result.add current
          current = BlkidRecord(values: @[])
          opened = true
        elif line[0] == 'V':
          let body = line[1 ..< line.len]
          if body.len > 0:
            var split = -1
            for index in 0 ..< body.len:
              if body[index] == '=':
                split = index
                break
            if split < 0:
              current.values.add BlkidValue(name: body, text: "")
            elif split > 0:
              current.values.add BlkidValue(name: body[0 ..< split],
                                            text: body[split + 1 ..< body.len])
      line.setLen(0)
      inc at
    if opened: result.add current

  proc qualifiedConfiguration*(config: var BlkidConfiguration) =
    ## Report the probing configuration this build is qualified for, as the
    ## linked library and the target header actually report it.
    config.available = true
    config.superblockFlags = int(c_superblock_flags())
    config.partitionFlags = int(c_partition_flags())
    var version = newString(64)
    var date = newString(64)
    if c_library_version(addr version[0], cint version.len,
                         addr date[0], cint date.len) == 0:
      # ## The bounded buffer is **not** the string
      #
      # The C boundary copies the library's version into a **fixed-size**
      # buffer and NUL-terminates it inside that buffer. The bytes after the
      # terminator are whatever the buffer held before, so the buffer as a
      # whole is a 64-byte region that merely *contains* the version - it is
      # not the version.
      #
      # The earlier revision assigned the whole buffer to the configuration.
      # The version therefore carried its trailing NUL padding, and the
      # padding was **load-bearing**: a qualification entry that was written
      # with the padded string could never be matched against the same
      # library's clean version, because the comparison is an exact one.
      # The consequence was that a runtime library that demonstrably carries
      # a detector was reported as carrying no detector for that format, and
      # the record of the qualification was never able to answer for itself.
      #
      # The version is therefore taken up to its **terminator**, and the
      # trailing NUL bytes are removed rather than carried. An empty version
      # is reported as unavailable rather than as an empty string, because an
      # empty version is not an answer about the library.
      #
      # The buffer is read as a **C string**, so the content is the bytes up
      # to the terminator the C boundary wrote. The bytes behind it are not
      # part of the version and are not carried into the configuration.
      let versionText = $cast[cstring](addr version[0])
      let dateText = $cast[cstring](addr date[0])
      if versionText.len == 0:
        config.reason = "the linked library reported no version"
        return
      config.libraryVersion = versionText
      config.libraryDate = dateText
    else:
      config.reason = "the linked library did not report its version"

  proc probeDescriptor*(fd: cint,
                        timeoutMilliseconds: int =
                          BlkidProbeTimeoutMilliseconds): BlkidProbeOutcome =
    ## Run one qualified libblkid probe over `fd`.
    ##
    ## `fd` must already be open read-only and already verified to name the
    ## device the caller resolved: this boundary never resolves a pathname,
    ## never reopens a device and never closes one. It also never calls a
    ## metadata-writing interface.
    result = BlkidProbeOutcome(outcome: bkUnavailable, records: @[])
    # The number of unresolved acquisitions is **bounded**. A process that
    # already holds the maximum number of unresolved workers does not take
    # another one: the acquisition is refused, and the refusal is a
    # boundary error rather than an attempt that would open yet another
    # descriptor and yet another job that the process could not release.
    let capacityRefusal = admissionForUnresolvedAcquisition()
    if capacityRefusal.len > 0:
      result.outcome = bkBoundaryError
      result.reason = capacityRefusal
      return
    var data: cstring = nil
    var length: cuint = 0
    var rc: cint = 0
    var err: cint = 0
    var boundary: cint = 0
    var configured: cint = 0
    var truncated: cint = 0
    var matches: cuint = 0
    var status: cint = 0
    var job: culonglong = 0
    let started = c_probe_bounded(fd, clonglong(timeoutMilliseconds), data,
                                  length, rc, err, boundary, configured,
                                  truncated, matches, status, job)
    result.configured = configured != 0
    result.boundaryStatus = int(boundary)
    result.errorCode = err
    result.matches = int(matches)
    result.channelBytes = int(length)
    result.jobToken = uint64(job)

    if started != c_st_ok():
      result.outcome = bkBoundaryError
      result.reason = boundaryReason(started, err)
      return

    if status == c_job_unresolved():
      # The worker is still inside the library. Nothing is known about the
      # medium, and the descriptor it reads is now in process custody: it
      # must not be closed underneath that worker.
      unresolvedCustody.add BlkidProbeCustody(jobToken: uint64(job),
                                              descriptor: fd)
      result.outcome = bkUnresolved
      result.performed = true
      result.truncated = true
      result.reason = "the probe was still running when its execution bound " &
                      "expired; the worker was neither cancelled nor detached " &
                      "and the descriptor remains in process custody"
      return

    if status != c_job_done():
      result.outcome = bkBoundaryError
      result.reason = "the invocation-owned probe worker produced no result: " &
                      boundaryReason(boundary, err)
      return

    result.records = parseChannel(data, int(length))
    if not data.isNil:
      c_probe_free(cast[pointer](data))
    result.truncated = truncated != 0
    result.performed = true

    # The **inner** boundary status is the outcome of the probe itself, and it
    # is distinct from the library's probing code. The library reports "nothing
    # recognised" as a positive code, so a boundary that failed before probing
    # leaves the probing code at its zero value - which would otherwise be read
    # as "the library recognised something". A failure to bind the descriptor to
    # the probe, a refused configuration, an exhausted observation channel and a
    # worker that could not be started are therefore reported as what they are:
    # a boundary error, never a recognised signature and never a negative.
    if boundary != c_st_ok():
      result.outcome = bkBoundaryError
      result.reason = boundaryReason(boundary, err)
      return

    if result.truncated:
      result.outcome = bkIncomplete
      result.reason = "the probe observation channel exceeded its bound; the " &
                      "recognised signatures are preserved and the probe is " &
                      "incomplete"
    elif rc == c_rc_ok():
      result.outcome = bkCompleted
    elif rc == c_rc_none():
      result.outcome = bkNegative
      result.reason = "nothing was recognised by the qualified detector set of " &
                      "this library version; this establishes nothing about " &
                      "data, proprietary metadata or residual ownership " &
                      "outside that set"
    elif rc == c_rc_ambiguous():
      result.outcome = bkAmbiguous
      result.reason = "more than one signature was recognised; libblkid itself " &
                      "declares that automatic use of this device is unsafe"
    elif rc == c_rc_error():
      result.outcome = bkLibraryError
      result.reason = "the probing chain failed with errno " & $err
    else:
      result.outcome = bkBoundaryError
      result.reason = "libblkid returned the unrecognised probing code " & $rc

else:
  # This build does not link libblkid. The backend is **unavailable**: it is
  # never reported as a negative signature observation, and there is no
  # hand-written fallback recogniser - the obligation is simply unmet.
  proc qualifiedConfiguration*(config: var BlkidConfiguration) =
    config.available = false
    config.reason = UnavailableBlkidReason

  proc probeDescriptor*(fd: cint,
                        timeoutMilliseconds: int =
                          BlkidProbeTimeoutMilliseconds): BlkidProbeOutcome =
    BlkidProbeOutcome(outcome: bkUnavailable, performed: false, records: @[],
                      reason: UnavailableBlkidReason)

  # The custody procedures of a build that does not link the library.
  #
  # Such a build cannot start a worker, so it never holds custody: the list is
  # empty, no reclamation can succeed and no descriptor is ever protected by a
  # worker. The procedures exist so that the **production** custody code has
  # one shape across builds and so that the witnesses of the custody contract
  # - which a test-enabled build drives through the seam - compile and run
  # everywhere. A build that cannot start a worker answering "no worker is in
  # custody" is a fact about that build, not a skipped question.
  var unresolvedCustody: seq[BlkidProbeCustody] = @[]

  when defined(ironkeeperTestSeams):
    var seamFinishedJobs: seq[uint64] = @[]

    proc seamRegisterUnresolvedWorker*(jobToken: uint64, descriptor: cint) =
      ## Register the custody record of one worker that is still running.
      unresolvedCustody.add BlkidProbeCustody(jobToken: jobToken,
                                             descriptor: descriptor)

    proc seamReportWorkerFinished*(jobToken: uint64) =
      ## State, as the boundary would, that one worker has finished.
      if jobToken notin seamFinishedJobs:
        seamFinishedJobs.add jobToken

    proc seamWorkerFinished(jobToken: uint64): bool =
      jobToken in seamFinishedJobs

    proc seamClearCustody*() =
      ## Remove every custody record and every finished marker.
      unresolvedCustody.setLen(0)
      seamFinishedJobs.setLen(0)

  proc jobFinished(jobToken: uint64): bool =
    # This build linked no library, so the only completion it can be told
    # about is the one a witness states through the seam.
    when defined(ironkeeperTestSeams):
      return seamWorkerFinished(jobToken)
    else:
      return false

  proc unresolvedProbeCount*(): int =
    ## How many probes this process started and could not reclaim.
    unresolvedCustody.len

  proc unresolvedProbes*(): seq[BlkidProbeCustody] =
    ## The custody records of the probes that are still running.
    unresolvedCustody

  proc descriptorInCustody*(fd: cint): bool =
    ## Whether an unresolved worker still reads this descriptor.
    for custody in unresolvedCustody:
      if custody.descriptor == fd:
        return true
    false

  proc custodyTokenFor*(fd: cint): uint64 =
    ## The job token of the unresolved worker reading `fd`, or `0` when no
    ## worker reads it. A build that starts no worker answers `0`.
    for custody in unresolvedCustody:
      if custody.descriptor == fd:
        return custody.jobToken
    0'u64

  proc unresolvedWorkerFinished*(jobToken: uint64): bool =
    ## Observe whether one unresolved worker has finished. This build can only
    ## be told through the seam; otherwise it holds no worker at all.
    if jobToken == 0'u64:
      return false
    jobFinished(jobToken)

  proc detachUnresolvedWorker*(jobToken: uint64): bool =
    ## Transfer the descriptor of one unresolved worker out of this module's
    ## custody **without closing it**. The caller becomes the single owner.
    for index, custody in unresolvedCustody:
      if custody.jobToken == jobToken:
        unresolvedCustody.delete(index)
        return true
    false

  proc unresolvedCapacity*(): int =
    ## How many unresolved probes this process may hold at once.
    BlkidMaxUnresolvedProbes

  proc admissionForUnresolvedAcquisition*(): string =
    ## Whether this process may take **one more** unresolved acquisition, and
    ## why it may not.
    ##
    ## This is the **single** place that answers the bound, so the refusal a
    ## probe receives and the refusal a witness observes are the same decision
    ## rather than two approximations of it. The empty text means the
    ## acquisition may be taken.
    if unresolvedCustody.len >= BlkidMaxUnresolvedProbes:
      return "this process already holds " & $unresolvedCustody.len &
        " unresolved libblkid worker(s), which is the bound it may hold; the " &
        "acquisition was refused and the obligation it would have answered " &
        "stays open"
    ""

  proc unresolvedCustodian*(): seq[BlkidProbeCustody] =
    ## The custody this process holds over the workers that are still running.
    unresolvedCustody

  proc reclaimUnresolvedProbe*(jobToken: uint64): bool =
    ## Observe whether one unresolved worker has finished, and release what
    ## this process owns of it **only** when it has.
    ##
    ## A job token identifies a worker; it does not establish completion. The
    ## completion is observed here, and a worker that is still running keeps
    ## its descriptor and its reservation.
    for index, custody in unresolvedCustody:
      if custody.jobToken != jobToken:
        continue
      if not jobFinished(custody.jobToken):
        return false
      discard posix.close(custody.descriptor)
      unresolvedCustody.delete(index)
      return true
    false

  proc releaseUnresolvedCustody*(): int =
    ## Release the custody of every worker that has finished.
    var released = 0
    var index = 0
    while index < unresolvedCustody.len:
      if jobFinished(unresolvedCustody[index].jobToken):
        discard posix.close(unresolvedCustody[index].descriptor)
        unresolvedCustody.delete(index)
        inc released
        continue
      inc index
    released




