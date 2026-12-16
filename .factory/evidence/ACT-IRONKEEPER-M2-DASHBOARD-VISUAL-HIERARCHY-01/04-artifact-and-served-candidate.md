# 04 — Artifact and served candidate

## Staged artifact

| Property | Value |
|---|---|
| Path | `/root/ironkeeper-staging/e6435e1a24dc15b88aaf9df68515ef5959c6f22e/ironkeeper` |
| SHA256 | `44300523559b85f5e46213acd3c3307abd1cb1c264de72098c5e98c5d0e94526` |
| Size | `4237952` bytes |
| ELF Build ID | `477754fb2efb9e66993381aa36f1489c75137b58` |
| Embedded source commit | `e6435e1a24dc15b88aaf9df68515ef5959c6f22e` (present in the binary) |
| Build variant | `production` (self-reported by `system.status` and by the daemon log) |
| libblkid | `libblkid.so.1` linked natively |

The daemon's own startup line binds the three identities together:

```text
ironkeeper: source e6435e1a24dc15b88aaf9df68515ef5959c6f22e (0.1.0-dev, production),
            executable 44300523559b85f5e46213acd3c3307abd1cb1c264de72098c5e98c5d0e94526
ironkeeper: 15 physical device(s) observed; no operation is started by the service
```

## Metadata-write surface

The binary imports only probe configuration and read entry points:
`blkid_new_probe`, `blkid_probe_set_device`, `blkid_probe_enable_superblocks`,
`blkid_probe_enable_partitions`, `blkid_probe_set_partitions_flags`,
`blkid_probe_set_superblocks_flags`, `blkid_do_probe`, `blkid_do_safeprobe`,
`blkid_probe_get_value`, `blkid_probe_numof_values`, `blkid_free_probe`,
`blkid_get_library_version`, `blkid_known_fstype`.

The on-disk metadata-writing entry point `blkid_do_wipe` is absent, and no
`sg_format` or `sdparm` symbol is present.

Correction to an earlier statement of mine: I initially described
`blkid_probe_set_device` and `blkid_probe_set_partitions_flags` as
"metadata-write interfaces". That was wrong — they configure an in-memory
probe object. The real evidence is the absence of `blkid_do_wipe`.

## Test-seam exclusion

The seams are conditional on `when defined(ironkeeperTestSeams)` in
`src/ironkeeper/cli/app.nim`, `cli/attest.nim` and `cli/mediaqual.nim`. The
production build does not define it. **The detecting control has not been
executed**, so seam exclusion is reported as designed-and-not-observed rather
than established.

## Served candidate

| Property | Value |
|---|---|
| Command | `/root/ironkeeper-staging/e6435e1.../ironkeeper serve --config /root/irk-m2vh/ironkeeper.json --http-port 19188` |
| Process | `ironkeeper`, pid `2411402`, `/proc/2411402/exe` → the staged path above |
| Config | `/root/irk-m2vh/ironkeeper.json` (separate from the predecessor and from production) |
| State root | `/root/irk-m2vh/state` |
| Runtime root | `/root/irk-m2vh/run`, socket `/root/irk-m2vh/run/control.sock` |
| Logs | `/root/irk-m2vh/log/serve.log` |
| Evidence | `/root/irk-m2vh/state/jobs` holds **copied** jobs including both protected receipts |
| Survival | started with `setsid`, so it outlives the coding-agent session |

Safety configuration is `require_explicit_enrollment=true`,
`allow_destructive_operations=false`, `allow_tests_on_in_use_devices=false`. The
candidate has no production state directory, no maintenance authority and no
worker submission. Historical evidence is copied, not shared.

## Live HTTP campaign (actual listener, 127.0.0.1:19188)

| Check | Result |
|---|---|
| `GET /` | 200, 120947 bytes |
| `GET /index.html` | 200 |
| `GET /api/v1/status` | 200 |
| `GET /api/v1/jobs` | 200 |
| `GET /api/v1/devices` | 200, 15 devices |
| `GET .../job-20261214T122710Z-0001/receipt` | 200, body SHA256 `61cbc4a2…548f` (matches conserved) |
| `GET .../job-20261213T153619Z-0001/receipt` | 200, body SHA256 `09a38300…f36a` (matches conserved) |
| `GET .../job-20261214T122710Z-0001/interpretation` | 200 |
| `GET .../job-20261214T122710Z-0001/events/1` | 200 |
| `GET /api/v1/inventory` | 404 (route does not exist) |
| `GET` unregistered job | 404 |
| path traversal | 404 |

## Live RPC campaign (actual Unix socket, non-authorizing methods only)

| Method | Result |
|---|---|
| `system.status` | OK — `source.commit` = `e6435e1a…`, `build_variant` = `production` |
| `inventory.list` | OK — `complete=true`, 15 devices, 0 findings |
| `job.list` | OK — 4 jobs |
| `job.status` | OK with `{"job_id":"job-20261214T122710Z-0001"}` |
| `attestation.report` | OK for both protected jobs (`sas_diagnostics`; and `sas-used-v1`, stage `TERMINAL`, verdict `INCOMPLETE`) |

A request lacking `"jsonrpc":"2.0"` is rejected with `-32600`, so framing is
enforced. No operation-starting method was invoked.

## Restart conservation (candidate only)

SIGTERM to pid `2411032`, confirmed gone, restarted from the same staged path as
pid `2411402`. Across the restart: job listing hash `ec37bbea…` unchanged (no new
job, no replay), both receipt digests unchanged, `/` still 200 / 120947 bytes,
interpretation still 200. Production MainPID `1012017` and
`ActiveEnterTimestamp` unchanged; predecessor still pid `2147832` on 19187.

Correction recorded: my first measurement reported `running_exe=/usr/bin/bash`
because `pgrep -f "http-port 19188"` matched my own shell wrapper. Re-measured
with `pgrep -x ironkeeper`; that was a probe defect, not a product observation.

## Operator access

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 19187:127.0.0.1:19187 \
  -L 19188:127.0.0.1:19188 \
  root@192.168.50.201
```

- Predecessor: `http://127.0.0.1:19187/`
- Successor: `http://127.0.0.1:19188/`

Both listeners were observed established: 19187 → pid 2147832, 19188 → pid
2411402, production 9187 → pid 1012017.

## Stop procedure (ownership-scoped)

```sh
kill -TERM $(pgrep -x ironkeeper | while read p; do
  tr '\0' ' ' < /proc/$p/cmdline | grep -q 'http-port 19188' && echo $p; done)
```

This terminates only the successor. It matches on the 19188 argument, so it
cannot reach production (9187) or the predecessor (19187).
