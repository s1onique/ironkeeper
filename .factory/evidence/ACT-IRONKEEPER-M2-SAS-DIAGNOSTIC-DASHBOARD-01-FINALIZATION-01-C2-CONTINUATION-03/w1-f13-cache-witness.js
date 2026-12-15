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

/* The two positive contracts the production responses actually carry.
 *
 * Each helper names the job its document belongs to, because F18 binds
 * admission to the request: a projection that does not identify the requested
 * job is not this request's evidence, however well formed it is.
 *
 * The digest is a **shape**, not a verified identity. The frontend holds no
 * copy of the receipt bytes and cannot check a digest against them, so this
 * witness never claims it does; it requires the one shape the server
 * publishes - sixty-four lowercase hex characters. The predecessor accepted
 * `"aa11"` here, which is a nonempty string and not a digest. */
var DIGEST_A = "a2".repeat(32);
var DIGEST_B = "b7".repeat(32);
function VALID_ORIGINAL(jobId) {
  return { available: true, job_id: jobId, provenance: {}, acquisition: {},
           events: {}, distributions: {} };
}
function VALID_BOUND(jobId, digest) {
  return { available: true, state: "bound",
           binding: { job_id: jobId,
                      source_receipt_sha256:
                        digest === undefined ? DIGEST_A : digest } };
}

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
  var fc07 = VALID_ORIGINAL("FC07");
  diagCachePut(diagCacheKey("FC07", "original", 0), fc07, false, "FC07");
  fcLine("FC07", fcHas("FC07", "original", 0) &&
                 diagCacheGet(diagCacheKey("FC07", "original", 0)) === fc07,
         "valid original projection retained and served");

  /* ---- FC08 valid bound interpretation ----------------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC08", "derived", 0), VALID_BOUND("FC08"),
               true, "FC08");
  fcLine("FC08", fcHas("FC08", "derived", 0),
         "valid bound interpretation retained");

  /* ---- FC09 unbound or invalid interpretation ---------------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC09a", "derived", 0),
               { available: true, state: "refused" }, true, "FC09a");
  diagCachePut(diagCacheKey("FC09b", "derived", 0),
               { available: true, state: "bound" }, true, "FC09b");
  diagCachePut(diagCacheKey("FC09c", "derived", 0),
               { available: true, state: "bound",
                 binding: { job_id: "FC09c", source_receipt_sha256: "" } },
               true, "FC09c");
  fcLine("FC09", !fcHas("FC09a", "derived", 0) &&
                 !fcHas("FC09b", "derived", 0) &&
                 !fcHas("FC09c", "derived", 0),
         "refused / unbound / nameless-digest interpretations not retained");

  /* ---- FC10 unsuccessful response followed by a valid response ----------- */
  fcReset();
  diagCachePut(diagCacheKey("FC10", "original", 0),
               { available: true, state: "absent" }, false, "FC10");
  var poisoned = fcHas("FC10", "original", 0);
  var fc10 = VALID_ORIGINAL("FC10");
  diagCachePut(diagCacheKey("FC10", "original", 0), fc10, false, "FC10");
  fcLine("FC10", poisoned === false &&
                 diagCacheGet(diagCacheKey("FC10", "original", 0)) === fc10,
         "failure did not poison the class; valid response served");

  /* ---- FC11 LRU recency without TTL renewal ------------------------------- */
  fcReset();
  var kA = diagCacheKey("FC11", "derived", 0);
  var fc11 = VALID_BOUND("FC11");
  diagCachePut(kA, fc11, true, "FC11");
  var insertedAt = diagCache[kA].at;
  fcClock += (diagDerivedTtlMs - 1);
  var hit = diagCacheGet(kA);
  var recencyMoved = diagCacheOrder[diagCacheOrder.length - 1] === kA;
  var stampKept = diagCache[kA].at === insertedAt;
  /* After the TTL elapses from the ORIGINAL insertion the entry must expire even
     though it was reused: a hit must not renew freshness. */
  fcClock += 2;
  var expired = diagCacheGet(kA) === null;
  fcLine("FC11", hit === fc11 && recencyMoved && stampKept && expired,
         "hit=" + (hit === fc11) + " recency-updated=" + recencyMoved +
         " timestamp-renewed=" + (!stampKept) + " expired-after-ttl=" + expired);

  /* ---- FC12 rejected replacement and index conservation ------------------ */
  fcReset();
  for (var i = 0; i < diagCacheLimit; i += 1) {
    diagCachePut(diagCacheKey("FC12-" + i, "original", 0),
                 VALID_ORIGINAL("FC12-" + i), false, "FC12-" + i);
  }
  var full = fcSize();
  /* At exactly the limit nothing is evicted: the oldest entry must still be
     present. `oldestPresent` is therefore true here. */
  var oldestPresent = fcHas("FC12-0", "original", 0);
  /* A rejected replacement for an absent key must not create an entry, and must
     not leave a recency index behind for a key that is not cached. */
  diagCachePut(diagCacheKey("FC12-bad", "original", 0),
               { available: false }, false, "FC12-bad");
  var afterBadPut = fcSize();
  var badIndexed = diagCacheOrder.indexOf(
    diagCacheKey("FC12-bad", "original", 0)) >= 0;
  var indexesConserved = fcOrderSize() === fcSize() && !badIndexed;
  fcLine("FC12", full === diagCacheLimit && oldestPresent === true &&
                 afterBadPut === diagCacheLimit && indexesConserved,
         "at-limit=" + full + " lru-evicted=" + (!oldestPresent) +
         " after-rejected-put=" + afterBadPut +
         " indexes-conserved=" + indexesConserved);

  /* ---- FC13 a bound interpretation for a DIFFERENT job -------------------- */
  /* The document is perfectly formed and its digest has the published shape,
     but it belongs to another operation. Under the predecessor contract it was
     retained under this request's key, so a later lookup served another job's
     interpretation as this job's evidence. */
  fcReset();
  diagCachePut(diagCacheKey("FC13", "derived", 0), VALID_BOUND("OTHER-JOB"),
               true, "FC13");
  fcLine("FC13", !fcHas("FC13", "derived", 0),
         "a bound interpretation of another job is not retained for this one");

  /* ---- FC14 a digest that is not a SHA-256 identity ---------------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC14", "derived", 0),
               VALID_BOUND("FC14", "aa11"), true, "FC14");
  diagCachePut(diagCacheKey("FC14b", "derived", 0),
               VALID_BOUND("FC14b", "A2".repeat(32)), true, "FC14b");
  fcLine("FC14", !fcHas("FC14", "derived", 0) &&
                 !fcHas("FC14b", "derived", 0),
         "a nonempty digest and an upper-case digest are not identities");

  /* ---- FC15 an original projection identifying another job --------------- */
  fcReset();
  diagCachePut(diagCacheKey("FC15", "original", 0),
               VALID_ORIGINAL("OTHER-JOB"), false, "FC15");
  fcLine("FC15", !fcHas("FC15", "original", 0),
         "an original projection of another job is not retained for this one");

  /* ---- FC16 the converse: the right shape for the right job ------------- */
  /* Without this the refusals above would be indistinguishable from a cache
     that retains nothing at all. */
  fcReset();
  diagCachePut(diagCacheKey("FC16", "derived", 0),
               VALID_BOUND("FC16", DIGEST_B), true, "FC16");
  fcLine("FC16", fcHas("FC16", "derived", 0),
         "a correctly bound interpretation for the requested job is retained");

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
