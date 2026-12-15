/* F13 / FC01-FC12 - positive frontend cache admission and retention.
 *
 * Concatenated **after** the actual served dashboard script (extracted from
 * DashboardHtml, the document the production module renders) and after the
 * established DOM shim. Nothing here reimplements the cache: every case calls
 * the production `diagCachePut` / `diagCacheGet` and reads the production
 * `diagCache` / `diagCacheOrder` / `diagDerivedTtlMs`.
 */
var fcOut = [];
function fcLine(id, ok, detail) {
  fcOut.push((ok ? "PASS " : "FAIL ") + id + " " + detail);
}

var fcClock = 1700000000000;
Date.now = function () { return fcClock; };

function fcSize() { return Object.keys(diagCache).length; }
function fcOrderSize() { return diagCacheOrder.length; }
function fcHas(jobId, choice, page) {
  return diagCacheGet(diagCacheKey(jobId, choice, page)) !== null;
}
function fcReset() {
  Object.keys(diagCache).forEach(function (k) { delete diagCache[k]; });
  diagCacheOrder.length = 0;
  fcClock = 1700000000000;
}

/* The two positive contracts the production responses actually carry. */
var VALID_ORIGINAL = { available: true, job_id: "J", provenance: {},
                       acquisition: {}, events: {}, distributions: {} };
var VALID_BOUND = { available: true, state: "bound",
                    binding: { source_receipt_sha256: "aa11",
                               job_id: "J" } };

