#!/bin/bash
# Witness ISO02-ISO15 against the PERSISTENT invocation-owned unit.
#
# It does not create the unit: that is done once, from the unit file under
# repository custody. This script only restarts it and reads properties back
# from the kernel, so every printed value is an observation.
set -u
W=/root/irk-c2-w2
PORT=19289
UNIT=irk-c2-candidate

systemctl restart "$UNIT"
for _ in $(seq 1 80); do
  curl -sf -o /dev/null "http://127.0.0.1:$PORT/api/v1/status" && break
  sleep 0.25
done

P=$(systemctl show "$UNIT" -p MainPID --value)
echo "ISO01 unit_state=$(systemctl is-active "$UNIT")"
echo "ISO01 enabled=$(systemctl is-enabled "$UNIT" 2>&1)"
echo "ISO01 pid=$P"
echo "ISO01 exe=$(readlink /proc/$P/exe)"
echo "ISO01 sha256=$(sha256sum /proc/$P/exe | cut -d' ' -f1)"
curl -s "http://127.0.0.1:$PORT/api/v1/status" -o /tmp/st.json
python3 - <<'PY'
import json
d = json.load(open('/tmp/st.json'))
s = d.get('source') or {}
print("ISO01 embedded_subject=%s variant=%s" % (s.get('commit'), s.get('build_variant')))
print("ISO02 self_digest=%s" % ((d.get('executable') or {}).get('digest')))
PY
echo "ISO11 listener=$(ss -lntp 2>/dev/null | grep ":$PORT" | awk '{print $4}' | head -1)"
echo "ISO09 $(grep -E '^Cap(Eff|Bnd)' /proc/$P/status | tr '\n' ' ')"
echo "ISO10 open_fds=$(ls /proc/$P/fd 2>/dev/null | wc -l)"
echo "ISO06 state_view=[$(ls /proc/$P/root/var/lib/ironkeeper 2>&1 | head -1)]"
echo "ISO06 etc_view=[$(ls /proc/$P/root/etc/ironkeeper 2>&1 | head -1)]"
if test -e "/proc/$P/root/dev/sg0"; then echo "ISO08 FAIL present"; else echo "ISO08 PASS absent"; fi
if test -e "/proc/$P/root/dev/sda"; then echo "ISO07 FAIL present"; else echo "ISO07 PASS absent"; fi
echo "ISO12 copied_receipt_http=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$PORT/api/v1/diagnostics/job-20261213T153619Z-0001/receipt)"
echo "ISO13 own_rpc=$(python3 - <<'PY'
import socket, json
s = socket.socket(socket.AF_UNIX)
s.settimeout(10)
s.connect('/root/irk-c2-w2/run/control.sock')
s.sendall(b'{"jsonrpc":"2.0","id":1,"method":"system.status"}\n')
data = b''
while not data.endswith(b'\n'):
    chunk = s.recv(65536)
    if not chunk:
        break
    data += chunk
print(json.loads(data.decode())['result']['status'])
PY
)"

# ---- ISO14: restart under the same unit conserves enforcement -------------
BEFORE=$P
systemctl restart "$UNIT"
for _ in $(seq 1 80); do
  curl -sf -o /dev/null "http://127.0.0.1:$PORT/api/v1/status" && break
  sleep 0.25
done
AFTER=$(systemctl show "$UNIT" -p MainPID --value)
echo "ISO14 pid_before=$BEFORE pid_after=$AFTER"
echo "ISO14 sha_after=$(sha256sum /proc/$AFTER/exe | cut -d' ' -f1)"
echo "ISO14 caps_after=$(grep -E '^Cap(Eff|Bnd)' /proc/$AFTER/status | tr '\n' ' ')"
if test -e "/proc/$AFTER/root/dev/sg0"; then echo "ISO14 FAIL sg0 visible"; else echo "ISO14 PASS sg0 still absent"; fi
echo "ISO14 listener_after=$(ss -lntp 2>/dev/null | grep ":$PORT" | awk '{print $4}' | head -1)"

# ---- ISO15: production and both previews conserved ------------------------
echo "ISO15 prod_sha=$(sha256sum /usr/local/bin/ironkeeper | cut -d' ' -f1)"
echo "ISO15 prod_pid=$(systemctl show ironkeeper.service -p MainPID --value)"
echo "ISO15 previews_listening=$(ss -lntp 2>/dev/null | grep -cE '19187|19188')"
echo "ISO15 surface_receipt=$(sha256sum /var/lib/ironkeeper/jobs/job-20261213T153619Z-0001/terminal.json | cut -d' ' -f1)"
echo "ISO15 detector_record=$(sha256sum /var/lib/ironkeeper/qualification/residual-detectors.record | cut -d' ' -f1)"
