/* A stand-in libblkid so that the emitted C boundary in blkidapi.nim can be
 * exercised on a host with no libblkid. The boundary code under test is
 * compiled verbatim from the Nim source; the library beneath it is fake and is
 * driven by the scenario. Nothing here is evidence about real libblkid. */
#include "emit.c"
#include <assert.h>
#include <stdio.h>
#include <unistd.h>

typedef struct { const char *name; const char *val; } kv;
static kv g_cand[128][3];
static int g_cand_values[128];
static int g_ncandidates, g_iter, g_probe_idx;
static int g_rc, g_setdev_fail, g_conf_fail, g_no_probe, g_slow_ms, g_errno_val;
static int g_subflags, g_partflags;

struct blkid_probe_st { int idx; };

blkid_probe blkid_new_probe(void) {
  if (g_no_probe) return NULL;
  struct blkid_probe_st *p = calloc(1, sizeof(*p));
  p->idx = 0; return (blkid_probe)p;
}
void blkid_free_probe(blkid_probe pr) { free(pr); }
int blkid_probe_set_device(blkid_probe pr, int fd, uint64_t o, uint64_t s) {
  (void)pr; (void)fd; (void)o; (void)s;
  if (g_setdev_fail) { errno = g_errno_val; return -1; }
  return 0;
}
int blkid_probe_enable_superblocks(blkid_probe pr, int st) { (void)pr; (void)st; return 0; }
int blkid_probe_enable_partitions(blkid_probe pr, int st) { (void)pr; (void)st; return 0; }
int blkid_probe_set_superblocks_flags(blkid_probe pr, int f) { (void)pr; g_subflags = f; return 0; }
int blkid_probe_set_partitions_flags(blkid_probe pr, int f) { (void)pr; g_conf_fail ? (errno = g_errno_val) : 0, g_partflags = f; return g_conf_fail ? -1 : 0; }
int blkid_reset_probe(blkid_probe pr) { (void)pr; g_iter = 0; return 0; }
int blkid_do_safeprobe(blkid_probe pr) {
  if (g_slow_ms > 0) usleep((useconds_t)g_slow_ms * 1000u);
  if (g_rc == BLKID_PROBE_ERROR) errno = g_errno_val;
  (void)pr; return g_rc;
}
int blkid_do_probe(blkid_probe pr) {
  if (g_iter >= g_ncandidates) return BLKID_PROBE_NONE;
  ((struct blkid_probe_st *)pr)->idx = g_iter;
  g_probe_idx = g_iter++;
  return BLKID_PROBE_OK;
}
int blkid_probe_numof_values(blkid_probe pr) {
  int i = ((struct blkid_probe_st *)pr)->idx;
  return g_cand_values[i];
}
int blkid_probe_get_value(blkid_probe pr, int num, char **name, char **value, size_t *len) {
  int i = ((struct blkid_probe_st *)pr)->idx;
  if (num < 0 || num >= g_cand_values[i]) return -1;
  *name = (char *)g_cand[i][num].name;
  *value = (char *)g_cand[i][num].val;
  *len = strlen(*value);
  return 0;
}
int blkid_get_library_version(const char **v, const char **d) {
  *v = "2.41"; *d = "2024-12-01"; return 0;
}

