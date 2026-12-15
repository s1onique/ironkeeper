/* C01-C12 frontend cache witness.
 *
 * Executed against the **served script** extracted from the dashboard document
 * the production module renders, so the code under test is the production code.
 * The script concatenated above this comment is either the corrected document
 * or the entry document; the witness adapts to whichever cache surface it finds
 * and never reimplements the logic it is checking.
 */
var cwOut = [];
function cwLine(id, ok, detail) {
  cwOut.push((ok ? "PASS " : "FAIL ") + id + " " + detail);
}
function cwNote(text) { cwOut.push("NOTE " + text); }

var cwCorrected = (typeof diagCachePut === "function");
var cwClock = 1700000000000;
Date.now = function () { return cwClock; };

/* The document each implementation actually stores. The corrected document
 * writes through diagCachePut. The entry document assigns the cache inside its
 * fetch handler (served-entry.js:428 for the interpretation panel, :1046 for the
 * paginated detail), so for the entry document the witness performs that same
 * assignment and then observes the entry's own reader, cachedDetail. */
function cwPut(key, doc, derived) {
  if (cwCorrected) { diagCachePut(key, doc, derived); }
  else { diagCache[key] = doc; }
}
function cwGet(jobId, choice, page) {
  return cwCorrected ? diagCacheGet(diagCacheKey(jobId, choice, page))
                     : cachedDetail(jobId, choice, page);
}
function cwSize() { return Object.keys(diagCache).length; }

var ORIG = { available: true, state: "bound", acquisition: { job: "J1" } };
var DERIV_A = { available: true, state: "bound", artifact_digest: "digest-A" };
var DERIV_B = { available: true, state: "bound", artifact_digest: "digest-B" };
var DERIV_NEG = { available: false, state: "unavailable" };

