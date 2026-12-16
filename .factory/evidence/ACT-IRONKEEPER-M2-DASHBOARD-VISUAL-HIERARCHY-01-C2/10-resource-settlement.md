# C2 - W8: resource and background-result settlement

## Settled (invocation-owned)

| Resource | Action |
|---|---|
| scratch service on 127.0.0.1:19288 (pid in `/root/irk-c2-w2/serve.pid`) | stopped; `ss` shows 0 listeners on 19288 |
| scratch reversal copy `/tmp/state.nim.orig` | consumed for restoration, left in place (harmless, host-local) |
| scratch witness binary `/tmp/pgw` | retained as witness artefact |
| witness build tree `/root/irk-c2-w2` | retained: contains source, fixture, campaign scripts, `serve.log`, `build.log` |

No production process was signalled. No broadly-scoped cleanup of `/root` or
`/tmp` was performed, and no predecessor-owned scratch root was removed.

## Background results

Every background command launched in this session was awaited to a terminal
result and consumed: the build job (`cmd_mxpn8iz5xmgn8e6k`, exit observed with
its log tail read). No launcher or outer-shell exit was mistaken for a product
result.

## Distinction the ACT requires

```text
PRODUCT_OBLIGATIONS_SETTLED            partial - W0 and W2 closed; W1, W3(partial), W4-W7 open
BACKGROUND_RESULTS_OBSERVED            true - the only backgrounded job was awaited
HOST_SETTLEMENT_ACKNOWLEDGEMENT_UNRESOLVED  not re-observed in this session
```

The predecessor's completion-hold defect did not recur in an observable way
during this work, so no host-runtime finding is claimed either way.

## Production conservation (re-observed at closure)

| Value | Entry | Closure |
|---|---|---|
| executable sha256 | 750e2255...b9e1 | 750e2255...b9e1 |
| service MainPID / start | 1012017 / 2026-12-14T12:26:03 | 1012017 / 2026-12-14T12:26:03 |
| surface receipt | 09a38300...f36a | 09a38300...f36a |
| diagnostic receipt | 61cbc4a2...548f | 61cbc4a2...548f |
| maintenance authority | 868c96cb...9781 | 868c96cb...9781 |
| checkpoint | 8cc1cbd8...ce0e | 8cc1cbd8...ce0e |
| detector record | 9ca2dbe6...a06c | 9ca2dbe6...a06c |

No unauthorized difference. No physical operation was performed at any point.
