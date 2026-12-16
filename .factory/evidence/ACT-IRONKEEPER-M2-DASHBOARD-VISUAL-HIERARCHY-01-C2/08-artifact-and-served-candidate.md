# C2 - W7: qualified artifact and served candidate

DISPOSITION: EXECUTED. One production-variant successor was built from the frozen
subject, staged, and is serving on 19188 inside an enforced boundary as an
invocation-owned systemd unit.

## Artifact

| Field | Observed value |
|---|---|
| subject commit | `e819ccb105db968a890756605e3f128442d44540` |
| subject tree | `72aef7573aa33a017e0bbf06748b84f3dcaa17db` |
| build tool | `tools/build.sh` (incumbent production build), `NIM=/root/nim-2.4.2/bin/nim` |
| compiler | Nim 2.4.2, `--mm:orc`, Linux amd64 |
| variant | `build_variant=production`, `source_commit=e819ccb...`, `source_qualified=true` |
| executable sha256 | `f1734ab9edb8416d69f8ac1c048e996ead5b9a9a2736289d669de8815c1bda1f` |
| size | 4272840 bytes |
| ELF | 64-bit LSB pie, x86-64, `BuildID[sha1]=569da6c90c2b6a5eb160937984785b7666ff0aac` |
| libblkid | links `/lib/x86_64-linux-gnu/libblkid.so.1`; the build's own check reports it references no libblkid writing interface |
| test seam | `IRONKEEPER_TEST_TOOL_DIR` occurs 0 times in the production binary |

The embedded `source_qualified` field is recorded as the build's own statement; it
is not treated as a substitute for the eight native gates, which were executed
separately and are recorded in `07-final-subject-and-gates.json`.

## Staging

`/root/ironkeeper-staging/e819ccb105db968a890756605e3f128442d44540/` contains
`ironkeeper`, `MANIFEST.sha256`, `MANIFEST.md`, `HANDOFF.md`, `gate-matrix.json`
and `residual-detectors.record`. `sha256sum -c MANIFEST.sha256` reports OK for
every listed file.

Detector applicability: the expected prefix `9ca2dbe6` matches exactly one
conserved record, `/root/irk-stage/c1-146f349/residual-detectors.record`
(919 bytes, the production 146f349 qualification record). Its bytes were copied
into staging unchanged and installed nowhere.

A defect in my own first `gate-matrix.json` is recorded rather than hidden: it
derived `established_pass` from PASS verdicts while deriving `failed` from
non-zero exit statuses, so it claimed 8 passes and 1 failure at once, because the
campaign's original `secret_scan` rc=1 was still in the summary. It was
regenerated as 8/8/0/0/0 with the rc=1 recorded under an explicit `corrections`
block as `ENVIRONMENT_INTERFACE_FAILURE_NOT_A_FINDING`, and re-hashed.

## Served candidate

| Field | Observed value |
|---|---|
| unit | `irk-c2-final.service` (enabled; survives the coding agent's session) |
| ExecStart | staged binary, candidate config, `--http-port 19188` |
| MainPID after start | 2665373, running `/proc/<pid>/exe` sha256 `f1734ab9...` = the staged artifact |
| state | `/root/irk-c2-final/state` (candidate-owned copy; source tree not modified) |
| socket | `/root/irk-c2-final/run/control.sock` |
| listener | `127.0.0.1:19188` only |
| containment | `PrivateDevices=yes`, `DevicePolicy=closed`, `ProtectSystem=strict`, `ReadWritePaths=/root/irk-c2-final`, `InaccessiblePaths=/var/lib/ironkeeper /run/ironkeeper /etc/ironkeeper`, `NoNewPrivileges=yes`, empty `CapabilityBoundingSet`, `RestrictNamespaces=yes`, `PrivateTmp=yes` |

## Replacement

19188 was held by PID 2526116 running the predecessor successor
`9d86f0c.../ironkeeper` with sha `0a81b159...`. That digest was verified **before**
any signal; the script refuses on any other holder. The predecessor executable and
its evidence remain on disk. 19187 (`ed9d1ad...`, sha `4b15eea8...`) was left
running and untouched.

## Live HTTP campaign: 24/0

Served: `/`, `/api/v1/status`, `/api/v1/devices`, `/api/v1/jobs`, both job views,
both receipts, the interpretation, `events/0`. Page identity agreed (requested 0,
returned 0).

Refused rather than clamped: `events/-1` 400, `events/9999` 404, `events/abc` 400,
`events/+2` 400, `events/01` 400, 20-digit overflow 400. Unknown job 404, unknown
receipt 404, traversal 404 in both jobs and diagnostics paths.

Both served receipts are byte-identical to the protected digests:
`09a383002d8bbe06...` and `61cbc4a2cb860cfe...`.

A wrong expectation of mine was corrected here rather than the service: the first
run demanded `events/1` be 200. Probing showed `events/0` = 200 and `events/1` =
404 on a single-page roster — the incumbent convention is **0-based**. The service
was right; the campaign now asserts the documented convention.

## RPC population: 14/0

Over the candidate's own socket, using the committed W5 witness
(`rpc_positive_witness.py`, RPC01-RPC11): `system.status`, `inventory.list`,
`job.list`, `job.status` for both jobs, and `attestation.report` **returning** a
receipt for both jobs with the correct identity and families
(`media_qualification`, `sas_diagnostics`); unknown job refused with the
unknown-job code, unknown method with method-not-found, malformed framing with a
parse error. No operation-starting method was sent.

## Restart conservation: 12/0

Only `irk-c2-final.service` was restarted. MainPID 2665373 -> 2666133 with the
executable digest unchanged; both receipts and event page 0 hash
(`e0fe03ea...`) unchanged; job population 4 -> 4; containment re-established;
`/dev/sda` and `/dev/sg0` not visible in the restarted process's namespace;
listener still loopback-only; production unchanged (executable
`750e2255756608ce...`, MainPID 1012017).

## Not established

`durability` remains `unavailable` for the conserved historical checkpoint, because
its baseline names the production path and the conservation binding correctly
refuses to bind the candidate copy. CP03-CP07 are not established. Production
deployment remains unauthorised.