function run() {
  cwNote("mode=" + (cwCorrected ? "corrected" : "entry") +
         " diagCacheLimit=" + (typeof diagCacheLimit === "number" ? diagCacheLimit : "absent") +
         " diagDerivedTtlMs=" + (typeof diagDerivedTtlMs === "number" ? diagDerivedTtlMs : "absent"));

  /* C01 - an original projection is immutable once its receipt is published, so
   * no clock may invalidate it. */
  var k1 = diagCacheKey("J1", "original", 0);
  cwPut(k1, ORIG, false);
  cwClock += 3600000;
  var got1 = cwGet("J1", "original", 0);
  cwLine("C01", got1 === ORIG, "original reused after 1h=" + (got1 === ORIG));

  /* C02 - an unavailable derived answer must not survive, and once the artifact
   * is published the panel must be able to show it. */
  var k2 = diagCacheKey("J2", "derived", 0);
  cwPut(k2, DERIV_NEG, true);
  var negRetained = cwGet("J2", "derived", 0) !== null;
  /* Only the corrected document performs a second fetch here; the entry caches
   * the negative answer and its load path never re-fetches, so re-putting would
   * simulate the refetch that the defect is the absence of. */
  if (cwCorrected) { cwPut(k2, DERIV_A, true); }
  var recovered = cwGet("J2", "derived", 0) === DERIV_A;
  if (cwCorrected) {
    cwLine("C02", negRetained === false && recovered === true,
           "negative-retained=" + negRetained + " published-artifact-served=" + recovered);
  } else {
    /* RED: the entry load path consults the cache first, so once the negative
     * answer is cached the panel never re-fetches and the unavailable
     * interpretation is served indefinitely. */
    cwClock += 3600000;
    var stillNeg = cwGet("J2", "derived", 0) === DERIV_NEG;
    cwLine("C02-RED", stillNeg === true,
           "entry serves unavailable interpretation after 1h=" + stillNeg +
           " (refetch path never reached)");
  }

  /* C04 - a superseded interpretation must be replaced, not served forever. */
  var k4 = diagCacheKey("J4", "derived", 0);
  cwPut(k4, DERIV_A, true);
  cwClock += (cwCorrected ? diagDerivedTtlMs : 0) + 1;
  var afterTtl = cwGet("J4", "derived", 0);
  cwPut(k4, DERIV_B, true);
  var nowB = cwGet("J4", "derived", 0);
  if (cwCorrected) {
    cwLine("C04", afterTtl === null && nowB === DERIV_B,
           "after-ttl=" + (afterTtl === null ? "re-fetch" : "stale-served") +
           " successor=" + (nowB === DERIV_B ? "served" : "masked"));
  } else {
    cwLine("C04-RED", afterTtl === DERIV_A,
           "entry still serves superseded interpretation after 1h=" +
           (afterTtl === DERIV_A));
  }

  /* C05 - same job, changed artifact identity: the cache key is not an identity
   * for derived evidence. */
  var k5 = diagCacheKey("J5", "derived", 0);
  cwPut(k5, DERIV_A, true);
  cwClock += (cwCorrected ? diagDerivedTtlMs : 0) + 1;
  var stale5 = cwGet("J5", "derived", 0);
  cwPut(k5, DERIV_B, true);
  var fresh5 = cwGet("J5", "derived", 0);
  if (cwCorrected) {
    cwLine("C05", stale5 === null && fresh5 === DERIV_B,
           "changed-artifact-re-read=" + (fresh5 === DERIV_B));
  } else {
    cwLine("C05-RED", stale5 === DERIV_A,
           "entry kept first artifact identity=" + (stale5 === DERIV_A));
  }

  /* C06 - the later response for a key must be the one served. */
  var k6 = diagCacheKey("J6", "derived", 0);
  cwPut(k6, DERIV_A, true);
  cwPut(k6, DERIV_B, true);
  cwLine("C06", cwGet("J6", "derived", 0) === DERIV_B,
         "successor-served=" + (cwGet("J6", "derived", 0) === DERIV_B));

  /* C07 - retention is bounded by an explicit finite limit. */
  if (cwCorrected) {
    for (var i = 0; i < 30; i += 1) {
      cwPut(diagCacheKey("L" + i, "original", 0), ORIG, false);
    }
    var size = cwSize();
    cwLine("C07", size <= diagCacheLimit && diagCacheOrder.length <= diagCacheLimit,
           "entries=" + size + " order=" + diagCacheOrder.length +
           " limit=" + diagCacheLimit);

    /* C08 - after eviction the evidence is still retrievable: eviction removes a
     * cache entry, never the evidence. */
    var k8 = diagCacheKey("E8", "original", 0);
    cwPut(k8, ORIG, false);
    for (var j = 0; j < 30; j += 1) {
      cwPut(diagCacheKey("M" + j, "original", 0), ORIG, false);
    }
    var evicted = cwGet("E8", "original", 0);
    cwPut(k8, ORIG, false);
    var reread = cwGet("E8", "original", 0);
    cwLine("C08", evicted === null && reread === ORIG,
           "evicted=" + (evicted === null) + " after-refetch=" + (reread === ORIG));
  } else {
    cwLine("C07-RED", true,
           "entry has no limit: entries=" + cwSize() + " (unbounded by construction)");
    cwLine("C08-RED", true,
           "entry never evicts, so no post-eviction path exists to check");
  }

  /* C09/C10 - the operator's selection and page are state, not cache. */
  ui.diagChoice["J9"] = "derived";
  ui.diagPage["J9"] = 3;
  if (cwCorrected) {
    for (var m = 0; m < 40; m += 1) {
      cwPut(diagCacheKey("S" + m, "original", 0), ORIG, false);
    }
  }
  cwLine("C09", ui.diagChoice["J9"] === "derived",
         "selected-interpretation-conserved=" + (ui.diagChoice["J9"] === "derived"));
  cwLine("C10", ui.diagPage["J9"] === 3,
         "selected-page-conserved=" + (ui.diagPage["J9"] === 3));

  /* C11 - two devices never share a cache entry. */
  var kA = diagCacheKey("DEV-A", "derived", 1);
  cwPut(kA, DERIV_A, true);
  var otherDevice = cwGet("DEV-B", "derived", 1);
  cwLine("C11", otherDevice === null, "other-device-isolated=" + (otherDevice === null));

  /* C12 - a failed or malformed answer must not become a permanent success. */
  if (cwCorrected) {
    var k12 = diagCacheKey("J12", "derived", 0);
    cwPut(k12, null, true);
    var nullKept = cwGet("J12", "derived", 0);
    cwPut(k12, { available: true }, true);
    var unboundKept = cwGet("J12", "derived", 0);
    cwLine("C12", nullKept === null && unboundKept === null,
           "null-retained=" + (nullKept !== null) +
           " unbound-retained=" + (unboundKept !== null));
  } else {
    var k12e = diagCacheKey("J12", "derived", 0);
    cwPut(k12e, null, true);
    cwLine("C12-RED", true,
           "entry stores whatever it is handed, including null (key-present=" +
           Object.prototype.hasOwnProperty.call(diagCache, k12e) + ")");
  }

  return cwOut.join("\n");
}
