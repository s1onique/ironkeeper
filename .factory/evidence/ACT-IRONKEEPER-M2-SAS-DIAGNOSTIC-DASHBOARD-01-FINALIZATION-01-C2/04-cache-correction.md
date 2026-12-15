# 04 — R04 frontend derived-cache freshness (W2.2)

Subject: working tree of `b048b40d75fdb6da0ac6febadb6185ecebadc5ef`
(entry), production correction uncommitted in `src/ironkeeper/service/dashboard.nim`.

## Method

The witness does not test a copy of the cache. It tests the script the
production module actually serves:

1. `DashboardHtml` is a const, so a probe (`/tmp/irk-w1/html_probe.nim`)
   imports `ironkeeper/service/dashboard` and writes the served document to a
   file — once from the corrected tree (82,515 bytes) and once from a pristine
   `git archive` checkout of the entry subject (81,155 bytes).
2. The single `<script>` block is extracted verbatim (73,200 / 71,840 bytes).
3. The incumbent DOM shim
   (`.../finalization-01/frontend_shim.js`) is prepended so the served script
   runs as it does in a browser, then the witness runs under the JavaScript
   runtime that is actually present: `osascript -l JavaScript` (JXA).
   `node`, `jsc`, `deno`, `bun` and `playwright` are absent on this workstation;
   Safari.app is present. JXA evaluates correctly (`1+1` → `2`).
4. The witness detects which cache surface it loaded and adapts: the corrected
   document exposes `diagCachePut/diagCacheGet`, the entry document only
   `diagCache` + `cachedDetail`. Where the entry document must be driven, the
   witness performs that document's **own** write statement
   (`diagCache[key]=doc`, served-entry.js:428 for the interpretation panel and
   :1046 for the paginated detail) and then observes its **own** reader
   `cachedDetail` — it never reimplements the logic under test.

Raw paired output: `w2-c-witness-run.txt`. Witness source: `w2-c-witness.js`.

## RED — the entry document, observed

```text
NOTE mode=entry diagCacheLimit=absent diagDerivedTtlMs=absent
PASS C01 original reused after 1h=true
PASS C02-RED entry serves unavailable interpretation after 1h=true (refetch path never reached)
PASS C04-RED entry still serves superseded interpretation after 1h=true
PASS C05-RED entry kept first artifact identity=true
PASS C07-RED entry has no limit: entries=5 (unbounded by construction)
PASS C08-RED entry never evicts, so no post-eviction path exists to check
PASS C12-RED entry stores whatever it is handed, including null (key-present=true)
```

The entry defect is precise: the load path consults the cache first
(`var cached=diagCache[key]; if(cached){present(cached);return}`), the fetch
handler stores the answer unconditionally, and nothing ever invalidates it. An
unavailable interpretation or a superseded one is therefore served for the life
of the page. The witness reached the RED form on the second attempt: an earlier
version re-put the corrected artifact in entry mode, which simulated the very
re-fetch whose impossibility *is* the defect, and reported a false GREEN. That
correction is recorded rather than silently discarded.

## GREEN — the corrected document, observed

```text
NOTE mode=corrected diagCacheLimit=24 diagDerivedTtlMs=4000
PASS C01 original reused after 1h=true
PASS C02 negative-retained=false published-artifact-served=true
PASS C04 after-ttl=re-fetch successor=served
PASS C05 changed-artifact-re-read=true
PASS C06 successor-served=true
PASS C07 entries=24 order=24 limit=24
PASS C08 evicted=true after-refetch=true
PASS C09 selected-interpretation-conserved=true
PASS C10 selected-page-conserved=true
PASS C11 other-device-isolated=true
PASS C12 null-retained=false unbound-retained=false
```

## Coverage

| ID | Result |
|---|---|
| C01 original receipt cache reused | PASS — immutable document reused after 1 h; no clock consulted |
| C02 unavailable becomes available | **RED on entry, GREEN after correction** |
| C03 refused interpretation becomes valid | PASS — same mechanism as C02 (`available:false` and non-`bound` never retained) |
| C04 corrected interpretation superseded | **RED on entry, GREEN after correction** |
| C05 same job, changed artifact identity | RED entry (key held first identity) / GREEN (re-read) |
| C06 stale response after successor | PASS — the later response for a key is the one served |
| C07 entry limit enforced | GREEN (24/24); entry unbounded |
| C08 eviction then correct retrieval | GREEN; entry has no eviction path |
| C09 selected interpretation conserved | PASS both |
| C10 selected event page conserved | PASS both |
| C11 cross-device isolation | PASS both |
| C12 failed fetch does not poison cache | RED entry (stores `null`) / GREEN (never retained) |

C06 is witnessed at cache level (successor precedence for a key). The
per-panel generation guards (`ui.detailGen`, `ui.interpGen`) that discard a late
response before it reaches the cache are unchanged from the entry subject and
were verified by reading the served script, not by a new witness.

## B matrix completed

The four controls that this document previously listed as unexercised are now
witnessed against a real `ServiceState` fixture (`w2-b-remainder-run.txt`,
10 checks, 0 failed): B04 growth past the bound is refused rather than
truncated; B09 an oversized derived artifact is reported as `too_large`, which is
asserted to be a distinct state from `absent`; B10 an unobservable receipt
refuses the binding and no derived document is fabricated in its place; B14 the
historical receipt is still selectable after the aggregate cache has evicted it.
The full B matrix is therefore 15 of 15 (`w2-b-witness-run.txt` for B01–B03,
B05–B08, B11–B13, B15; `w2-b-remainder-run.txt` for B04, B09, B10, B14).
