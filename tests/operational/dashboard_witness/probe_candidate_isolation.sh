#!/bin/bash
# Witness the candidate-level isolation properties inside a real containment.
#
# It starts ONE invocation-owned transient unit with the containment controls
# and then reads the properties back from the kernel's view of that process.
# Every value printed is an observation, not a configuration assertion.
set -u
W=/root/irk-c2-w2
PORT=19289

systemctl stop irk-c2-candidate 2>/dev/null
sleep 0.5
systemd-run --unit=irk-c2-candidate --collect \
  --property=PrivateDevices=yes \
  --property=DevicePolicy=closed \
  --property=ProtectSystem=strict \
  --property=NoNewPrivileges=yes \
  --property=CapabilityBoundingSet= \
  --property=RestrictNamespaces=yes \
  --property=InaccessiblePaths="/var/lib/ironkeeper /run/ironkeeper /etc/ironkeeper" \
  --property=ReadWritePaths="$W" \
  "$W/build/ironkeeper" serve --config "$W/config.json" --http-port "$PORT"

for _ in $(seq 1 80); do
  curl -sf -o /dev/null "http://127.0.0.1:$PORT/api/v1/status" && break
  sleep 0.25
done

P=$(systemctl show irk-c2-candidate -p MainPID --value)
echo "ISO01 pid=$P"
echo "ISO01 exe=$(readlink /proc/$P/exe)"
echo "ISO01 sha256=$(sha256sum /proc/$P/exe | cut -d' ' -f1)"
echo "ISO01 subject=$(curl -s http://127.0.0.1:$PORT/api/v1/status | python3 -c 'import json,sys;print(json.load(sys.stdin)["source"]["commit"])' 2>/dev/null)"
echo "ISO11 listener=$(ss -lntp 2>/dev/null | grep ":$PORT" | head -1)"
echo "ISO09 $(grep -E '^Cap(Eff|Bnd)' /proc/$P/status | tr '\n' ' ')"
echo "ISO10 nofile_fds=$(ls /proc/$P/fd 2>/dev/null | wc -l)"
echo "ISO06 state_view=$(ls /proc/$P/root/var/lib/ironkeeper 2>&1 | head -1)"
echo "ISO06 etc_view=$(ls /proc/$P/root/etc/ironkeeper 2>&1 | head -1)"
if test -e "/proc/$P/root/dev/sg0"; then echo "ISO08 FAIL present"; else echo "ISO08 PASS absent"; fi
if test -e "/proc/$P/root/dev/sda"; then echo "ISO07 FAIL present"; else echo "ISO07 PASS absent"; fi
echo "ISO12 copied_receipt_http=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$PORT/api/v1/diagnostics/job-20261213T153619Z-0001/receipt)"
echo "ISO13 own_rpc=$(python3 -c "
import socket,json
s=socket.socket(socket.AF_UNIX); s.settimeout(10)
s.connect('$W/run/control.sock')
s.sendall(b'{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"system.status\"}\n')
d=b''
while not d.endswith(b'\n'):
    c=s.recv(65536)
    if not c: break
    d+=c
print(json.loads(d.decode())['result']['status'])
" 2>&1 | tail -1)"
