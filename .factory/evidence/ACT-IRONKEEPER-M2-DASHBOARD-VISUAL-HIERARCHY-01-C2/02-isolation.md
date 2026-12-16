# C2 - W1 / F11: enforced candidate isolation

DISPOSITION: PREVIEW_ISOLATION_ENFORCEMENT_BLOCKED (F11 not corrected)

## Observed state at entry and at closure

Both comparison previews are root-owned processes parented to pid 1, launched
directly with no unit, no sandbox, no capability bounding and no device policy:

| Port | PID | Executable SHA-256 | Containment |
|---|---:|---|---|
| 19187 | 2147832 | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` | none |
| 19188 | 2526116 | `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd` | none |

Both are bound to `127.0.0.1`, which is a *listening scope*, not a boundary: a
root process outside a sandbox can still open `/dev/sd*`, `/dev/sg*`, the
production control socket and production maintenance material at any later
moment. The C1 claims AC29/AC30 rested on "never named by the candidate", which
is absence of reference, not enforced inability - see 01-review-dispositions.json.

## What this session did NOT do

No invocation-owned systemd unit, namespace, `PrivateDevices=`, `DevicePolicy=`,
`CapabilityBoundingSet=`, `ProtectSystem=` or allowlist was created for any
candidate. No ISO01-ISO15 witness was executed. No privilege boundary was
established, and no canary or namespace observation was taken.

A scratch service *was* started on `127.0.0.1:19288` to run the W2 pagination
campaign. It was an ordinary unconfined process. It is explicitly **not**
offered as a containment witness, and no isolation claim is made from it. It
has been stopped.

## Consequences

ISO01-ISO15 are unestablished. C204, C205 and C206 are unestablished. The
prohibition on weakening isolation to obtain a more attractive fleet view is
respected by making no fleet-view or containment claim at all.

## Prerequisites to unblock

1. Reconcile host containment capability (systemd version, available sandbox
   directives, AppArmor/SELinux, existing unit conventions).
2. Create an invocation-owned unit with separate state/config/runtime roots, a
   candidate-owned socket, a loopback-only listener and an explicit writable
   allowlist, with no retained capabilities and no inherited descriptors.
3. Witness ISO01-ISO15 inside that boundary (refusal probes issued inside the
   candidate, never against production, and never by opening a physical device).
4. Only then reconcile the two previews and re-serve inside the boundary.