function run() {
  fcLine("META", typeof diagCachePut === "function" &&
                 typeof diagCacheGet === "function" &&
                 typeof diagCacheAdmissible === "function",
         "production cache surface present; diagCacheLimit=" + diagCacheLimit +
         " diagDerivedTtlMs=" + diagDerivedTtlMs);

  /* ---- FC01 null response ------------------------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC01", "original", 0), null, false);
  fcLine("FC01", !fcHas("FC01", "original", 0), "null not retained");

  /* ---- FC02 empty object -------------------------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC02", "original", 0), {}, false);
  fcLine("FC02", !fcHas("FC02", "original", 0), "empty object not retained");

  /* ---- FC03 missing availability member ---------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC03", "original", 0),
               { job_id: "FC03", events: {} }, false);
  fcLine("FC03", !fcHas("FC03", "original", 0),
         "missing availability member not retained");

  /* ---- FC04 null availability member ------------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC04", "original", 0),
               { available: null, job_id: "FC04" }, false);
  fcLine("FC04", !fcHas("FC04", "original", 0),
         "null availability member not retained");

  /* ---- FC05 explicitly unavailable response ------------------------------ */
  fcReset();
  diagCachePut(diagCacheKey("FC05", "original", 0),
               { available: false, state: "absent" }, false);
  diagCachePut(diagCacheKey("FC05", "derived", 0),
               { available: false, state: "refused", reason: "x" }, true);
  fcLine("FC05", !fcHas("FC05", "original", 0) && !fcHas("FC05", "derived", 0),
         "explicitly unavailable not retained in either class");

  /* ---- FC06 contradictory availability beside a refusal marker ----------- */
  fcReset();
  diagCachePut(diagCacheKey("FC06", "original", 0),
               { available: true, state: "refused", job_id: "FC06" }, false);
  fcLine("FC06", !fcHas("FC06", "original", 0),
         "contradictory available+refused not retained");

  /* ---- FC07 valid original projection ------------------------------------ */
  fcReset();
  diagCachePut(diagCacheKey("FC07", "original", 0), VALID_ORIGINAL, false);
  fcLine("FC07", fcHas("FC07", "original", 0) &&
                 diagCacheGet(diagCacheKey("FC07", "original", 0)) ===
                   VALID_ORIGINAL,
         "valid original projection retained and served");

  /* ---- FC08 valid bound interpretation ----------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC08", "derived", 0), VALID_BOUND, true);
  fcLine("FC08", fcHas("FC08", "derived", 0),
         "valid bound interpretation retained");

  /* ---- FC09 unbound or invalid interpretation ---------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC09a", "derived", 0),
               { available: true, state: "refused" }, true);
  diagCachePut(diagCacheKey("FC09b", "derived", 0),
               { available: true, state: "bound" }, true);
  diagCachePut(diagCacheKey("FC09c", "derived", 0),
               { available: true, state: "bound",
                 binding: { source_receipt_sha256: "" } }, true);
  fcLine("FC09", !fcHas("FC09a", "derived", 0) &&
                 !fcHas("FC09b", "derived", 0) &&
                 !fcHas("FC09c", "derived", 0),
         "refused / unbound / nameless-digest interpretations not retained");

  /* ---- FC10 unsuccessful response followed by a valid response ----------- */
  fcReset();
  diagCachePut(diagCacheKey("FC10", "original", 0),
               { available: true, state: "absent" }, false);
  var poisoned = fcHas("FC10", "original", 0);
  diagCachePut(diagCacheKey("FC10", "original", 0), VALID_ORIGINAL, false);
  fcLine("FC10", poisoned === false &&
                 diagCacheGet(diagCacheKey("FC10", "original", 0)) ===
                   VALID_ORIGINAL,
         "failure did not poison the class; valid response served");

  /* ---- FC11 LRU recency without TTL renewal ------------------------------- */
  fcReset();
  var kA = diagCacheKey("FC11", "derived", 0);
  diagCachePut(kA, VALID_BOUND, true);
  var insertedAt = diagCache[kA].at;
  fcClock += (diagDerivedTtlMs - 1);
  var hit = diagCacheGet(kA);
  var recencyMoved = diagCacheOrder[diagCacheOrder.length - 1] === kA;
  var stampKept = diagCache[kA].at === insertedAt;
  /* After the TTL elapses from the ORIGINAL insertion the entry must expire even
     though it was reused: a hit must not renew freshness. */
  fcClock += 2;
  var expired = diagCacheGet(kA) === null;
  fcLine("FC11", hit === VALID_BOUND && recencyMoved && stampKept && expired,
         "hit=" + (hit === VALID_BOUND) + " recency-updated=" + recencyMoved +
         " timestamp-renewed=" + (!stampKept) + " expired-after-ttl=" + expired);

  /* ---- FC12 rejected replacement and index conservation ------------------ */
  fcReset();
  for (var i = 0; i < diagCacheLimit; i += 1) {
    diagCachePut(diagCacheKey("FC12-" + i, "original", 0), VALID_ORIGINAL, false);
  }
  var full = fcSize();
  /* At exactly the limit nothing is evicted: the oldest entry must still be
     present. `oldestPresent` is therefore true here. */
  var oldestPresent = fcHas("FC12-0", "original", 0);
  /* A rejected replacement for an absent key must not create an entry, and must
     not leave a recency index behind for a key that is not cached. */
  diagCachePut(diagCacheKey("FC12-bad", "original", 0),
               { available: false }, false);
  var afterBadPut = fcSize();
  var badIndexed = diagCacheOrder.indexOf(
    diagCacheKey("FC12-bad", "original", 0)) >= 0;
  var indexesConserved = fcOrderSize() === fcSize() && !badIndexed;
  fcLine("FC12", full === diagCacheLimit && oldestPresent === true &&
                 afterBadPut === diagCacheLimit && indexesConserved,
         "at-limit=" + full + " lru-evicted=" + (!oldestPresent) +
         " after-rejected-put=" + afterBadPut +
         " indexes-conserved=" + indexesConserved);

  var failed = fcOut.filter(function (line) {
    return line.indexOf("FAIL") === 0;
  });
  fcOut.forEach(function (line) { print(line); });
  print("RESULT: " + (failed.length === 0
    ? "GREEN - all F13 checks passed"
    : failed.length + " F13 check(s) failed"));
  return failed.length === 0 ? 0 : 1;
}

quit(run());

