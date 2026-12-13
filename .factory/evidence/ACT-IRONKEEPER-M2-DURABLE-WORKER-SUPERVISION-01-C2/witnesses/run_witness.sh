#!/bin/bash
# Launch a witness detached, then hold this session open past the admission
# boundary. The witness worker revalidates the host while it is enumerating
# mount namespaces, and a process that exits inside that window makes the
# namespace provider `partial`, which fails the ownership guard closed. The
# launching session must therefore outlive the admission decision.
set -u
script="${1:?witness script name is required}"
output="${2:?output file name is required}"
cd /root/irk-c3-campaign || exit 1
setsid nohup python3 -u "${script}" > "${output}" 2>&1 < /dev/null &
sleep 1
echo "launched pid=$(pgrep -f "${script%.py}[.]py" | tr '\n' ' ')"
sleep 45
echo "launch session held past the admission boundary"
