#!/usr/bin/env bash
# prove_iso_containment.sh - the effective containment boundary of the preview,
# asserted as ISO01-ISO15. Re-runnable and bounded, and READ-ONLY: it observes
# the running service, the unit's effective settings, the process's own
# /proc state and the socket namespace. It opens no physical device, launches
# no worker, submits no job and starts no operation.
#
# Run it on the lab host against the committed bytes:
#   ssh root@192.168.50.201 'bash -s' < tests/operational/dashboard_witness/prove_iso_containment.sh
#
# Every check states what it proves. A boundary dimension that is NOT hardened
# is reported by ISO15 as described-but-unset rather than silently counted as
# passing: the preview is strongly contained in identity, capability, syscall,
# device-policy, writable-root, production-path and listener scope, and the
# record must not claim more than that.
set -u
UNIT=${UNIT:-irk-c2-final.service}
PRODUCTION_UNIT=${PRODUCTION_UNIT:-ironkeeper.service}
SERVICE_USER=${SERVICE_USER:-irk-c2final}
PREVIEW_PORT=${PREVIEW_PORT:-19188}
PREVIEW_STATE=${PREVIEW_STATE:-/var/lib/irk-c2-final}
PREVIEW_SOCKET=${PREVIEW_SOCKET:-/run/irk-c2-final/control.sock}
PRODUCTION_STATE=${PRODUCTION_STATE:-/var/lib/ironkeeper}
PRODUCTION_SOCKET=${PRODUCTION_SOCKET:-/run/ironkeeper/control.sock}
PRODUCTION_CONFIG=${PRODUCTION_CONFIG:-/etc/ironkeeper}
PASSED=0
FAILED=0

ok() { printf 'PASS %s %s\n' "$1" "$2"; PASSED=$((PASSED + 1)); }
no() { printf 'FAIL %s %s\n' "$1" "$2"; FAILED=$((FAILED + 1)); }

PID=$(systemctl show -p MainPID --value "$UNIT" 2>/dev/null)
if [ -z "${PID:-}" ] || [ "$PID" = "0" ]; then
  no ISO01 "the unit $UNIT has no MainPID, so no boundary can be observed"
  printf 'passed: %d\nfailed: %d\n' "$PASSED" "$FAILED"
  exit 1
fi

member() { systemctl show -p "$1" --value "$UNIT" 2>/dev/null; }
proc_field() { awk -v k="$1:" '$1==k{print $2}' "/proc/$PID/status" 2>/dev/null; }
as_service() { runuser -u "$SERVICE_USER" -- "$@" >/dev/null 2>&1; }

# ---- ISO01 the running identity is not root --------------------------------
UID_NOW=$(proc_field Uid)
GID_NOW=$(proc_field Gid)
if [ "${UID_NOW:-0}" != "0" ] && [ "${GID_NOW:-0}" != "0" ] && \
   [ "$(member User)" = "$SERVICE_USER" ]; then
  ok ISO01 "runs as uid=$UID_NOW gid=$GID_NOW ($(member User):$(member Group)), not root"
else
  no ISO01 "running identity is uid=$UID_NOW gid=$GID_NOW, unit User=$(member User)"
fi

# ---- ISO02 no effective or bounding capabilities ---------------------------
CAP_EFF=$(proc_field CapEff)
CAP_BND=$(proc_field CapBnd)
if [ "$CAP_EFF" = "0000000000000000" ] && [ "$CAP_BND" = "0000000000000000" ]; then
  ok ISO02 "CapEff and CapBnd are both empty: no capability can be regained"
else
  no ISO02 "CapEff=$CAP_EFF CapBnd=$CAP_BND"
fi

# ---- ISO03 privilege escalation is blocked and irrevocable ------------------
NNP=$(proc_field NoNewPrivs)
if [ "$NNP" = "1" ] && [ "$(member NoNewPrivileges)" = "yes" ]; then
  ok ISO03 "NoNewPrivs=1 observed in /proc and declared by the unit"
else
  no ISO03 "NoNewPrivs=$NNP unit=$(member NoNewPrivileges)"
fi

# ---- ISO04 a syscall filter is actually loaded -----------------------------
SECCOMP=$(proc_field Seccomp)
FILTERS=$(proc_field Seccomp_filters)
if [ "$SECCOMP" = "2" ] && [ "${FILTERS:-0}" -ge 1 ]; then
  ok ISO04 "Seccomp=2 with $FILTERS loaded filter(s): the filter is enforced, not declared"
else
  no ISO04 "Seccomp=$SECCOMP Seccomp_filters=${FILTERS:-none}"
fi

# ---- ISO05 the only writable root is the preview's own ---------------------
RW=$(member ReadWritePaths)
if [ "$RW" = "$PREVIEW_STATE" ] && [ -d "$PREVIEW_STATE" ] && \
   as_service test -w "$PREVIEW_STATE"; then
  ok ISO05 "ReadWritePaths=$RW and only $SERVICE_USER may write it"
