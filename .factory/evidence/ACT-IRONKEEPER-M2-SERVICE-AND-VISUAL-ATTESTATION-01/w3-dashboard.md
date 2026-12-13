# W3 — The embedded dashboard

ACT-IRONKEEPER-M2-SERVICE-AND-VISUAL-ATTESTATION-01
Observed: 2026-12-13 on `root@192.168.50.201`, service executable
`ac7ecf6e…`, rebuilt for this evidence with the dashboard corrections.

## 1. Where it listens

```
LISTEN 0 32 127.0.0.1:9187 0.0.0.0:* users:(("ironkeeper",pid=4057195,fd=4))
```

One listener, loopback only, owned by the service process. There is no second
network listener in the service, and nothing is published beyond `127.0.0.1`.

## 2. What is served

```
GET /                200  text/html; charset=utf-8  10081 bytes
                      Cache-Control: no-store, X-Content-Type-Options: nosniff,
                      Referrer-Policy: no-referrer
                      <meta http-equiv="Content-Security-Policy"
                        content="default-src 'none'; style-src 'unsafe-inline';
                                 script-src 'unsafe-inline'; connect-src 'self'">
GET /api/v1/status   200
GET /api/v1/devices  200  15 devices
GET /api/v1/jobs     200
GET /api/v1/jobs/job-20260101T000000Z-9001   200
GET /api/v1/jobs/unknown                     404
```

The page is one embedded constant (`dashboard.nim`): no bundler, no CDN, no
separate deployment, no external request at all under that CSP.

## 3. The inventory cards

`renderDevices` builds one card per device from `/api/v1/devices`, in a
responsive grid (`repeat(auto-fill, minmax(300px, 1fr))`). Each card renders,
in this order, taken from the served page itself:

```
wwn, serial, model, capacity, temperature, smart health, usage,
ownership, eligibility, operation
```

Every one of those evidence keys is present on **all 15** devices in the live
document (`smart 15, ownership 15, eligibility 15, temperature 15,
operation 15, usage 15`).

Six visual states are distinguished by a left border and dash pattern, all
present in the served CSS: `.disk.member` (active storage member),
`.disk.candidate` (available media candidate), `.disk.running` (running
operation), `.disk.failed`, `.disk.unknown` (dashed, incomplete observation),
`.disk.refused` (dashed). Ownership is never inferred from health: a device

## 4. Unavailable values are visible as unavailable

```
function known(v){return v!==undefined&&v!==null&&String(v).length>0}
function value(parent,label,v){ ...
  if(known(v)){...} else {row.appendChild(el("b","unavailable","unavailable"))}}
```

`.unavailable{color:var(--warn);font-style:italic}` makes an absent value
visually distinct from a present one. That is the path taken for the 15
devices' temperature (no SMART observation has been made: the passive
inventory opens no device and cannot wake one), and `smart health` renders
the observation's own word — `not_observed` — rather than a green tick.

The job card is the same: coverage, percentage, throughput, elapsed,
remaining, temperature, read errors, admission, execution and verdict each
render `unavailable` when the scanner has not reported them.

## 5. Progress is coverage, not elapsed time

```
fill.style.width = ((Number(p.percent_basis_points)||0)/100) + "%"
value(card,"coverage", bytes(p.bytes_read) + " of " + bytes(p.capacity_bytes))
```

The bar width is the reader-reported `percent_basis_points`; the coverage row
is actual bytes read against the exact capacity. Nothing in the page computes
a percentage from the clock. A job whose coverage is complete but whose
health or authority evidence is absent carries its `terminal.verdict` beside
the bar; the bar only takes the terminal colour when the job's own state is
terminal.

## 6. Escaping

The served page contains **zero** occurrences of `innerHTML`; every
device-supplied string — kernel name, WWN, serial, model, state text, reason
— is written with `textContent` through `el(tag, cls, text)`. Escaping here is
structural rather than a sanitiser: there is no HTML sink into which a device
string could be interpolated.

## 7. Device detail and history

Selecting a card opens a detail table with stable identity, serial, model,
protocol, capacity, device number, registration, identity confidence,
observation time, usage with its detail sentence, SMART health with its
reason, temperature with its observation time, ownership and eligibility with
their reasons. Below it, **Operation history** lists every job bound to that
device (by device number or WWN) with its creation time, job identity, state
and state reason — or states explicitly that none has been recorded.

## 8. Nothing host-side is exposed

```
/../etc/passwd                  -> 404
/api/v1/jobs/../../etc/passwd   -> 404
/etc/passwd                     -> 404
/maintenance-scope.json         -> 404
```

The route set is closed (index, four API documents, one job by identity) and
no route reads a path from the request. The maintenance document is never
served; only the job's own record, which names it, is.

## 9. Defect found and corrected here

The document closed twice: the embedded constant ended with a duplicated
`</script></body></html>`, putting stray markup text into the rendered body.
After the correction the **served** bytes contain exactly one `</html>` and
one `</script>` — verified on the served page, not on the source.

## 10. Not established

**Visual verification in a browser was not performed.** The laboratory host is
headless and has no browser installed; the dashboard is consumed from the
operator's workstation. What is established is the served document, its
rendering logic and its live data. Whether the grid looks right on a given
screen is a visual check the operator must make, and no browser automation
framework was installed to pretend otherwise.

whose mount table shows nothing gets `usage.state = no_mount_observed` with
the explicit note that this "is not a statement of ownership", and the
`ownership`/`eligibility` rows are rendered separately from health.

No enclosure or slot is shown anywhere in the page: the inventory carries no
such evidence, so the dashboard does not invent one.
