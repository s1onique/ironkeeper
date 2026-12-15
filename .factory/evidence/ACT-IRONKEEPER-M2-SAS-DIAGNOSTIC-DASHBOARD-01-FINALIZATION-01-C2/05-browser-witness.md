# 05 — Browser witness integrity (R05)

## The claim that was withdrawn

`frontend_witnesses.js` (predecessor evidence) asserted:

```javascript
check("F14 the focused control survives the report-body replacement",
      document.activeElement === control && control.parentNode !== null,
      "focus moved or the node detached");
```

That assertion does not establish what it claims. The shim removes children by
clearing its child array; a removed child keeps its `parentNode` reference,
because nothing detaches it. `parentNode !== null` is therefore true whether or
not the node is in a document, and there is no real document in a shim for it to
be attached to. The conclusion "the focused control survives the report-body
replacement" was a **false positive created by the shim**, and it is withdrawn.

The witness now states its own scope:

```javascript
check("F14 the paging control's click handler runs and the shim still names it",
      document.activeElement === control,
      "shim focus bookkeeping only; real attachment and browser focus are " +
      "established by browser acceptance UI15/UI16, not here");
```

Shim-based witnesses remain valid as **JavaScript logic** witnesses — they
exercise the served script's branching, cache and rendering logic, which is what
C01–C12 in `04-cache-correction.md` use them for. They are not, and are no
longer described as, evidence of attachment, visibility or interactive focus. No
attempt was made to grow the shim into a browser.

## Browser acceptance: PENDING_OPERATOR

Status:

```text
BROWSER_ACCEPTANCE_PENDING_OPERATOR
```

Exact blocker: there is no browser automation in this environment. Probed rather
than assumed — `node`, `jsc`, `deno`, `bun` and `playwright` are absent from
`PATH`; `osascript -l JavaScript` (JXA) works and was used for the logic
witnesses, but JXA is not a browser: it has no rendering tree, no layout, no
real `document`, no keyboard event dispatch and no CSP enforcement. Safari.app is
present on the workstation but is not driven by automation here, and no browser
installation is permitted on the laboratory host. Real-browser acceptance
therefore cannot be executed in this ACT's environment and is **not** claimed.

This disposition does not invalidate native or served-interface qualification,
and it is not a reason to reopen the production frontend: the frontend
implementation is unchanged by this finding, only the claim about it was wrong.

## Candidate access procedure for the operator

The candidate is served by the isolated instance from W5 on the laboratory host
at `192.168.50.201` over a loopback HTTP listener, with a separate state root,
socket and port, and read-only RPC only. To accept it:

1. Establish an SSH tunnel to the isolated listener (the exact port is recorded
   in `07-served-candidate.md` when W5 runs), or browse from the host itself.
2. Open the dashboard in a browser with the developer console and the network
   panel visible.
3. Work through the checklist below against the historical diagnostic job
   `job-20261214T122710Z-0001` and the surface job
   `job-20261213T153619Z-0001`.
4. Capture the five screenshots named in the ACT under
   `evidence/` with the exact filenames `01-fleet-overview.png` … 
   `05-background-scan-distribution.png`, taken from the running candidate.

## Operator acceptance checklist (UI01–UI22)

| ID | Check |
|---|---|
| UI01 | Dashboard renders with no uncaught console errors |
| UI02 | Fleet counters agree with the filter selections |
| UI03 | A device selected by stable identity stays selected across a refresh |
| UI04 | A replacement device does not inherit another device's selection |
| UI05 | Historical surface evidence remains visible |
| UI06 | The INCOMPLETE media verdict is shown separately from execution state |
| UI07 | The original diagnostic projection loads |
| UI08 | The corrected interpretation loads |
| UI09 | The interpretation selector survives an interpretation replacement |
| UI10 | Switching between original and corrected stays operable |
| UI11 | Event pagination advances and returns |
| UI12 | The last page shows exactly the expected number of rows |
| UI13 | A superseded interpretation is replaced (no stale derived panel) |
| UI14 | Responses for one device never appear under another (open two devices quickly) |
| UI15 | Keyboard focus survives the supported refresh interaction |
| UI16 | The focused element is attached to the document (`document.contains(...)`) |
| UI17 | A closed detail section stays closed across a refresh |
| UI18 | An expanded detail section survives periodic refresh |
| UI19 | The console holds no unexpected errors after the above |
| UI20 | CSP is still enforced (no inline-script relaxation) |
| UI21 | No unintended external network requests are made |
| UI22 | The HTTP interface remains read-only (no mutating request is offered) |

Until UI01–UI22 are executed in a real browser, browser acceptance is
`PENDING_OPERATOR` and must not be reported as PASS.