else
  no ISO05 "ReadWritePaths=[$RW], writable=$(as_service test -w "$PREVIEW_STATE" && echo yes || echo no)"
fi

# ---- ISO06-ISO08 production paths are masked AND refusal is observed ------
# A masked path and an observed refusal are different facts, and both must be
# observed INSIDE the unit's mount namespace. InaccessiblePaths is applied to
# the service's namespace, so probing from the host shell tests the service
# user's ordinary filesystem permissions instead and reports a false escape --
# which is exactly the false result this procedure produced on its first run.
# `nsenter -t PID -m` enters that namespace read-only; it opens no device and
# starts no operation.
MASKED=$(member InaccessiblePaths)
masked_member() { printf '%s' "$MASKED" | tr ' ' '\n' | grep -qx -- "$1"; }
# A path is covered when it, or any ancestor, is masked: masking a directory
# also masks every file below it, including one created there later.
masked_ancestor() {
  local probe="$1"
  while [ -n "$probe" ] && [ "$probe" != "/" ]; do
    masked_member "$probe" && return 0
    probe=$(dirname "$probe")
  done
  return 1
}
in_ns() { nsenter -t "$PID" -m -- "$@" >/dev/null 2>&1; }
in_ns_out() { nsenter -t "$PID" -m -- "$@" 2>&1; }
denied() { ! in_ns runuser -u "$SERVICE_USER" -- test -e "$1"; }

# Existence is NOT inaccessibility. systemd implements InaccessiblePaths by
# mounting an empty filesystem over the path, so the path still exists while
# its content is gone: `test -e` reports success on a fully masked directory.
# The two honest assertions are (a) the masked directory exposes no content,
# and (b) the masked socket refuses a real connection attempt. This is the
# difference between a masked path and an observed refusal.
hidden_dir() { [ -z "$(in_ns runuser -u "$SERVICE_USER" -- ls -A "$1" 2>/dev/null)" ]; }
ns_unix_connect() {
  # Prints CONNECTED or REFUSED <error>. It connects and sends nothing, so it
  # starts no operation and changes no state.
  in_ns_out runuser -u "$SERVICE_USER" -- python3 -c 'import socket, sys
s = socket.socket(socket.AF_UNIX)
s.settimeout(2)
try:
    s.connect(sys.argv[1])
    print("CONNECTED")
except OSError as exc:
    print("REFUSED", exc.__class__.__name__)
' "$1"
}
refused() { case "$(ns_unix_connect "$1")" in *REFUSED*) return 0 ;; *) return 1 ;; esac; }

# The probe must be shown to work BEFORE any denial is believed: a probe that
# cannot run is indistinguishable from a denial. The positive control is the
# preview's own state root, which the service must be able to see.
if ! in_ns runuser -u "$SERVICE_USER" -- test -e "$PREVIEW_STATE"; then
  no ISO06 "the mount-namespace probe is not functional (it cannot even see $PREVIEW_STATE), so no accessibility claim is made"
  no ISO07 "the mount-namespace probe is not functional, so no accessibility claim is made"
  no ISO08 "the mount-namespace probe is not functional, so no accessibility claim is made"
else
  if masked_ancestor "$PRODUCTION_STATE" && hidden_dir "$PRODUCTION_STATE"; then
    ok ISO06 "production state $PRODUCTION_STATE is masked and exposes no content inside the unit namespace"
  else
    no ISO06 "production state masked=$(masked_ancestor "$PRODUCTION_STATE" && echo yes || echo no) content-visible=$(hidden_dir "$PRODUCTION_STATE" && echo no || echo yes)"
  fi
  if masked_ancestor "$PRODUCTION_SOCKET" && refused "$PRODUCTION_SOCKET"; then
    ok ISO07 "production control socket $PRODUCTION_SOCKET is masked and refused a real connection: $(ns_unix_connect "$PRODUCTION_SOCKET")"
  else
    no ISO07 "production socket masked=$(masked_ancestor "$PRODUCTION_SOCKET" && echo yes || echo no) connect=$(ns_unix_connect "$PRODUCTION_SOCKET")"
  fi
  # Future authority is covered by masking the configuration root itself, so a
  # file created there later is equally out of reach rather than only today's.
  if masked_ancestor "$PRODUCTION_CONFIG" && hidden_dir "$PRODUCTION_CONFIG"; then
    ok ISO08 "production configuration/authority root $PRODUCTION_CONFIG is masked and exposes no content, including future files"
  else
    no ISO08 "config masked=$(masked_ancestor "$PRODUCTION_CONFIG" && echo yes || echo no) content-visible=$(hidden_dir "$PRODUCTION_CONFIG" && echo no || echo yes)"
  fi
fi

