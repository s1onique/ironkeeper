#!/bin/sh
# W1.3 — native residual-detector qualification campaign.
#
# Every resource is invocation-owned under QROOT. The predecessor media are
# opened read-only and their digests are compared before and after, so the
# campaign proves it did not modify them. The MD array is a uniquely named
# array on two loop devices over invocation-owned images; it is created,
# observed, and stopped again within this script, and the teardown runs on
# every exit path.
set -u

TAG=$(date -u +%Y%m%dT%H%M%SZ)
QROOT=/root/irk-w1-run/inv-$TAG
MEDIA=$QROOT/media
STATE=$QROOT/state
mkdir -p "$MEDIA" "$STATE" || exit 1
chmod 700 "$QROOT"

LOOPS=""
ARRAY=""
cleanup() {
  if [ -n "$ARRAY" ]; then mdadm --stop "$ARRAY" >/dev/null 2>&1; fi
  for loop in $LOOPS; do losetup -d "$loop" >/dev/null 2>&1; done
}
trap cleanup EXIT INT TERM

echo "qroot=$QROOT"
echo "tag=$TAG"

echo "== isolation: md and loop state before =="
cat /proc/mdstat
losetup -a | sed 's/^/losetup: /'
mdadm --detail --scan 2>/dev/null | sed 's/^/mdscan: /'

echo "== predecessor media digests before (read-only use) =="
sha256sum /root/irk-zfs-witness.img /root/irk-lvm-witness.img

# The controlled blank: an image this invocation created and owns.
if ! truncate -s 67108864 "$MEDIA/blank.img"; then echo "FAIL blank"; exit 1; fi
echo "blank_image=$MEDIA/blank.img"

# The MD member: produced here, by mdadm, on devices this invocation owns.
truncate -s 67108864 "$MEDIA/md-a.img" || exit 1
truncate -s 67108864 "$MEDIA/md-b.img" || exit 1
A=$(losetup --find --show "$MEDIA/md-a.img") || exit 1
LOOPS="$A"
B=$(losetup --find --show "$MEDIA/md-b.img") || exit 1
LOOPS="$A $B"
echo "loop_a=$A loop_b=$B"
ARRAY=/dev/md/irk-w1-$TAG
mdadm --create --run --force --metadata=1.2 --homehost=none \
      --level=raid1 --raid-devices=2 "$ARRAY" "$A" "$B" </dev/null
echo "== md during production =="
cat /proc/mdstat
mdadm --detail "$ARRAY" 2>/dev/null | sed -n '1,12p'
mdadm --stop "$ARRAY" >/dev/null 2>&1
ARR_RC=$?
ARRAY=""
echo "md_stop_rc=$ARR_RC"
losetup -d "$A" >/dev/null 2>&1
losetup -d "$B" >/dev/null 2>&1
LOOPS=""
echo "== isolation: md and loop state after teardown =="
cat /proc/mdstat
losetup -a | sed 's/^/losetup: /'

echo "== producer-created MD member read back by the CLI (cross-check) =="
blkid -p "$MEDIA/md-a.img"

echo "== native qualification through the production machinery =="
/root/irk-w1-run/w1qual \
  --state-root="$STATE" \
  --blank="$MEDIA/blank.img" \
  --witness=zfs_member:zfs_member:/root/irk-zfs-witness.img \
  --witness=LVM2_member:LVM2_member:/root/irk-lvm-witness.img \
  --witness=linux_raid_member:linux_raid_member:"$MEDIA/md-a.img"
RC=$?
echo "harness_rc=$RC"

echo "== predecessor media digests after =="
sha256sum /root/irk-zfs-witness.img /root/irk-lvm-witness.img
echo "== invocation-owned artefacts =="
find "$QROOT" -maxdepth 2 -printf '%p %s\n' | sort
exit $RC
