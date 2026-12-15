# 06 — Browser acceptance disposition

## Disposition

`BROWSER_ACCEPTANCE_PENDING_OPERATOR`

This is a truthful handoff state, not a claim of browser qualification, and it is
not grounds to withhold an otherwise qualified and served candidate.

## Why

No real browser is automatable in this execution environment. The incumbent
frontend witness runs on macOS JavaScriptCore
(`/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc`),
which is a JavaScript engine and not a browser. Executing the UI01–UI22 checklist
under JSC or a DOM shim would not establish real-browser behaviour, so it was not
done and no UI01–UI22 pass is claimed.

## Not claimed

No real-browser qualification is asserted for any of the following, and no
screenshot is presented as captured:

- fleet and transport filters
- stable identity headings
- active, recent and historical grouping
- historical surface evidence
- diagnostic capability matrix
- lifetime telemetry and self-test history
- informational exceptions and background-scan histograms
- event pagination and exact LBA presentation
- original and derived interpretation provenance
- unavailable-versus-zero semantics
- refresh and selection conservation
- responsive layout, console errors, CSP and network behaviour
- focus and actual DOM lifecycle

## What is established instead

The candidate is served and operator-accessible, which is what makes operator
browser acceptance possible:

- dashboard root returns HTTP 200 with an 86 202-byte `text/html` document
- the document carries a Content-Security-Policy meta element
- the same document is reachable from the operator workstation through the
  verified SSH tunnel
- the served script is the exact staged production build

## Operator procedure

```sh
ssh -N -L 19187:127.0.0.1:19187 root@192.168.50.201
```

Open `http://127.0.0.1:19187/` in a real browser and execute the incumbent
UI01–UI22 checklist. Capture desktop and narrower-viewport screenshots at that
time.

## Honest boundary

Source qualification, staging and service delivery are established. Physical
device acceptance and real-browser interaction are not, and are not described as
if they were.
