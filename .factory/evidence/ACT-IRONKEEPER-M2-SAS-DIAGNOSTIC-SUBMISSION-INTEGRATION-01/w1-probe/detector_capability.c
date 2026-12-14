/* W1.1 — library capability vs Ironkeeper qualification.
 *
 * Read-only measurement of the **actual linked library**:
 *   * library version and date, from blkid_get_library_version();
 *   * presence of each required detector in the library's own superblock
 *     enumeration (blkid_superblocks_get_name) with its usage class;
 *   * blkid_known_fstype() for the same names, which is the library's second
 *     vocabulary and the only way a member format such as zfs_member is
 *     answerable.
 *
 * It opens no device and writes nothing.
 */
#include <stdio.h>
#include <string.h>
#include <blkid/blkid.h>

static const char *names[3] = {"zfs_member", "LVM2_member", "linux_raid_member"};

int main(void)
{
    const char *ver = NULL, *date = NULL;
    blkid_get_library_version(&ver, &date);
    printf("library_version=%s\n", ver ? ver : "");
    printf("library_date=%s\n", date ? date : "");

    const char *pub = NULL;
    int usage = 0, total = 0;
    int found[3] = {0, 0, 0};
    for (int idx = 0; idx <= 4096; idx++) {
        if (blkid_superblocks_get_name(idx, &pub, &usage) != 0) break;
        if (!pub) continue;
        total++;
        for (int i = 0; i < 3; i++)
            if (strcmp(pub, names[i]) == 0) {
                found[i] = 1;
                printf("enumerated name=%s usage=%d index=%d\n", pub, usage, idx);
            }
    }
    printf("enumerated_total=%d\n", total);

    for (int i = 0; i < 3; i++)
        printf("known_fstype(%s)=%d enumerated=%d\n",
               names[i], blkid_known_fstype(names[i]), found[i]);
    return 0;
}
