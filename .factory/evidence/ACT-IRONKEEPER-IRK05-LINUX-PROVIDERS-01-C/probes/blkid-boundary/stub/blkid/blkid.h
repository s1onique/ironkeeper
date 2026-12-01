#ifndef IRK_STUB_BLKID_H
#define IRK_STUB_BLKID_H
#include <stddef.h>
#include <stdint.h>
#define BLKID_SUBLKS_TYPE 1u
#define BLKID_SUBLKS_SECTYPE 2u
#define BLKID_SUBLKS_USAGE 4u
#define BLKID_SUBLKS_VERSION 8u
#define BLKID_PARTS_ENTRY_DETAILS 1u
#define BLKID_PROBE_OK 0
#define BLKID_PROBE_NONE 1
#define BLKID_PROBE_ERROR (-1)
#define BLKID_PROBE_AMBIGUOUS (-2)
typedef struct blkid_probe_st *blkid_probe;
blkid_probe blkid_new_probe(void);
int blkid_probe_set_device(blkid_probe pr, int fd, uint64_t offset, uint64_t size);
int blkid_probe_enable_superblocks(blkid_probe pr, int state);
int blkid_probe_set_superblocks_flags(blkid_probe pr, int flags);
int blkid_probe_enable_partitions(blkid_probe pr, int state);
int blkid_probe_set_partitions_flags(blkid_probe pr, int flags);
int blkid_do_safeprobe(blkid_probe pr);
int blkid_do_probe(blkid_probe pr);
int blkid_reset_probe(blkid_probe pr);
int blkid_probe_numof_values(blkid_probe pr);
int blkid_probe_get_value(blkid_probe pr, int num, char **name, char **value, size_t *len);
int blkid_get_library_version(const char **version_str, const char **date_str);
void blkid_free_probe(blkid_probe pr);
#endif
