#!/bin/bash
# ISO14 (restart conserves enforcement) and ISO15 (conservation) witnesses.
set -u
W=/root/irk-c2-w2
PORT=19289

P1=$(systemctl show irk-c2-candidate -p MainPID --value)
echo "ISO14 before_pid=$P1"
systemctl restart irk-c2-candidate
for _ in $(seq 1 80); do
  curl -sf -o /dev/null "http://127.0.0.1:$PORT/api/v1/status" && break
  sleep 0.25
done
P2=$(systemctl show irk-c2-candidate -p MainPID --value)
echo "ISO14 after_pid=$P2"
echo "ISO14 exe_after=$(readlink /proc/$P2/exe)"
echo "ISO14 sha_after=$(sha256sum /proc/$P2/exe | cut -d' ' -f1)"
grep -E '^Cap(Eff|Bnd)' /proc/$P2/status | tr '\n' ' '
echo
if test -e "/proc/$P2/root/dev/sg0"; then echo "ISO14 FAIL sg0 visible"; else echo "ISO14 PASS sg0 still absent"; fi
echo "ISO14 listener_after=$(ss -lntp 2>/dev/null | grep ":$PORT" | awk '{print $4}')"
curl -s "http://127.0.0.1:$PORT/api/v1/status" -o /tmp/st.json
python3 - <<'PY'
import json
d = json.load(open('/tmp/st.json'))
s = d.get('source') or {}
print("ISO01 subject=%s variant=%s" % (s.get('commit'), s.get('build_variant')))
print("ISO01 executable_digest=%s" % ((d.get('executable') or {}).get('digest')))
PY
echo "ISO15 prod_sha=$(sha256sum /usr/local/bin/ironkeeper | cut -d' ' -f1)"
echo "ISO15 prod_pid=$(systemctl show ironkeeper.service -p MainPID --value)"
echo "ISO15 previews_listening=$(ss -lntp 2>/dev/null | grep -cE '19187|19188')"
echo "ISO15 surface=$(sha256sum /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json | cut -d' ' -f1)"
