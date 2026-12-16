# C2 - W8: browser disposition and operator handoff

BROWSER_ACCEPTANCE=PENDING_OPERATOR

No browser was exercised. No screenshot was taken or fabricated, no browser
tooling was installed, and no B01-B24 observation is claimed. DOM-shim and
JavaScriptCore results establish interaction logic only; they are not browser
observations of focus-ring visibility, layout or the accessibility tree, and none
is offered as such.

## Comparison URLs as they actually stand

```text
http://127.0.0.1:19187/   -> qualified comparison predecessor, sha 4b15eea8..., left running and untouched
http://127.0.0.1:19188/   -> C2 qualified successor,            sha f1734ab9..., served in an enforced boundary
```

The 19188 instance is now `irk-c2-final.service`: it is a real systemd unit,
enabled, and it survives termination of the coding agent's session. It listens on
`127.0.0.1:19188` only.

The previous 19188 occupant (`9d86f0c...`, sha `0a81b159...`) ran inside a
transient `session-4239.scope`, so it would not have survived session termination.
It was stopped only after its executable digest was verified, and its executable
and evidence remain on disk.

The 19187 instance remains an unconfined root listener on loopback. That is
reported plainly rather than dressed up: its isolation is unchanged from the
predecessor and it is not offered as an isolated candidate.

## SSH forwarding (from the operator workstation)

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 19187:127.0.0.1:19187 \
  -L 19188:127.0.0.1:19188 \
  root@192.168.50.201
```

Then open `http://127.0.0.1:19187/` and `http://127.0.0.1:19188/`.

## Stop procedure for the candidate

The successor is a unit, so the safe stop names the unit:

```sh
systemctl stop irk-c2-final.service
```

Before signalling anything by PID, reconcile the identity, because a PID quoted in
a document is not process authority:

```sh
systemctl show -p MainPID --value irk-c2-final.service
readlink -f /proc/<pid>/exe   # must be the staged e819ccb... executable
sha256sum /proc/<pid>/exe     # must be f1734ab9...
```

Production (`ironkeeper.service`, port 9187, executable
`750e2255756608ce...`) must never be signalled and was not touched by this ACT.

## What the operator can verify without trusting this record

- `sha256sum /root/ironkeeper-staging/e819ccb.../ironkeeper` equals the digest
  embedded in `MANIFEST.md`, and equals the running process's executable.
- `sha256sum -c MANIFEST.sha256` in the staging directory passes.
- Both historical receipts served over HTTP are byte-identical to the protected
  digests `09a383002d8bbe06...` and `61cbc4a2cb860cfe...`.
- Invalid page identities are refused, not clamped: `events/-1` 400,
  `events/9999` 404, `events/abc` 400.

## What remains unestablished and must not be presented as done

- Browser acceptance (B01-B24) — the operator's own step.
- Checkpoint durability acknowledgement CP03-CP07: the job view publishes
  `durability` as `unavailable`, because the conserved historical checkpoint's
  baseline names the production path and the conservation binding correctly
  refuses to bind the candidate copy.
- Production deployment of this artifact — not authorised by C2.
- Physical diagnostic expansion validation and sas-used-v2 — not authorised here.