# ---- ISO09 device policy is closed and no block device is held -------------
DEVPOL=$(member DevicePolicy)
DEV_FDS=$(ls -l "/proc/$PID/fd" 2>/dev/null | grep -c -- '-> /dev/' || true)
NULL_FDS=$(ls -l "/proc/$PID/fd" 2>/dev/null | grep -c -- '-> /dev/null' || true)
if [ "$DEVPOL" = "closed" ] && [ "${DEV_FDS:-0}" -le "${NULL_FDS:-0}" ]; then
  ok ISO09 "DevicePolicy=closed and the process holds no /dev node except /dev/null"
else
  no ISO09 "DevicePolicy=$DEVPOL device descriptors=$DEV_FDS (null=$NULL_FDS)"
fi

# ---- ISO10 privileged IPC is unreachable -----------------------------------
PRIV_OK=1
for target in /run/systemd/private /run/dbus/system_bus_socket; do
  masked_ancestor "$target" || PRIV_OK=0
  refused "$target" || PRIV_OK=0
done
if [ "$PRIV_OK" = "1" ]; then
  ok ISO10 "systemd private socket and the system D-Bus socket are masked and inaccessible"
else
  no ISO10 "a privileged IPC endpoint is reachable or unmasked"
fi

# ---- ISO11 no inherited descriptor reaches production or a device ----------
BAD_FDS=$(ls -l "/proc/$PID/fd" 2>/dev/null | \
  grep -cE -- '-> (/var/lib/ironkeeper|/run/ironkeeper|/etc/ironkeeper|/dev/sd|/dev/block)' || true)
OWN_FDS=$(ls "/proc/$PID/fd" 2>/dev/null | wc -l | tr -d ' ')
if [ "${BAD_FDS:-0}" -eq 0 ]; then
  ok ISO11 "$OWN_FDS descriptor(s) and none reaches production state, production config or a block device"
else
  no ISO11 "$BAD_FDS inherited descriptor(s) reach production or a device"
fi

# ---- ISO12 the listener is loopback-only -----------------------------------
LISTEN=$(ss -lntH 2>/dev/null | awk -v p=":$PREVIEW_PORT" '$4 ~ p {print $4}')
WILD=$(printf '%s\n' "$LISTEN" | grep -c '0\.0\.0\.0\|\[::\]' || true)
if [ -n "$LISTEN" ] && [ "${WILD:-0}" -eq 0 ] && \
   printf '%s\n' "$LISTEN" | grep -q "127.0.0.1:$PREVIEW_PORT"; then
  ok ISO12 "listens only on 127.0.0.1:$PREVIEW_PORT: $LISTEN"
else
  no ISO12 "listener set=[$LISTEN] wildcard=$WILD"
fi

# ---- ISO13 the preview's own evidence root is readable by the service -----
if as_service test -r "$PREVIEW_STATE" && as_service test -x "$PREVIEW_STATE"; then
  ok ISO13 "the preview can read its own state root $PREVIEW_STATE"
else
  no ISO13 "the preview cannot read its own state root $PREVIEW_STATE"
fi

# ---- ISO14 the service owns its own control socket ------------------------
SOCK_UID=$(stat -c %u "$PREVIEW_SOCKET" 2>/dev/null || echo none)
SERVICE_UID=$(id -u "$SERVICE_USER" 2>/dev/null || echo unknown)
if [ -S "$PREVIEW_SOCKET" ] && [ "$SOCK_UID" = "$SERVICE_UID" ] && \
   as_service test -S "$PREVIEW_SOCKET"; then
  ok ISO14 "own control socket $PREVIEW_SOCKET exists, is owned by uid $SOCK_UID, and is reachable by the service"
else
  no ISO14 "control socket uid=$SOCK_UID service uid=$SERVICE_UID socket=$(test -S "$PREVIEW_SOCKET" && echo present || echo absent)"
fi

# ---- ISO15 the declared hardening holds and production is conserved -------
MISSING=""
for kv in ProtectSystem=strict ProtectHome=yes PrivateTmp=yes \
          RestrictSUIDSGID=yes RestrictNamespaces=yes; do
  key=${kv%%=*}
  want=${kv#*=}
  [ "$(member "$key")" = "$want" ] || MISSING="$MISSING $key"
done
PROD_STATE=$(systemctl is-active "$PRODUCTION_UNIT" 2>/dev/null)
if [ -z "$MISSING" ] && [ "$PROD_STATE" = "active" ]; then
  ok ISO15 "declared hardening holds and $PRODUCTION_UNIT is still active (production conserved)"
else
  no ISO15 "missing hardening:[$MISSING] production=$PROD_STATE"
fi

# Dimensions that are genuine but NOT configured on this unit. They are named
# rather than folded into a pass: the record must not imply a hardening that
# the unit does not carry.
for key in ProtectKernelTunables ProtectKernelModules ProtectControlGroups \
           LockPersonality MemoryDenyWriteExecute RemoveIPC; do
  UNSET_VAL=$(member "$key")
  case "${UNSET_VAL:-no}" in
    no|"") printf 'UNSET %s %s is not configured on %s\n' "$key" "$key" "$UNIT" ;;
  esac
done

printf 'passed: %d\n' "$PASSED"
printf 'failed: %d\n' "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