static int g_last_r;
#define irk_blkid_probe_bounded(A, B, ...) (g_last_r = irk_blkid_probe_bounded(A, B, __VA_ARGS__))
static void reset(void) {
  memset(g_cand, 0, sizeof(g_cand));
  memset(g_cand_values, 0, sizeof(g_cand_values));
  g_ncandidates = 0; g_iter = 0; g_rc = BLKID_PROBE_NONE;
  g_setdev_fail = g_conf_fail = g_no_probe = g_slow_ms = 0;
  g_errno_val = 0; g_subflags = g_partflags = 0;
}
static void show(const char *what, int st, int rc, int b, int cfg, int tr,
                 unsigned mt, char *data, unsigned len, unsigned long long job) {
  printf("%-22s status=%d rc=%d boundary=%d configured=%d truncated=%d "
         "matches=%u bytes=%u token=%llu\n", what, st, rc, b, cfg, tr, mt, len, job);
  if (data) {
    printf("  channel:");
    for (unsigned i = 0; i < len; i++) putchar(data[i] == '\0' ? '|' : data[i]);
    putchar('\n');
  }
}
int main(void) {
  printf("tokens: done=%d unresolved=%d failed=%d | rc: ok=%d none=%d error=%d ambiguous=%d | macro JOB_DONE=%d\n", irk_blkid_job_done(), irk_blkid_job_unresolved(), irk_blkid_job_failed(), irk_blkid_rc_ok(), irk_blkid_rc_none(), irk_blkid_rc_error(), irk_blkid_rc_ambiguous(), IRK_BLKID_JOB_DONE);
  char *data; unsigned len, mt; int rc, err, b, cfg, tr, st; unsigned long long job;
  int st_done = irk_blkid_job_done(), st_unres = irk_blkid_job_unresolved();

  reset(); g_rc = BLKID_PROBE_OK; g_ncandidates = 1; g_cand_values[0] = 2;
  g_cand[0][0] = (kv){"TYPE", "ext4"}; g_cand[0][1] = (kv){"USAGE", "filesystem"};
  int r = irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("one recognised", st, rc, b, cfg, tr, mt, data, len, job);
  assert(r == IRK_BLKID_OK && st == st_done && rc == 0 && mt == 1 && !tr && cfg);
  assert(g_subflags != 0 && g_partflags != 0);
  irk_blkid_probe_free(data);

  reset(); g_rc = BLKID_PROBE_NONE;
  irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("completed negative", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == st_done && rc == 1 && mt == 0 && !tr);
  irk_blkid_probe_free(data);

  reset(); g_rc = BLKID_PROBE_AMBIGUOUS; g_ncandidates = 3;
  for (int i = 0; i < 3; i++) { g_cand_values[i] = 1; g_cand[i][0] = (kv){"TYPE", i == 0 ? "ext4" : (i == 1 ? "swap" : "linux_raid_member")}; }
  irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("ambivalent, 3 found", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == st_done && rc == -2 && mt == 3);
  irk_blkid_probe_free(data);

  reset(); g_rc = BLKID_PROBE_AMBIGUOUS; g_ncandidates = 40;
  for (int i = 0; i < 40; i++) { g_cand_values[i] = 1; g_cand[i][0] = (kv){"TYPE", "x"}; }
  irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("ambivalent, capped", st, rc, b, cfg, tr, mt, data, len, job);
  assert(mt == IRK_BLKID_MAX_RECORDS && tr == 1);
  irk_blkid_probe_free(data);

  reset(); g_rc = BLKID_PROBE_ERROR; g_errno_val = EIO;
  irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("library error", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == st_done && rc == -1 && err == EIO && mt == 0 && !tr);
  irk_blkid_probe_free(data);

  reset(); g_rc = BLKID_PROBE_OK; g_ncandidates = 1; g_cand_values[0] = 1;
  static char longval[400]; memset(longval, 'a', sizeof(longval) - 1);
  g_cand[0][0] = (kv){"UUID", longval};
  irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("value over bound", st, rc, b, cfg, tr, mt, data, len, job);
  assert(tr == 1 && mt == 1 && data != NULL);
  irk_blkid_probe_free(data);

  reset(); g_no_probe = 1;
  r = irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("no probe object", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == IRK_BLKID_JOB_DONE && b == IRK_BLKID_NO_PROBE && mt == 0 && tr == 0);

  reset(); g_setdev_fail = 1; g_errno_val = EINVAL;
  r = irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("set_device refused", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == IRK_BLKID_JOB_DONE && b == IRK_BLKID_SET_DEVICE_FAILED && err == EINVAL && mt == 0);

  reset(); g_conf_fail = 1; g_errno_val = EINVAL;
  r = irk_blkid_probe_bounded(7, 5000, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("configure refused", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == IRK_BLKID_JOB_DONE && b == IRK_BLKID_CONFIGURE_FAILED && mt == 0);

  reset(); g_rc = BLKID_PROBE_OK; g_slow_ms = 900;
  r = irk_blkid_probe_bounded(7, 200, &data, &len, &rc, &err, &b, &cfg, &tr, &mt, &st, &job); printf("  returned=%d\n", g_last_r);
  show("execution bound hit", st, rc, b, cfg, tr, mt, data, len, job);
  assert(st == st_unres && job != 0ull && data == NULL && len == 0);
  usleep(1200000); /* the worker is left alive on purpose: custody, not a leak to free */

  char *ver = malloc(64), *date = malloc(64);
  if (irk_blkid_library_version(ver, 64, date, 64) != 0) { printf("VERSION_QUERY_FAILED\n"); return 1; }
  printf("library version as the linked library reports it: %s (%s)\n", ver, date);
  printf("ALL_BOUNDARY_SCENARIOS_OK\n");
  return 0;
}
