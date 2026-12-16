## The embedded Ironkeeper dashboard.
##
## The page is served by the service itself: no build pipeline, no bundler,
## no CDN, no separate frontend deployment. Every device string is written
## into the document with `textContent`, never with `innerHTML`, so a serial
## number or a model name cannot inject markup into the browser.
##
## The page is **read-only**. Starting and cancelling an operation are
## Unix-socket methods; the dashboard observes and never decides.
##
## The transport badge is coloured by transport and by nothing else. The
## colour is a classification aid: it says which protocol attached the
## device, and it deliberately says nothing about the device's health, its
## ownership, its eligibility or the state of an operation on it.

import std/strutils

import ironkeeper/service/dashboardstyle
import ironkeeper/service/state

type
  TransportBadge = tuple[transport, className, token: string]
    ## The badge class and the design token of one transport.

const TransportBadges: array[3, TransportBadge] = [
    ("nvme", "t-nvme", "--transport-nvme"),
    ("sata", "t-sata", "--transport-sata"),
    ("sas", "t-sas", "--transport-sas")]
  ## The known transports.
  ##
  ## This table is the single source of the mapping. The badge table the
  ## document carries is generated from it at compile time, so the
  ## derivation the test exercises and the derivation the browser runs are
  ## the same derivation, not two approximations of one rule.

const TransportBadgeUnknown: TransportBadge =
  ("unknown", "t-unknown", "--transport-unknown")
  ## The neutral badge of an unknown or unavailable transport.
  ##
  ## It is the fallback, not a fourth known transport: a device whose
  ## transport the service did not establish is shown as unattributed
  ## rather than tinted with a colour that would imply a classification the
  ## service did not make.

proc transportBadgeClass*(transport: string): string =
  ## The badge class of a normalized transport name.
  ##
  ## The service publishes `transportName` values, which are already
  ## lowercase; the comparison is case-insensitive so that this derivation
  ## agrees with the document, which lowercases the published value before
  ## it looks it up. A name the table does not carry - `scsi`, `unknown` or
  ## the empty string - gets the neutral class.
  let key = transport.toLowerAscii()
  for badge in TransportBadges:
    if badge.transport == key:
      return badge.className
  TransportBadgeUnknown.className

func transportBadgeTable(): string =
  ## The badge table as the JavaScript object literal the document carries.
  ##
  ## The empty key is the fallback: the script looks the transport up in
  ## this table and falls back to the empty key, so an absent or
  ## unattributed transport cannot reach a transport colour. The script
  ## reads only the table's own keys, so an inherited property such as
  ## `constructor` or `__proto__` cannot stand in for a transport.
  result = "{\"\":" & '"' & TransportBadgeUnknown.className & '"'
  for badge in TransportBadges:
    result.add(",\"" & badge.transport & "\":\"" & badge.className & "\"")
  result.add("}")

const DashboardTemplate = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ironkeeper</title>
<style>{{STYLESHEET}}</style></head><body>
<header class="site">
<div class="brand"><span class="mark">IRONKEEPER</span><span class="sub">storage management</span></div>
<span class="pill" id="status-pill">connecting</span>
<span class="pill" id="inventory-pill">inventory</span>
<span class="pill" id="jobs-pill">jobs</span>
<span class="pill mono" id="source-pill" title="the commit embedded in the running executable">source &ndash;</span>
<span class="pill mono" id="candidate-pill" title="the instance this page was served by, as the service reported it">instance &ndash;</span>
<div class="hstats">
<span class="hstat"><b id="hdr-devices">&ndash;</b>devices</span>
<span class="hstat"><b id="hdr-active">&ndash;</b>active</span>
<span class="hstat"><b id="stamp">-</b>observed</span>
</div>
</header>
<main>
<h2>Fleet</h2>
<div class="fleet" id="fleet"></div>
<div class="note" id="inventory-note"></div>
<h2>Active operations</h2>
<div class="note" id="operations-note"></div>
<div id="active-jobs"></div>
<h2>Needs attention</h2>
<div class="note" id="attention-note"></div>
<div class="band" id="attention-band"></div>
<div class="shell" id="shell">
<div>
<h2>Detected media</h2>
<div class="note" id="devices-count"></div>
<div class="controls" id="filters">
<span class="group"><span class="label">transport</span>
<button class="chip" type="button" data-filter="transport" data-value="all" aria-pressed="true">all</button>
<button class="chip" type="button" data-filter="transport" data-value="sas" aria-pressed="false">SAS</button>
<button class="chip" type="button" data-filter="transport" data-value="sata" aria-pressed="false">SATA</button>
<button class="chip" type="button" data-filter="transport" data-value="nvme" aria-pressed="false">NVMe</button>
<button class="chip" type="button" data-filter="transport" data-value="other" aria-pressed="false">other</button></span>
<span class="group"><span class="label">evidence</span>
<button class="chip" type="button" data-filter="evidence" data-value="all" aria-pressed="true">all</button>
<button class="chip" type="button" data-filter="evidence" data-value="attention" aria-pressed="false">needs attention</button>
<button class="chip" type="button" data-filter="evidence" data-value="assessed" aria-pressed="false">assessed</button>
<button class="chip" type="button" data-filter="evidence" data-value="unassessed" aria-pressed="false">unassessed</button></span>
<span class="group"><span class="label">sort</span>
<button class="chip" type="button" data-sort="priority" aria-pressed="true">attention first</button>
<button class="chip" type="button" data-sort="name" aria-pressed="false">device name</button></span>
<span class="group"><span class="label">view</span>
<button class="chip" type="button" data-view="grid" aria-pressed="true">grid</button>
<button class="chip" type="button" data-view="list" aria-pressed="false">list</button></span>
</div>
<div class="grid" id="devices"></div>
<div class="listwrap hidden" id="devices-list"></div>
</div>
<div id="detail" class="detail hidden" role="region" aria-label="device detail"></div>
</div>
<h2>Recently completed</h2>
<div class="note" id="recent-note"></div>
<div id="recent-jobs"></div>
<h2>Historical operations</h2>
<details id="history">
<summary id="history-summary">historical operations</summary>
<div id="history-jobs"></div>
</details>
</main>
<script>
"use strict";
function el(tag,cls,text){var n=document.createElement(tag);
 if(cls){n.className=cls}
 if(text!==undefined&&text!==null){n.textContent=text}return n}
function known(v){return v!==undefined&&v!==null&&String(v).length>0}
function value(parent,label,v,reason){var row=el("div","row");
 row.appendChild(el("span",null,label));
 if(known(v)){row.appendChild(el("b",null,String(v)))}
 else{row.appendChild(el("b","unavailable","unavailable"))}
 parent.appendChild(row);
 /* An unavailable observation states the reason the service published for
    it. A measured value - including a measured zero - is a value and is
    shown as one; absence is never rendered as a zero. */
 if(!known(v)&&known(reason)){parent.appendChild(el("div","note",reason))}}
function bytes(n){n=Number(n);if(!isFinite(n)||n<=0){return ""}
 var u=["B","KiB","MiB","GiB","TiB"],i=0;
 while(n>=1024&&i<u.length-1){n=n/1024;i++}
 return (Math.round(n*10)/10)+" "+u[i]}
function exactBytesText(value){
 /* The exact decimal string is the established value, so it is shown as
    itself. A unit-scaled figure is offered *beside* it and never in place of
    it: the scaled figure is a presentation rounding, not the measurement. */
 if(!known(value)){return null}
 var text=String(value),approx=bytes(text);
 return approx?text+" ("+approx+")":text}
function pct(bp){bp=Number(bp);if(!isFinite(bp)){return "unavailable"}
 return (Math.floor(bp/100)+"."+String(bp%100).padStart(2,"0"))+"%"}
function deviceClass(d){
 /* An operation on the disk is a state of the operation, not a verdict
    about the medium; the highlight says only that the disk is busy. */
 if(known(d.job_id)){return "disk running operating"}
 if(d.usage&&d.usage.state==="mounted"){return "disk member"}
 if(d.eligibility&&d.eligibility.state==="refused"){return "disk refused"}
 if(d.usage&&d.usage.state==="not_observed"){return "disk unknown"}
 if(d.usage&&d.usage.state==="no_mount_observed"){return "disk candidate"}
 return "disk unknown"}
var transportBadgeClasses={{TRANSPORT_BADGE_CLASSES}};
var surfaceOperationNames={{SURFACE_OPERATION_NAMES}};
function transportBadge(protocol){var key=String(protocol||"").toLowerCase();
 /* Only an own key of the table names a transport: `constructor`,
    `__proto__` and every other inherited property resolve to a built-in,
    and reading one would dress an unrecognized transport as a classified
    one. */
 if(!Object.prototype.hasOwnProperty.call(transportBadgeClasses,key)){key=""}
 return "pill "+transportBadgeClasses[key]}
var lastJobs=[],lastDevices=[],lastFleet={},lastInventoryComplete=false,
 lastInventoryFindings=[];
/* ---- immutable diagnostic detail, fetched once ----------------------------
   A diagnostic report and its bound interpretation are immutable once their
   receipt is published, so a periodic refresh rebuilds the panel from this
   cache instead of re-fetching the same document every three seconds. The
   cache is keyed by job, page and interpretation choice, and it never serves a
   document for a different key. */
var diagCache={},diagCacheOrder=[],diagCacheLimit=24,diagDerivedTtlMs=4000;
function diagCacheKey(jobId,choice,page){
 return String(jobId)+"|"+String(choice)+"|"+String(page)}
function diagCacheForget(key){
 if(Object.prototype.hasOwnProperty.call(diagCache,key)){delete diagCache[key]}
 var at=diagCacheOrder.indexOf(key);
 if(at>=0){diagCacheOrder.splice(at,1)}}
function diagCacheGet(key){
 var entry=diagCache[key];
 if(!entry){return null}
 /* An original projection is immutable once its receipt is published, so it is
    reused without a clock. A derived interpretation is supersedable, so it is
    reused only inside the freshness contract and re-fetched after it: a
    corrected interpretation must be able to replace the one on screen. */
 if(entry.derived&&(Date.now()-entry.at)>diagDerivedTtlMs){
  diagCacheForget(key);return null}
 /* A successful lookup is a *use*. It moves the key to the most-recently-used end
    of the eviction order, so eviction removes the least-recently-used entry rather
    than merely the oldest insertion. The freshness stamp is deliberately NOT
    touched: a reuse must not extend how long a supersedable interpretation stays
    valid, or repeated views would keep a stale interpretation alive for ever. */
 var used=diagCacheOrder.indexOf(key);
 if(used>=0){diagCacheOrder.splice(used,1);diagCacheOrder.push(key)}
 return entry.doc}
function diagDigestShape(value){
 /* A SHA-256 identity has exactly one shape: sixty-four lowercase hexadecimal
    characters. A nonempty string is not a digest, so "aa11" does not name a
    receipt. This is a **shape** test and nothing more: the frontend holds no
    copy of the receipt bytes, so it does not and must not claim to have
    verified the digest cryptographically. The server remains the authority for
    that binding; what the frontend must establish is that the response it
    retains is the response for the job it asked about. */
 return typeof value==="string"&&/^[0-9a-f]{64}$/.test(value)}
function diagCacheAdmissible(doc,derived,jobId){
 /* F13: an entry is admitted only when the response POSITIVELY establishes
    itself. A missing member is not a positive statement. A null response, an
    empty object, a document that merely omits an explicit negative marker, or a
    document whose success and refusal members contradict each other all describe
    this attempt rather than the evidence, so none of them is retained. Caching
    one would make a single failed fetch permanent, because an original
    projection is never expired. */
 if(!doc||typeof doc!=="object"){return false}
 /* The positive contract of an original projection is that the service states
    it is available. Absence of the member is not availability. */
 if(doc.available!==true){return false}
 /* F18: admission is bound to the **request**. A document that does not name
    the job that was asked for is not this request's evidence, whatever else it
    asserts, so it is never retained under this request's key. */
 var requested=(jobId===undefined||jobId===null)?"":String(jobId);
 if(requested.length===0){return false}
 if(derived){
  /* A derived interpretation is additionally cacheable only when it is BOUND,
     names the requested job, and names a receipt digest of the published
     shape: that is the positive binding contract the presentation relies on. */
  if(doc.state!=="bound"){return false}
  if(!doc.binding||typeof doc.binding!=="object"){return false}
  if(String(doc.binding.job_id===undefined?"":doc.binding.job_id)!==requested){
   return false}
  if(!diagDigestShape(doc.binding.source_receipt_sha256)){return false}}
 else{
  /* A contradictory document - one that states availability beside a refusal,
     a malformed marker or an absence marker - has not established that it
     describes the evidence. */
  if(doc.state==="refused"||doc.state==="malformed"||doc.state==="absent"||
     doc.state==="too_large"||doc.state==="unobservable"){return false}
  if(String(doc.job_id===undefined?"":doc.job_id)!==requested){return false}}
 return true}
function diagCachePut(key,doc,derived,jobId){
 /* A refused, absent, malformed or unbound answer describes this attempt, not
    the evidence, so it is presented but never retained: caching it would make
    one failed fetch permanent. The guard applies to BOTH cache classes. An
    original projection has no expiry, so a transient negative answer retained as
    an original would never be displaced by the answer that arrives once the
    evidence exists - the negative would become permanent. An original is
    therefore cacheable only when it positively states its availability AND
    identifies the requested job, and a derived interpretation additionally has
    to be a positively bound one for that same job. */
 if(!diagCacheAdmissible(doc,derived,jobId)){diagCacheForget(key);return}
 diagCache[key]={doc:doc,derived:!!derived,at:Date.now()};
 var at=diagCacheOrder.indexOf(key);
 if(at>=0){diagCacheOrder.splice(at,1)}
 diagCacheOrder.push(key);
 while(diagCacheOrder.length>diagCacheLimit){
  diagCacheForget(diagCacheOrder[0])}}
function cachedDetail(jobId,choice,page){
 return diagCacheGet(diagCacheKey(jobId,choice,page))}
/* ---- the operator state, preserved across refreshes ----------------------
   A refresh replaces the documents, never the operator's view: the selected
   device, the transport filter, the evidence filter and the expanded detail
   sections survive because they live here and are re-applied on every render. */
var ui={transport:"all",evidence:"all",sort:"priority",view:"grid",selected:"",
 open:{},diagPage:{},diagChoice:{},detailGen:{},selectedSignature:"",tab:"overview",
 surfaceGen:0,opener:null};
/* ---- the immutable original receipt, read on demand ----------------------
   The compact projection carries the measurements a card renders. It does
   **not** carry every field of the receipt: `direct_io`, `bytes_requested`
   and the checkpoint publication are published by the receipt alone. A field
   the projection omits is therefore not a field the receipt lacks, and the
   Surface tab reads the original receipt through the existing bounded
   endpoint instead of asserting its absence.
   A published receipt is immutable, so each job is fetched once per session;
   the map is bounded like the diagnostic cache and admits an entry only when
   the response positively names the job it was requested for. */
var receiptCache={},receiptCacheOrder=[],receiptCacheLimit=8;
function canonicalDigits(text){
 /* Strip leading zeroes so a comparison compares magnitudes rather than
    spellings: "0010" and "10" name the same quantity. At least one digit always
    survives, so an established zero stays "0" and never becomes an empty string
    that a caller could misread as an absent value. No Number is involved, so a
    count past 2^53 keeps its exact digits. */
 return String(text).replace(/^0+(?=.)/,"")}
function exactDecimalGreater(a,b){
 /* Exact comparison of two non-negative decimal strings of any magnitude: the
    canonical digit strings decide by length first and then lexicographically, and
    no Number is involved. Used where two published counts have to be compared and
    both may exceed the safe integer range.
    The inputs are canonicalised BEFORE the length test, because a padded spelling
    states the same quantity: comparing raw lengths called "0010" greater than
    "10" and "000" greater than "0", which are equalities, not inequalities. */
 var x=canonicalDigits(a),y=canonicalDigits(b);
 if(x.length!==y.length){return x.length>y.length}
 return x>y}
function exactDecimalEqual(a,b){
 /* Equality by canonical magnitude, not by spelling: "0010" and "10" name the
    same quantity. Completion consistency compares quantities, so comparing the
    raw spellings called two equal magnitudes different and refused a receipt
    the decimal contract permits. The same canonicalisation the ordering path
    uses decides equality here, so the two paths cannot disagree. */
 return canonicalDigits(a)===canonicalDigits(b)}
function basisPointExpectation(readText,capacityText){
 /* The incumbent ratio, exactly as the producer computes it
    (`storage/attestation/surface.nim` `coverageOf`): floor(read * 10000 /
    capacity), clamped to 10000. Computed on the exact decimal magnitudes
    through BigInt, so a 64-bit byte count never passes through a Number and no
    floating-point comparison enters an authoritative byte-count check. A zero
    capacity establishes no ratio, so it returns null and is left to the range
    check rather than being invented here. */
 try{
  var read=BigInt(readText),capacity=BigInt(capacityText);
  if(capacity===BigInt(0)){return null}
  var scaled=read*BigInt(10000)/capacity;
  if(scaled>BigInt(10000)){scaled=BigInt(10000)}
  return scaled.toString()}
 catch(problem){return null}}
function surfaceOperationFamily(doc){
 /* Membership in the surface family is a closed-vocabulary question, and the
    vocabulary belongs to the server: `surfaceOperationNames` is substituted at
    compile time from `state.SurfaceOperationNames`. A receipt that names its
    operation must name one of those names. The previous rule refused exactly one
    known diagnostic name, which established that `sas_diagnostics` was refused
    and nothing at all about whether the document was a surface receipt. */
 var op=doc.operation;
 if(op!==undefined&&op!==null){
  /* The producer writes a name, so the contract defines this member as a
     string. A member of any other shape is not a family: an array coerces to
     the text of its single element and would be laundered into a valid name,
     so the shape is refused rather than stringified. */
  return typeof op==="string"&&surfaceOperationNames.indexOf(op)>=0}
 /* No operation member: the established historical compatibility rule. The
    conserved surface receipt of job-20261213T153619Z-0001 predates the member
    and publishes no `operation` at all, so absence cannot be read as refusal -
    but it cannot be read as membership either. Such a receipt is identified by
    the surface assessment it does publish: a terminal stage, a verdict and a
    coverage document. A diagnostic report publishes none of the three, so this
    is a positive identification rather than a permissive default. */
 return doc.stage==="TERMINAL"&&known(doc.verdict)&&
  !!doc.coverage&&typeof doc.coverage==="object"&&!Array.isArray(doc.coverage)}
function surfaceCoverageConsistent(doc){
 /* The coverage document the Surface tab renders must not contradict itself.
    Only a contradiction between two values the receipt itself publishes is
    refused: this states no media verdict and evaluates no medium, it declines to
    present self-contradictory evidence as established evidence. A member that is
    not an exact integer is left to the renderer, which already renders it as
    unavailable rather than as zero. */
 var coverage=(doc&&typeof doc==="object")?doc.coverage:null;
 if(!coverage||typeof coverage!=="object"){return true}
 /* A coverage document is an object. An array coerces to an object for
    `typeof`, but it carries no member a receipt publishes, so it establishes no
    coverage and is refused as a shape rather than read as one. */
 if(Array.isArray(coverage)){return false}
 var capacity=exactIntegerText(coverage.capacity_bytes);
 var read=exactIntegerText(coverage.bytes_read);
 var basis=exactIntegerText(coverage.coverage_basis_points);
 /* A published quantity that is not an exact non-negative integer is a
    malformed quantity, and a malformed quantity is a contradiction rather than
    an absence: reading it as absent let `"oops"` satisfy every check by
    skipping them. Presence is therefore validated first, and only a member that
    is genuinely absent is exempt from the checks below. */
 var quantities=[["capacity_bytes",capacity],["bytes_read",read],
  ["coverage_basis_points",basis],
  ["bytes_requested",exactIntegerText(coverage.bytes_requested)],
  ["transfers",exactIntegerText(coverage.transfers)]];
 for(var q=0;q<quantities.length;q+=1){
  var raw=coverage[quantities[q][0]];
  if(raw!==undefined&&raw!==null&&quantities[q][1]===""){return false}}
 if(coverage.complete!==undefined&&coverage.complete!==null&&
  typeof coverage.complete!=="boolean"){return false}
 /* The checks apply whatever the `complete` flag says: a contradictory pair of
    counts contradicts itself in a receipt that disclaims completion exactly as
    much as in one that claims it, so the flag is not a gate on them. */
 if(capacity!==""&&read!==""&&exactDecimalGreater(read,capacity)){return false}
 if(basis!==""&&exactDecimalGreater(basis,"10000")){return false}
 /* Basis points must agree with the exact covered-byte ratio the producer would
    have published for the same pair of counts. A receipt that states 9999 basis
    points for half the surface contradicts itself even when it disclaims
    completion. */
 if(capacity!==""&&read!==""&&basis!==""){
  var expected=basisPointExpectation(read,capacity);
  if(expected!==null&&!exactDecimalEqual(basis,expected)){return false}}
 /* A receipt that claims the whole surface must state the measurement that
    claim is made of. The flag is not evidence by itself: beside a capacity and
    no covered-byte count, beside a count of transfers only, or beside a null
    read, it has measured no coverage at all - and presence of *some* quantity is
    not presence of the one that establishes completion. Both published counts
    are therefore required, they must agree, and a zero capacity establishes no
    ratio to be complete over: 10000 basis points of nothing is vacuous, not
    full coverage. Agreement is decided by magnitude, so "0010" and "10"
    agree. */
 if(coverage.complete===true){
  if(capacity===""||read===""){return false}
  if(!exactDecimalEqual(read,capacity)){return false}
  if(exactDecimalEqual(capacity,"0")){return false}
  if(basis!==""&&!exactDecimalEqual(basis,"10000")){return false}}
 return true}
function surfaceEvidenceEstablished(doc){
 /* A surface receipt establishes surface evidence: it publishes the coverage it
    measured, and the verdict that reading supports. An identifier plus a family
    name establish only that the document is about this job and claims to be of
    this family. A document that publishes neither coverage nor a verdict has
    established no observation, so it is not admitted as surface evidence even
    when both its family and its identity are correct. */
 var coverage=(doc&&typeof doc==="object")?doc.coverage:null;
 /* A coverage document is a container, not an observation. Admission requires
    at least one quantity the receipt actually published and that survives the
    exact admission rule below. `{}` publishes nothing, `{complete:true}` states
    an intention without a measurement, and a verdict string is the reader's
    judgement of an observation rather than the observation itself - none of the
    three establishes surface evidence. The previous rule admitted any coverage
    object and any known verdict, which substituted the existence of a member for
    the semantic contract that member is supposed to satisfy. */
 if(!coverage||typeof coverage!=="object"||Array.isArray(coverage)){return false}
 var published=["capacity_bytes","bytes_read","bytes_requested",
  "coverage_basis_points","transfers"];
 for(var p=0;p<published.length;p+=1){
  if(exactIntegerText(coverage[published[p]]).length>0){return true}}
 return false}
function receiptNamesJob(doc,jobId){
 /* Admission requires two independent properties, and identity alone is not one
    of them:
    * **identity** - every authoritative job identifier the document carries must
      name the requested job. Matching one of two identifiers is not identity: a
      document naming this job *and* another one at once is contradictory, and
      admitting it would render another run's evidence against this device.
    * **family and semantic validity** - the document must be a surface receipt,
      judged by the server's closed operation vocabulary and, for the historical
      receipts that predate that member, by the surface assessment they publish;
      and the coverage it publishes must not contradict itself.
    Neither property is satisfied by absence: a document carrying no identifier
    names nothing, and a document carrying only an identifier establishes no
    surface evidence. */
 if(!doc||typeof doc!=="object"){return false}
 var requested=String(jobId);
 if(requested.length===0){return false}
 if(!surfaceOperationFamily(doc)){return false}
 if(!surfaceCoverageConsistent(doc)){return false}
 if(!surfaceEvidenceEstablished(doc)){return false}
 var ids=[doc.campaign_id,doc.service_job_id],named=0,matched=0;
 for(var i=0;i<ids.length;i+=1){
  if(ids[i]===undefined||ids[i]===null){continue}
  var text=String(ids[i]);if(text.length===0){continue}
  named+=1;if(text===requested){matched+=1}}
 return named>0&&matched===named}
function receiptCacheForget(key){
 if(Object.prototype.hasOwnProperty.call(receiptCache,key)){delete receiptCache[key]}
 var at=receiptCacheOrder.indexOf(key);
 if(at>=0){receiptCacheOrder.splice(at,1)}}
function receiptCacheGet(jobId){
 var key=String(jobId),entry=receiptCache[key];
 if(!entry){return null}
 return receiptNamesJob(entry,jobId)?entry:null}
function receiptCachePut(jobId,doc){
 /* A response that does not name the requested job is the answer to another
    request and is never retained under this job's key. */
 var key=String(jobId);
 if(!receiptNamesJob(doc,jobId)){receiptCacheForget(key);return}
 receiptCache[key]=doc;
 var at=receiptCacheOrder.indexOf(key);
 if(at>=0){receiptCacheOrder.splice(at,1)}
 receiptCacheOrder.push(key);
 while(receiptCacheOrder.length>receiptCacheLimit){
  receiptCacheForget(receiptCacheOrder[0])}}
function objectOf(parent,key){
 return (parent&&typeof parent==="object"&&parent[key]&&
  typeof parent[key]==="object")?parent[key]:{}}
function exactIntegerText(value){
 /* One admission rule for every exact non-negative integer this script
    publishes, shared by capacity arithmetic and by the receipt's byte counts so
    the two boundaries cannot disagree about what an exact observation is.
    Exactly two representations are exact:
    * **a Number** is exact only while it is a safe integer. A quantity past
      2^53 - 1 has already lost its low digits by the time this function is
      called - `JSON.parse("9007199254740993")` is already `9007199254740992` -
      so stringifying it would publish a corrupted figure with the authority of
      an exact one. The original precision is gone and cannot be reconstructed
      here, so the only honest answer is refusal.
    * **a decimal string** of digits is exact at any magnitude, so it is
      admitted as written and never routed through `Number()`. This is how a
      64-bit byte count survives: it travels as text.
    Absence is unavailable rather than zero, an established zero stays "0", and
    everything else - a fraction, a negative, a non-finite Number, an exponent,
    whitespace, a boolean, an array or a nested document - is not an integer
    observation and is refused rather than stringified. */
 if(value===undefined||value===null){return ""}
 if(typeof value==="number"){
  return Number.isSafeInteger(value)&&value>=0?String(value):""}
 if(typeof value!=="string"){return ""}
 return /^[0-9]+$/.test(value)?value:""}
function receiptExact(obj,key){
 /* An exact decimal string stays a string: a 64-bit byte count is past the
    range a JavaScript Number represents without loss, so it is never handed
    to `Number()` for display. The member is read from the object itself; a
    scalar is a value, not a nested document. The member is then admitted by the
    one exact-integer rule, so an unsafe Number or a non-numeric member is
    refused here instead of being formatted into an apparently exact figure. */
 if(!obj||typeof obj!=="object"){return null}
 var text=exactIntegerText(obj[key]);
 return text.length>0?text:null}
function directIoText(value){
 /* Three states and no collapse: `true` is direct I/O, `false` is an
    established *negative* (buffered), and an absent member is unavailable.
    Rendering both as "unavailable" would hide a real setting, and rendering
    `false` as unavailable would lose it entirely. */
 if(value===true){return "direct I/O"}
 if(value===false){return "buffered - direct I/O is disabled"}
 return null}
function readerErrorText(value){
 /* A count of zero is a value: it states that no reader error occurred. It is
    not the same fact as an absent count, which states that the count was never
    established. */
 if(value===undefined||value===null){return null}
 var text=String(value);
 return text.length>0?text:null}
function publicationDigestOf(doc){
 /* The member name is the producer's, not a convenient one: the worker writes
    `checkpoint_publication.publication_digest` and the incumbent checkpoint
    validation authority reads that same member. Reading a differently-named
    member here would render every real receipt as "no publication digest" and
    would state that durability is unestablished for a receipt that establishes
    it. No alias is introduced: a frontend that reads a name no producer writes
    is the defect, not a compatibility requirement. */
 var pub=objectOf(doc,"checkpoint_publication");
 if(!known(pub.publication_digest)){return ""}
 return String(pub.publication_digest)}
function pctText(bp){var n=Number(bp);
 if(!isFinite(n)){return ""}
 return (Math.floor(n/100)+"."+String(Math.abs(n%100)).padStart(2,"0"))+"%"}
function durationText(ms){var n=Number(ms);
 if(!isFinite(n)||n<0){return ""}
 var s=Math.floor(n/1000),h=Math.floor(s/3600);s=s%3600;
 var m=Math.floor(s/60);s=s%60;
 return (h>0?h+"h ":"")+m+"m "+s+"s"}
function verdictClass(v){if(v==="SURFACE_ATTESTED"){return "ok"}
 if(v==="INCOMPLETE"||v==="CONDITIONAL"){return "warn"}
 if(v==="REJECTED"||v==="REFUSED"||v==="CANCELLED"){return "bad"}
 return "dim"}
function transportOf(d){return String((d&&d.protocol)||"").toLowerCase()}
function establishedOf(collection){
 return !!(collection&&collection.latest_established&&
  known(collection.latest_established.job_id))}
function deviceHasEvidence(d){var e=(d&&d.evidence)||{};
 return establishedOf(e.surface)||establishedOf(e.diagnostic)}
function filteredDevices(){
 return lastDevices.filter(function(d){
  if(ui.transport!=="all"){
   var p=transportOf(d);
   if(ui.transport==="other"){if(p==="sas"||p==="sata"||p==="nvme"){return false}}
   else if(p!==ui.transport){return false}}
  if(ui.evidence==="attention"){return d.needs_attention===true}
  if(ui.evidence==="assessed"){return deviceHasEvidence(d)}
  if(ui.evidence==="unassessed"){return !deviceHasEvidence(d)}
  return true})}
function deviceOrderRank(d){
 /* The deterministic default order: an active operation, then a device that
    needs a decision, then a device carrying established historical evidence,
    then everything else. The rank reads the same decisions the attention
    counter and the filters read, so the three cannot disagree. */
 if(known(d.job_id)){return 0}
 if(d.needs_attention===true){return 1}
 if(deviceHasEvidence(d)){return 2}
 return 3}
function compareDeviceNames(a,b){
 var x=String((a&&a.kernel_name)||""),y=String((b&&b.kernel_name)||"");
 if(x<y){return -1}if(x>y){return 1}
 var kx=String((a&&a.key)||""),ky=String((b&&b.key)||"");
 if(kx<ky){return -1}if(kx>ky){return 1}
 return 0}
function orderedDevices(){
 var list=filteredDevices().slice();
 if(ui.sort==="name"){list.sort(compareDeviceNames);return list}
 list.sort(function(a,b){
  var ra=deviceOrderRank(a),rb=deviceOrderRank(b);
  if(ra!==rb){return ra-rb}
  return compareDeviceNames(a,b)});
 return list}
function visibleDevices(){return orderedDevices()}
function controlKey(b){
 if(b.hasAttribute("data-filter")){return b.getAttribute("data-filter")}
 if(b.hasAttribute("data-sort")){return "sort"}
 if(b.hasAttribute("data-view")){return "view"}
 return ""}
function controlValue(b){
 if(b.hasAttribute("data-filter")){return b.getAttribute("data-value")}
 if(b.hasAttribute("data-sort")){return b.getAttribute("data-sort")}
 if(b.hasAttribute("data-view")){return b.getAttribute("data-view")}
 return ""}
function syncFilters(){
 var buttons=document.getElementById("filters").querySelectorAll(".chip");
 Array.prototype.forEach.call(buttons,function(b){
  var k=controlKey(b);
  var on=k!==""&&ui[k]===controlValue(b);
  b.setAttribute("aria-pressed",on?"true":"false")})}
function bindFilters(){
 var buttons=document.getElementById("filters").querySelectorAll(".chip");
 Array.prototype.forEach.call(buttons,function(b){
  b.addEventListener("click",function(){
   var k=controlKey(b);
   if(k===""){return}
   ui[k]=controlValue(b);
   syncFilters();renderDevices()})});
 syncFilters()}
/* ---- exact capacity arithmetic ------------------------------------------
   A byte count is an integer that routinely exceeds 2^53 - a single 900 GB disk
   is already 9.0e11 and a fleet is larger - so capacity is never accumulated in
   a JavaScript Number. The total is kept as an exact decimal string and the
   displayed TiB figure is derived from that string by integer division, so no
   floating-point value stands between the published counts and the total. */
function exactCountText(value){
 /* The same exact-integer rule the receipt's byte counts use, so a capacity and
    a coverage figure cannot disagree about what an exact observation is. A
    fraction, a sign, an exponent, an empty string, an unsafe Number or a
    non-numeric value is not a byte count and never enters the sum. */
 return exactIntegerText(value)}
function exactAddText(a,b){
 if(!/^[0-9]+$/.test(a)||!/^[0-9]+$/.test(b)){return ""}
 var i=a.length-1,j=b.length-1,carry=0,out="";
 while(i>=0||j>=0||carry>0){
  var da=i>=0?Number(a.charAt(i)):0;
  var db=j>=0?Number(b.charAt(j)):0;
  var sum=da+db+carry;
  out=String(sum%10)+out;
  carry=sum>=10?1:0;
  i-=1;j-=1}
 return out.replace(/^0+(?=\d)/,"")}
function halveText(text){
 /* Schoolbook division by two with the remainder carried: exact, and
    independent of any floating-point representation. */
 var out="",carry=0;
 for(var i=0;i<text.length;i+=1){
  var current=carry*10+Number(text.charAt(i));
  out+=String(Math.floor(current/2));
  carry=current%2}
 return {quotient:out.replace(/^0+(?=\d)/,""),remainder:carry}}
function exactTiBHundredths(totalText){
 /* floor(total / 2^40 * 100), computed by halving the scaled decimal string
    forty times. Truncation is deliberate: the displayed figure never claims more
    capacity than the exact total contains. */
 var scaled=totalText+"00";
 for(var i=0;i<40;i+=1){scaled=halveText(scaled).quotient}
 return scaled}
function tibTextFromHundredths(hundredths){
 /* Pure string formatting of the exact hundredths: the rounded figure is never
    produced by converting the total to a Number. */
 var h=String(hundredths).replace(/^0+(?=\d)/,"");
 var whole=h.length>2?h.slice(0,h.length-2):"0";
 var fraction=h.length>2?h.slice(-2):("00"+h).slice(-2);
 if(whole.length>=2){fraction=fraction.charAt(0)}
 return whole+"."+fraction}
function renderFleet(fleet){
 lastFleet=fleet||{};
 var box=document.getElementById("fleet");box.textContent="";
 var t=(fleet&&fleet.transport)||{};
 /* Raw detected capacity is a presentation derivation over the same
    authoritative projection the cards read: the sum of the capacities the
    inventory published. A device whose capacity was not established is not
    silently counted as zero - it is excluded and the count of excluded
    devices is stated, so the figure never claims a completeness it lacks. */
 var rawTotal="0",withCapacity=0,withoutCapacity=0,invalidCapacity=0;
 lastDevices.forEach(function(d){
  var exact=exactCountText(d.capacity_bytes);
  if(exact===""){if(known(d.capacity_bytes)){invalidCapacity++}
   else{withoutCapacity++}
   return}
  if(exact==="0"){withoutCapacity++;return}
  var sum=exactAddText(rawTotal,exact);
  if(sum===""){invalidCapacity++;return}
  rawTotal=sum;withCapacity++});
 var capacityTitle="raw detected capacity over "+withCapacity+" of "+
  lastDevices.length+" devices, accumulated exactly ("+rawTotal+
  " bytes); binary TiB (1 TiB = 1024^4 bytes), truncated to the displayed "+
  "precision. This is not usable pool capacity."+
  (withoutCapacity>0?" "+withoutCapacity+" device(s) published no capacity.":"")+
  (invalidCapacity>0?" "+invalidCapacity+" device(s) published a capacity that "+
   "is not a non-negative integer and was excluded.":"");
 var rows=[
  ["","devices",fleet&&fleet.device_count],
  ["sas","SAS",t.sas],["sata","SATA",t.sata],["nvme","NVMe",t.nvme],
  ["","surface evidence",fleet&&fleet.surface_evidence],
  ["","diagnostic evidence",fleet&&fleet.diagnostic_evidence],
  ["","unassessed",fleet&&fleet.unassessed],
  ["attention","need attention",fleet&&fleet.attention],
  ["active","active operations",fleet&&fleet.active_operations]];
 rows.forEach(function(r){
  var s=el("div","metric"+(r[0]?" "+r[0]:""));
  s.appendChild(el("span","n",known(r[2])?String(r[2]):"\u2013"));
  s.appendChild(el("span","l",r[1]));box.appendChild(s)});
 if(withCapacity>0){
  var cap=el("div","metric");cap.setAttribute("title",capacityTitle);
  var n=el("span","n");
  n.appendChild(document.createTextNode(tibTextFromHundredths(
   exactTiBHundredths(rawTotal))));
  n.appendChild(el("span","u"," TiB"));
  cap.appendChild(n);
  /* The population is stated where the figure is read, not only in a tooltip: a
     total over part of the fleet must never look like a total over all of it. */
  cap.appendChild(el("span","l","raw capacity - observed for "+withCapacity+
   " of "+lastDevices.length+" devices"));
  box.appendChild(cap)}}
/* The operator-facing vocabulary of the evidence enums. Translation happens
   here, at the presentation boundary and nowhere else: the projection keeps
   publishing the internal value and the detail region keeps it readable. */
var enumLabels={"not_observed":"Not observed","not_evaluated":"Not evaluated",
 "not_established":"Not established","no_mount_observed":"No mount observed",
 "mandatory_observation_missing":"Required observation unavailable",
 "device_rejected":"Diagnostic command rejected by device",
 "INCOMPLETE":"Incomplete","SURFACE_ATTESTED":"Attested","CONDITIONAL":"Conditional",
 "REJECTED":"Rejected","REFUSED":"Refused","CANCELLED":"Cancelled",
 "unavailable":"Unavailable","malformed":"Malformed","partial":"Partial evidence",
 "complete":"Complete","empty":"No events","absent":"Not acquired"};
function humanLabel(value){
 if(!known(value)){return ""}
 var key=String(value);
 if(Object.prototype.hasOwnProperty.call(enumLabels,key)){return enumLabels[key]}
 if(key.indexOf("_")>=0){
  var words=key.split("_").join(" ").toLowerCase();
  return words.charAt(0).toUpperCase()+words.slice(1)}
 return key}
/* Enums that appear *inside* a server-composed sentence. The projection
   publishes prose that embeds the internal token; the presentation replaces
   the token and leaves the surrounding sentence intact. A word-boundary
   match is used so that `partial` is not rewritten inside `partially`. */
var sentenceLabels={"mandatory_observation_missing":"Required observation unavailable",
 "device_rejected":"Diagnostic command rejected by device",
 "not_observed":"Not observed","not_evaluated":"Not evaluated",
 "not_established":"Not established","no_mount_observed":"No mount observed",
 "INCOMPLETE":"Incomplete","SURFACE_ATTESTED":"Attested",
 "CONDITIONAL":"Conditional","REJECTED":"Rejected","REFUSED":"Refused",
 "CANCELLED":"Cancelled"};
function humanText(text){
 var s=String((text===undefined||text===null)?"":text);
 Object.keys(sentenceLabels).forEach(function(key){
  var escaped=key.replace(/[.*+?^${}()|[\]\\]/g,"\\$&");
  var re=new RegExp("(^|[^A-Za-z0-9_])"+escaped+"(?![A-Za-z0-9_])","g");
  s=s.replace(re,function(match,prefix){return prefix+sentenceLabels[key]})});
 return s}
function measurementOf(chosen){
 return (chosen&&chosen.measurement)?chosen.measurement:{}}
function surfaceSummary(d){
 /* One line, one fact: how much of the surface an established observation
    covered, and the separate media verdict it reached. Coverage and verdict
    are never merged - a full bar is coverage, not a clean bill of health. */
 var c=(d.evidence||{}).surface;
 if(!c){return {text:"Not assessed",tone:""}}
 var chosen=selectedOf(c);
 if(!establishedOf(c)){
  if(chosen&&known(chosen.job_id)){
   return {text:"Attempt "+humanLabel(chosen.execution_state),tone:"warn"}}
  return {text:"Not assessed",tone:""}}
 var m=measurementOf(chosen);
 var bits=[];
 if(known(m.coverage_basis_points)){bits.push(pctText(m.coverage_basis_points))}
 var verdict=chosen.media_verdict;
 if(known(verdict)){bits.push(String(humanLabel(verdict)).toUpperCase())}
 if(bits.length===0){bits.push("Observed")}
 return {text:bits.join(" \u00b7 "),
  tone:(known(verdict)&&verdict!=="SURFACE_ATTESTED")?"warn":""}}
function diagnosticSummary(d){
 /* Evidence completeness of the diagnostic acquisition, which is a fact
    about retrieval and decoding - not a verdict on the medium. */
 var c=(d.evidence||{}).diagnostic;
 if(!c){return {text:"Not assessed",tone:""}}
 var chosen=selectedOf(c);
 if(!establishedOf(c)){
  if(chosen&&known(chosen.job_id)){
   return {text:"Attempt "+humanLabel(chosen.execution_state),tone:"warn"}}
  return {text:"Not assessed",tone:""}}
 var state=diagnosticDimensionsOf(chosen).diagnostic_completeness;
 /* The card states the diagnostic completeness the receipt itself states. It is
    not the background-scan evidence state, which describes one captured page,
    and a receipt that states no completeness is not reported as established. */
 if(known(state)){
  return {text:humanLabel(state),
   tone:String(state)==="complete"?"":"warn"}}
 return {text:"Completeness unavailable",tone:"warn"}}
function observedOf(j){return (j&&j.device&&j.device.observed)||{}}
function associatedWith(j,d){
 /* The service decides the association from a stable identity; the card
    only reads that decision. A job whose identity is unconfirmed is not
    listed against a card, whatever its kernel device number says. */
 var o=observedOf(j);
 return o.present===true&&o.key===d.key}
function selectKeyOf(d){
 /* The selection identity is the device's validated stable identity, published
    by the service. The kernel major/minor is only a transient key for a device
    whose stable identity was not established: it names a position, not a disk,
    so it must not be the authority that decides which device is selected. */
 if(d&&known(d.selection_identity)&&String(d.selection_identity).length>0){
  return String(d.selection_identity)}
 return "transient:"+String((d&&d.key)||"unknown")}
function transientSignature(d){
 /* What the service published about a device that confirmed no stable identity.
    This is **not** an identity and never becomes one: it is the set of
    consistency attributes a transient key was pointing at, recorded so the
    panel can notice that a different disk now answers to that key. A model
    alone cannot distinguish a replacement - many disks share a model - so
    without a serial or a registration the signature is **insufficient** and is
    reported as the empty string. An insufficient signature never confirms a
    transient selection. */
 if(!d){return ""}
 var serial=String(d.serial||""),registration=String(d.registration||""),
  model=String(d.model||"");
 if(serial.length===0&&registration.length===0){return ""}
 return [serial,model,registration].join("|")}

function deviceCardId(d){
 return "device-"+selectKeyOf(d).replace(/[^A-Za-z0-9_-]/g,"-")}
function operationCardId(jobId){return "operation-"+String(jobId)
 .replace(/[^A-Za-z0-9_-]/g,"-")}
function flash(node){if(!node){return}
 node.classList.add("focus");
 setTimeout(function(){node.classList.remove("focus")},1600)}
function focusOperation(jobId){
 var node=document.getElementById(operationCardId(jobId));
 if(!node){return}
 if(node.parentNode===document.getElementById("history-jobs")){
  document.getElementById("history").open=true}
 if(node.scrollIntoView){node.scrollIntoView({block:"center"})}
 flash(node)}
function focusDevice(key){
 var node=document.getElementById("device-"+
  String(key||"").replace(/[^A-Za-z0-9_-]/g,"-"));
 if(!node){return}
 if(node.scrollIntoView){node.scrollIntoView({block:"center"})}
 flash(node);
 for(var i=0;i<lastDevices.length;i++){
  if(lastDevices[i].key===key){showDevice(lastDevices[i]);break}}}
var jobPresentations={};
function snapshotOf(p){return (p&&known(p.snapshot_id))?String(p.snapshot_id):""}
function hasReceipt(j){return !!(j&&j.terminal&&j.terminal.published===true)}
function newestPresentation(a,b){
 /* One **complete** presentation per job. Two fetched documents can carry
    two different observations of one job, because the worker replaces its
    snapshot between the requests, and the boundary of a run can land between
    them: one answer reports an active job while the other already carries its
    immutable terminal receipt. Choosing between progress objects cannot
    reconcile that, so the whole view is chosen:
      * a view with a published terminal receipt wins, because the receipt is
        the last word of the run and the periodic progress beside it is an
        older observation of a run that has ended;
      * otherwise the newer progress observation wins - the greater
        published_at, then the greater snapshot identity - so a card and its
        operation render the same fetched observation instead of two. */
 if(!a){return b}
 if(!b){return a}
 var ta=hasReceipt(a),tb=hasReceipt(b);
 if(ta!==tb){return ta?a:b}
 var pa=String((a.progress&&a.progress.published_at)||"");
 var pb=String((b.progress&&b.progress.published_at)||"");
 if(pb>pa){return b}
 if(pa>pb){return a}
 var sa=snapshotOf(a.progress),sb=snapshotOf(b.progress);
 return sa<sb?b:a}
function indexPresentations(views){
 /* The index is rebuilt from one refresh's fetch: both endpoints, one
    generation. A view without a job identity is not an observation this index
    can attribute to a job, so it is not indexed. */
 jobPresentations={};
 (views||[]).forEach(function(j){
  if(!j||!known(j.job_id)){return}
  var key=String(j.job_id);
  jobPresentations[key]=newestPresentation(jobPresentations[key],j)})}
function presentationFor(jobId){
 return jobPresentations[String(jobId||"")]||null}
function snapshotFor(jobId){
 var p=presentationFor(jobId);return p?p.progress||null:null}
function terminalCoverage(j){
 /* The coverage the immutable terminal receipt states, validated by the
    service from the receipt's own byte counts. A receipt that states no
    validated coverage leaves the coverage unavailable: the last periodic
    snapshot is an older observation of a run that has ended. */
 var t=j&&j.terminal;
 if(!t||t.published!==true||!t.validated_coverage){return null}
 var c=t.validated_coverage;
 if(c.percent_available!==true||!known(c.percent_basis_points)){return null}
 return {percent_available:true,percent_basis_points:c.percent_basis_points,
  bytes_read:c.bytes_read,capacity_bytes:c.capacity_bytes,
  complete:c.complete===true,coverage_source:"terminal_receipt",
  unavailable:"the terminal receipt states no per-field progress value; its "+
   "coverage is the coverage it establishes"}}
function progressFor(view){
 var j=presentationFor(view&&view.job_id)||view;
 if(terminalState(j.state)){return terminalCoverage(j)||
  {unavailable:"the terminal receipt states no validated coverage, so no "+
   "coverage is presented for a finished operation"}}
 var observed=snapshotFor(j.job_id);
 return observed||j.progress||{}}
function executionState(view){
 /* The execution disposition is what happened to the run; it is not the
    media verdict. It is read from the **same** presentation as the coverage,
    so a card cannot combine one document's execution state with another
    document's progress. The terminal receipt's classification wins over the
    periodic progress, because it is the later and validated observation. */
 var j=presentationFor(view&&view.job_id)||view;
 var t=j&&j.terminal;
 if(t&&t.published===true&&t.execution&&known(t.execution.disposition)){
  return t.execution.disposition}
 return (j&&j.progress&&known(j.progress.execution_state))?
  j.progress.execution_state:null}
function appendProgress(parent,p,state){
 p=p||{};
 var bar=el("div","bar"+
  (state==="completed"||state==="succeeded"||state==="cancelled"?
    " terminal":"")+
  (state==="failed"||state==="refused"?" failed":"")),fill=el("span");
 /* The width and the percentage are exact basis points of the byte counts
    of one observation: the receipt's validated coverage for a finished
    operation, and one indexed snapshot for an active one. */
 fill.style.width=(p.percent_available===true&&known(p.percent_basis_points)?
  (Number(p.percent_basis_points)/100):0)+"%";
 bar.appendChild(fill);parent.appendChild(bar);
 value(parent,"coverage",known(p.bytes_read)&&known(p.capacity_bytes)?
  bytes(p.bytes_read)+" of "+bytes(p.capacity_bytes):null,
  p.percent_reason||p.unavailable);
 value(parent,"percentage",p.percent_available===true&&
  known(p.percent_basis_points)?pct(p.percent_basis_points):null,
  p.percent_reason||p.unavailable);
 value(parent,"throughput",known(p.bytes_per_second)?
  bytes(p.bytes_per_second)+"/s":null,p.unavailable);
 value(parent,"elapsed",known(p.elapsed_human)?p.elapsed_human:null,
  p.unavailable);
 value(parent,"remaining",p.remaining_available===true&&
  known(p.remaining_human)?p.remaining_human:null,p.unavailable)}
function latestThermal(thermal){
 var observations=(thermal&&thermal.terminal&&
  thermal.terminal.observations)||[];
 for(var i=observations.length-1;i>=0;i--){
  if(known(observations[i].value_celsius)){
   return observations[i].value_celsius+" C ("+
    (observations[i].status||"observed")+")"}}
 return null}
function appendTelemetry(parent,j){
 /* Only observed telemetry is shown. A value the worker did not publish is
    rendered as unavailable beside the reason the service published for it,
    never as a zero and never as a safe one. A measured zero is a value. */
 var t=(j&&j.telemetry)||{};
 var admission=t.admission||{};
 value(parent,"admission",known(admission.decision)?admission.decision:null,
  admission.reason);
 var thermal=t.thermal||{};
 value(parent,"temperature",known(thermal.celsius)?thermal.celsius+" C":
  latestThermal(thermal),thermal.reason);
 var readErrors=t.read_errors||{};
 value(parent,"read errors",known(readErrors.count)?readErrors.count:null,
  readErrors.reason)}
function appendCheckpoint(parent,j){
 /* The durable coverage of the attempt is a different observation from the
    reader's live progress: its sequence, its coverage and the instant it was
    observed are shown as its own. Its durability is stated only as far as it
    was established - a checkpoint file that merely exists is unverified. */
 var c=(j&&j.checkpoint)||{};
 if(c.available!==true){
  value(parent,"durable coverage",null,c.reason||
   "no durable checkpoint of this operation was readable");
  return}
 value(parent,"checkpoint sequence",c.sequence);
 value(parent,"checkpoint coverage",known(c.covered_bytes)&&
  known(c.capacity_bytes)?bytes(c.covered_bytes)+" of "+
  bytes(c.capacity_bytes):null,c.coverage_reason);
 value(parent,"checkpoint percentage",c.coverage_available===true&&
  known(c.coverage_basis_points)?pct(c.coverage_basis_points):null,
  c.coverage_reason);
 value(parent,"checkpoint observed",c.observed_at,
  "the checkpoint states no observation instant");
 var durability=c.durability||{};
 value(parent,"checkpoint durability",durability.status||null);
 if(known(durability.reason)){parent.appendChild(el("div","note",
  durability.reason))}}
function appendOperationIdentity(parent,j){
 /* The identity of the device the operation names: the kernel number, the
    stable identities, the capacity and the registration. The values are the
    inventory's observation when one is attributed to the operation, and the
    record's own statement otherwise, which the note below the rows says. */
 var o=observedOf(j),recorded=(j&&j.device)||{};
 var attributed=o.present===true;
 var id=attributed?o:recorded;
 var missing=attributed?
  "the inventory observation states no such value for this device":
  "no observed device is attributed to this operation, so the job record's "+
   "own value is shown where it stated one";
 value(parent,"wwn",id.wwn,missing);
 value(parent,"serial",id.serial,missing);
 value(parent,"protocol",id.protocol,
  attributed?"the inventory observation states no protocol for this device":
   "the job record states no protocol; only an inventory observation does");
 value(parent,"capacity",bytes(id.capacity_bytes),missing);
 value(parent,"device number",id.key,missing);
 value(parent,"registration",id.registration,missing);
 if(!attributed){parent.appendChild(el("div","note",
  "these identity values are what the job record stated at acceptance"))}}
function factRow(dl,label,summary){
 dl.appendChild(el("dt",null,label));
 dl.appendChild(el("dd",summary&&summary.tone?summary.tone:null,
  summary?summary.text:""));
 return dl}
function attentionReasonText(d){
 var reasons=(d&&d.attention_reasons)||[];
 if(reasons.length===0){return ""}
 return humanText(reasons[0])}
function surfaceSummaryOf(d){return surfaceSummary(d)}
function deviceCard(d){
 /* A compact summary. Long identities, provider findings, raw enums and the
    verbose explanations belong to the detail region, so the card's footprint
    is the same whether the device is assessed or not. */
 var card=el("div","card");card.id=deviceCardId(d);
 if(d.needs_attention===true){card.classList.add("attention")}
 if(known(d.job_id)){card.classList.add("busy")}
 if(ui.selected===selectKeyOf(d)){card.classList.add("selected")}
 var top=el("div","top");
 top.appendChild(el("span","dev",known(d.kernel_name)?d.kernel_name:"device"));
 top.appendChild(el("span",transportBadge(d.protocol),d.protocol||"unknown"));
 card.appendChild(top);
 var ident=[d.vendor,d.model].filter(function(x){return known(x)}).join(" \u00b7 ");
 card.appendChild(el("div","ident",ident||(known(d.heading)?d.heading:
  "identity not established")));
 card.appendChild(el("div","cap",known(d.capacity_bytes)?
  (bytes(d.capacity_bytes)||"capacity unavailable"):"capacity unavailable"));
 var facts=el("dl","facts");
 factRow(facts,"Surface",surfaceSummaryOf(d));
 factRow(facts,"Diagnostics",diagnosticSummary(d));
 card.appendChild(facts);
 if(known(d.job_id)){
  var job=presentationFor(d.job_id)||d.job||{};
  appendProgress(card,progressFor(job),job.state)}
 if(d.needs_attention===true){
  card.appendChild(el("p","flag","\u26a0 "+
   (attentionReasonText(d)||"Requires attention")))}
 var foot=el("div","foot");
 if(known(d.job_id)){
  /* A real button: the navigation to the running operation is operable from the
     keyboard, not only by pointer. It names the device by its stable identity so
     the focus lifecycle can find it again. */
  var open=el("button","open",humanLabel(d.operation)||d.operation||"operation");
  open.setAttribute("type","button");
  open.setAttribute("data-device-key",selectKeyOf(d));
  open.setAttribute("aria-label","open the operation running on this device");
  open.addEventListener("click",function(event){
   if(event&&event.stopPropagation){event.stopPropagation()}
   focusOperation(d.job_id)});
  foot.appendChild(open)}
 else if(d.operation_unattributed){
  foot.appendChild(el("span","muted","operation unattributed"))}
 else{foot.appendChild(el("span"))}
 var details=el("button","open","View details");
 details.setAttribute("type","button");
 /* The control names the device by its stable identity, so the focus lifecycle
    can restore *this* control rather than a card that cannot take focus. */
 details.setAttribute("data-device-key",selectKeyOf(d));
 details.addEventListener("click",function(event){
  if(event&&event.stopPropagation){event.stopPropagation()}
  selectDevice(selectKeyOf(d))});
 foot.appendChild(details);
 card.appendChild(foot);
 card.addEventListener("click",function(){selectDevice(selectKeyOf(d))});
 return card}
function renderList(devices,box){
 /* The list consumes the same ordered, filtered population as the grid and
    the same selection: there is one population and one selection mechanism,
    rendered twice, not two inventories that could drift apart. */
 box.textContent="";
 var t=el("table","list");
 var head=el("thead"),hr=el("tr");
 ["Device","Protocol","Capacity","Surface","Diagnostics","Attention","Operation"]
  .forEach(function(h){hr.appendChild(el("th",null,h))});
 head.appendChild(hr);t.appendChild(head);
 var body=el("tbody");
 devices.forEach(function(d){
  var tr=el("tr");
  if(ui.selected===selectKeyOf(d)){tr.classList.add("selected")}
  var nameCell=el("td","dev");
  var btn=el("button","open",known(d.kernel_name)?d.kernel_name:"device");
  btn.setAttribute("type","button");
  btn.setAttribute("data-device-key",selectKeyOf(d));
  btn.addEventListener("click",function(){selectDevice(selectKeyOf(d))});
  nameCell.appendChild(btn);tr.appendChild(nameCell);
  var protoCell=el("td");
  protoCell.appendChild(el("span",transportBadge(d.protocol),d.protocol||"unknown"));
  tr.appendChild(protoCell);
  tr.appendChild(el("td","num",known(d.capacity_bytes)?
   (bytes(d.capacity_bytes)||"unavailable"):"unavailable"));
  var su=surfaceSummaryOf(d),dg=diagnosticSummary(d);
  tr.appendChild(el("td",su.tone||null,su.text));
  tr.appendChild(el("td",dg.tone||null,dg.text));
  tr.appendChild(el("td",null,d.needs_attention===true?"Attention":"\u2013"));
  tr.appendChild(el("td",null,known(d.job_id)?
   (humanLabel(d.operation)||d.operation||"active"):"none"));
  body.appendChild(tr)});
 t.appendChild(body);box.appendChild(t)}
function renderAttention(){
 var box=document.getElementById("attention-band");
 if(!box){return}
 box.textContent="";
 var flagged=lastDevices.filter(function(d){return d.needs_attention===true});
 var note=document.getElementById("attention-note");
 if(note){note.textContent=flagged.length===0?
  "no device currently requires attention":
  "these devices need a decision before the ordinary inventory is read"}
 flagged.forEach(function(d){
  var a=el("div","alert");
  var who=el("div","who");
  who.appendChild(el("b",null,known(d.kernel_name)?d.kernel_name:"device"));
  who.appendChild(el("span",transportBadge(d.protocol),d.protocol||"unknown"));
  a.appendChild(who);
  var reasons=(d.attention_reasons||[]).map(humanText);
  if(reasons.length===0){
   a.appendChild(el("p","why","the service marks this device as needing attention"))}
  reasons.slice(0,3).forEach(function(r){a.appendChild(el("p","why",r))});
  var cta=el("div","cta");
  var b=el("button","open","View details");
  b.setAttribute("type","button");
  b.setAttribute("data-device-key",selectKeyOf(d));
  b.addEventListener("click",function(){selectDevice(selectKeyOf(d))});
  cta.appendChild(b);a.appendChild(cta);
  box.appendChild(a)})}
function renderDevices(doc){
 /* A filter-only rerender is not an inventory refresh: it supplies no document
    and must not re-derive the inventory's completeness. The last completeness
    observation and its findings are kept and re-applied, so a filter action
    can never make a complete inventory read as incomplete. */
 if(doc&&doc.devices){lastDevices=doc.devices}
 if(doc&&doc.fleet){renderFleet(doc.fleet)}
 if(doc){lastInventoryComplete=doc.complete===true;
  lastInventoryFindings=(doc.findings||[]).slice()}
 var grid=document.getElementById("devices");
 var list=document.getElementById("devices-list");
 var devices=orderedDevices();
 document.getElementById("inventory-pill").textContent=
  devices.length+" of "+lastDevices.length+" devices";
 document.getElementById("inventory-note").textContent=lastInventoryComplete?"":
  ("the inventory is incomplete: "+((lastInventoryFindings||[]).join("; ")||
   "no reason was published"));
 var count=document.getElementById("devices-count");
 if(count){count.textContent=devices.length+" of "+lastDevices.length+
  " devices shown · "+
  (ui.sort==="name"?"device name order":"attention first")}
 if(grid){grid.textContent="";
  devices.forEach(function(d){grid.appendChild(deviceCard(d))})}
 if(list){renderList(devices,list)}
 if(grid){if(ui.view==="list"){grid.classList.add("hidden")}
  else{grid.classList.remove("hidden")}}
 if(list){if(ui.view==="list"){list.classList.remove("hidden")}
  else{list.classList.add("hidden")}}
 renderAttention();
 var shell=document.getElementById("shell"),detail=document.getElementById("detail");
 if(shell&&detail){
  if(detail.classList.contains("hidden")){shell.classList.remove("two")}
  else{shell.classList.add("two")}}}
function selectedOf(collection){
 if(!collection){return null}
 if(establishedOf(collection)){return collection.latest_established}
 if(collection.latest_attempt&&known(collection.latest_attempt.job_id)){
  return collection.latest_attempt}
 return null}
function openCorrectedInterpretation(jobId){
 /* The corrected interpretation is opened in its own panel beside the device,
    with request-identity protection so a late answer for a previous job cannot
    replace the panel. It is derived evidence, never a fresh observation. */
 var target=document.getElementById("interpretation");
 if(!target){target=el("div");target.id="interpretation";
  document.body.appendChild(target)}
 var generation=(ui.interpGen||0)+1;ui.interpGen=generation;
 target.classList.remove("hidden");
 target.textContent="";
 target.appendChild(el("p","note","loading the corrected interpretation..."));
 var close=el("button","chip","close");close.className="chip close";
 close.addEventListener("click",function(){target.classList.add("hidden");
  target.textContent="";ui.interpGen=(ui.interpGen||0)+1});
 target.appendChild(close);
 var key=diagCacheKey(jobId,"derived",0);
 var cached=diagCacheGet(key);
 function present(doc){
  if(ui.interpGen!==generation){return}
  target.textContent="";target.appendChild(close);
  renderDerivedPanel(target,doc,jobId)}
 if(cached){present(cached);return}
 fetchJson("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/interpretation")
  .then(function(doc){if(ui.interpGen!==generation){return}
   diagCachePut(key,doc,true,jobId);present(doc)}).catch(function(error){
   if(ui.interpGen!==generation){return}
   target.textContent="";target.appendChild(close);
   target.appendChild(el("p","note",
    "the corrected interpretation could not be read: "+
    (error&&error.message?error.message:"unknown error")))})}
function renderHistoricalEvidence(parent,collection,chosen){
 /* The selection is **not** collapsed into one answer. `latest_established`
    remains the observation this card presents, but two further facts the
    backend already publishes are stated distinctly so that a newer partial
    observation cannot hide them: the most recent observation that read the
    **whole surface**, and the most recent established observation that stated
    an **adverse** condition. Each is named by its own job and instant, and
    neither replaces the presented observation. */
 if(!collection){return}
 var full=collection.latest_full_surface;
 if(full&&known(full.job_id)&&(!chosen||full.job_id!==chosen.job_id)){
  parent.appendChild(el("p","note","an earlier observation read the whole "+
   "surface (job "+full.job_id+
   (known(full.observed_at)?" on "+full.observed_at:"")+
   ", verdict "+(full.media_verdict||"not stated")+"); a newer partial or "+
   "refused attempt does not erase it"))}
 var adverse=collection.latest_adverse_established;
 if(adverse&&known(adverse.job_id)){
  var reasons=Array.isArray(adverse.adverse)?adverse.adverse:[];
  if(chosen&&adverse.job_id===chosen.job_id&&chosen.adverse===adverse.adverse){
   return}
  parent.appendChild(el("p","note","the latest established observation that "+
   "stated an adverse condition is job "+adverse.job_id+
   (known(adverse.observed_at)?" on "+adverse.observed_at:"")+
   (reasons.length>0?" ("+reasons.join("; ")+")":
    " (verdict "+(adverse.media_verdict||"not stated")+")")+
   "; this is a distinct historical fact and is not replaced by a newer "+
   "clean or empty observation"))}}

function appendEvidenceCard(parent,title,collection){
 var block=el("div","ev"),top=el("div","evhead");
 top.appendChild(el("span",null,title));
 var chosen=selectedOf(collection);
 if(!chosen){
  top.appendChild(el("span","tag dim","none"));block.appendChild(top);
  block.appendChild(el("div","note","no "+title.toLowerCase()+
   " is attributed to this device by a stable identity"));
  parent.appendChild(block);return}
 var verdict=chosen.media_verdict||"";
 var isEstablished=establishedOf(collection);
 top.appendChild(el("span","tag "+(isEstablished?verdictClass(verdict):"info"),
  isEstablished?(verdict||"established"):
   ("attempt: "+(chosen.execution_state||"unknown"))));
 block.appendChild(top);
 var m=chosen.measurement||{};
 if(known(m.bytes_read)&&known(m.capacity_bytes)){
  var bp=m.coverage_basis_points;
  if(known(bp)){
   var meter=el("div","meter"+(m.coverage_complete===true?" ok":""));
   var fill=el("span");fill.style.width=(Number(bp)/100)+"%";
   meter.appendChild(fill);block.appendChild(meter);
   value(block,"coverage",pctText(bp)+" ("+bytes(m.bytes_read)+" of "+
    bytes(m.capacity_bytes)+")")}
  else{value(block,"coverage",bytes(m.bytes_read)+" of "+
   bytes(m.capacity_bytes))}}
 if(known(m.duration_ms)){value(block,"scan duration",durationText(m.duration_ms))}
 if(known(m.bytes_per_second)){
  value(block,"mean throughput",bytes(m.bytes_per_second)+"/s")}
 if(known(m.thermal_min_celsius)&&known(m.thermal_max_celsius)){
  value(block,"thermal range",m.thermal_min_celsius+"-"+m.thermal_max_celsius+
   " C"+(known(m.thermal_observations)?
    " over "+String(m.thermal_observations)+" observation(s)":""))}
 if(known(m.grown_defects)){
  /* The grown defect count is the **defect** count, never the pending-defect
     count: pending defects are a separate observation that may be unavailable,
     and an unavailable pending count is not zero grown defects. */
  value(block,"grown defects (count and relation)",m.grown_defects+
   (known(m.grown_defects_relation)?" ("+m.grown_defects_relation+")":""))}
 if(known(m.non_medium_errors)){
  value(block,"non-medium errors (baseline to final)",
   (known(m.non_medium_errors_baseline)?
    m.non_medium_errors_baseline+" -> ":"")+m.non_medium_errors)}
 if(known(m.pending_defect_capability)){
  value(block,"pending-defect capability",null,
   "the pending-defect gauge was "+m.pending_defect_capability+
   (known(m.pending_defect_capability_note)?
    ": "+m.pending_defect_capability_note:""))}
 if(m.pending_defect_count_observed===true){
  value(block,"grown pending defects",m.pending_defect_count,
   m.pending_defect_detail)}
 else if(known(m.pending_defect_outcome)){
  value(block,"pending-defect capability",null,
   "the device did not answer the pending-defect count ("+
   m.pending_defect_outcome+")")}
 if(known(m.non_medium_error_count)){
  value(block,"non-medium errors",String(m.non_medium_error_count))}
 if(known(m.command_evidence_rows)){
  value(block,"captured responses",String(m.command_evidence_rows))}
 if(known(chosen.observed_at)){value(block,"observed",chosen.observed_at)}
 /* Execution disposition, evidence completeness and the media verdict are
    three separate facts. They are labelled separately so an operator cannot
    read a completed run with partial evidence as a clean medium. */
 if(title==="Diagnostic evidence"){
  value(block,"diagnostic execution disposition",chosen.execution_state);
  var scan=(m.background_scan||{});
  if(known(scan.evidence_state)){
   value(block,"diagnostic evidence completeness",
    scan.evidence_state==="complete"?"complete - the whole declared page was "+
     "retrieved and decoded":
     (scan.evidence_state==="partial"?
      "partial - only a prefix of the declared page was retrieved":
      (scan.evidence_state==="empty"?"empty - acquired completely, no event":
       (scan.evidence_state==="malformed"?
        "malformed - the page was acquired but did not decode":
        (scan.evidence_state==="absent"?"absent - no page was acquired":null)))));
  if(scan.evidence_state!=="complete"&&scan.evidence_state!=="partial"&&
     scan.evidence_state!=="empty"&&scan.evidence_state!=="malformed"&&
     scan.evidence_state!=="absent"){
   host.appendChild(el("p","note","the receipt states the background-scan "+
    "evidence state as "+String(scan.evidence_state)+", which this page does "+
    "not interpret, so that page's completeness is unavailable rather than "+
    "absent."))}}
  if(known(chosen.job_id)){
   var link=el("p","note"),open=el("span","link",
    "open the corrected offline interpretation");
   open.addEventListener("click",function(event){
    if(event&&event.stopPropagation){event.stopPropagation()}
    openCorrectedInterpretation(chosen.job_id)});
   link.appendChild(open);block.appendChild(link)}}
 if(chosen.applies_to_current_capacity===false){
  block.appendChild(el("div","note",chosen.applicability||
   "this observation does not describe the device as it is now"))}
 if(isEstablished&&collection.latest_attempt&&
    known(collection.latest_attempt.job_id)&&
    collection.latest_attempt.job_id!==chosen.job_id){
  block.appendChild(el("div","note","a newer attempt ("+
   collection.latest_attempt.job_id+", "+
   (collection.latest_attempt.execution_state||"unknown")+
   ") did not replace this established observation"))}
 renderHistoricalEvidence(block,collection,chosen);
 parent.appendChild(block)}
function kvTable(rows){
 var t=el("table");
 rows.forEach(function(p){var tr=el("tr");
  tr.appendChild(el("td",null,p[0]));
  tr.appendChild(el("td",known(p[1])?null:"unavailable",
   known(p[1])?String(p[1]):"unavailable"));t.appendChild(tr)});
 return t}
function shortLba(value){
 var text=String(value);
 return text.length>11?text.slice(0,5)+"..."+text.slice(-5):text}
function histogram(box,title,buckets,label){
 if(!buckets||buckets.length===0){
  box.appendChild(el("p","note",title+": no distribution is published"));
  return}
 box.appendChild(el("h4",null,title));
 var max=0;
 buckets.forEach(function(b){if(b.count>max){max=b.count}});
 var chart=el("div","chart");
 buckets.forEach(function(b){
  var line=el("div","bar-row");
  var name=el("span","bar-label",label(b));
  name.setAttribute("title",label(b));
  var track=el("span","bar-track"),fill=el("span","hist-fill");
  fill.style.width=(max>0?Math.round(b.count*100/max):0)+"%";
  track.appendChild(fill);
  line.appendChild(name);line.appendChild(track);
  line.appendChild(el("span","bar-value",String(b.count)));
  chart.appendChild(line)});
 box.appendChild(chart)}
function renderInformationalExceptions(box,exceptions,heading){
 box.appendChild(el("h4",null,heading));
 // The serializer publishes this page as an **object**, not an array: a reader
 // that assumed a list threw `slice is not a function` and left the operator
 // with an empty panel. The object is rendered as labelled rows, and its
 // absence is never read as "no exception": absent evidence is not evidence of
 // absence. Both the original report and the corrected interpretation publish
 // this page in the same structured shape, so both are rendered here by the
 // same component rather than by two divergent evaluators.
 if(exceptions===null||exceptions===undefined){
  box.appendChild(el("p","note","this report carries no informational-"+
   "exceptions observation, so it establishes nothing about whether the "+
   "device reported an exception"))
 } else if(typeof exceptions!=="object"||Array.isArray(exceptions)){
  box.appendChild(el("p","note","the informational-exceptions member is not "+
   "an observation this panel can read, so it is not interpreted here"))
 } else {
  var rows=[["page",exceptions.page],
   ["page outcome",exceptions.outcome],
   ["parameter present",exceptions.parameter_present===true?"yes":
    (exceptions.parameter_present===false?"no":"not established")],
   ["ASC",exceptions.asc],["ASCQ",exceptions.ascq],
   ["ASCQ meaning established",exceptions.ascq_meaning_established===true?
    "yes":(exceptions.ascq_meaning_established===false?"no":
    "not established")]];
  // The three-way result of the observation is stated in words, never inferred
  // from an absent field: no exception reported, exception reported, or no
  // established observation at all.
  var summary;
  if(exceptions.reported_exception===true){summary="an exception was reported"}
  else if(exceptions.no_exception_reported===true){
   summary="no exception was reported by this observation"}
  else{summary="the observation established no exception result"}
  rows.push(["result",summary]);
  // The temperature is rendered with its own provenance: an exact reading, a
  // saturated "at or below zero" bound, or an unavailable sentinel are three
  // distinct facts and are never collapsed into one number.
  var temp;
  if(exceptions.temperature_unavailable===true){
   temp="unavailable - the device could not detect a temperature"}
  else if(exceptions.temperature_at_or_below_zero===true){
   temp="at or below zero "+(exceptions.temperature_unit||"C")+
    " (saturated bound)"}
  else if(known(exceptions.temperature)){
   temp=exceptions.temperature+" "+(exceptions.temperature_unit||"C")}
  else{temp=null}
  rows.push(["temperature",temp]);
  if(known(exceptions.temperature_raw_encoding)&&
     exceptions.temperature_raw_encoding>=0){
   rows.push(["raw temperature encoding",
    "0x"+Number(exceptions.temperature_raw_encoding).toString(16)])}
  box.appendChild(kvTable(rows));
  if(known(exceptions.detail)){box.appendChild(el("p","note",exceptions.detail))}
  var params=exceptions.parameters;
  if(Array.isArray(params)&&params.length>0){
   box.appendChild(el("h4",null,"Preserved exception parameters"));
   var pt=el("table");
   params.forEach(function(p){var tr=el("tr");
    tr.appendChild(el("td",null,"code 0x"+
     Number(p.code||0).toString(16)));
    tr.appendChild(el("td",null,"length "+String(p.length||0)));
    tr.appendChild(el("td",null,String(p.data_hex||"")));
    pt.appendChild(tr)});
   box.appendChild(pt)}}}
function renderDiagnosticPanel(box,doc,jobId,page,load){
 var proven=doc.provenance||{};
 box.appendChild(el("h4",null,"Provenance"));
 box.appendChild(kvTable([["original",proven.original&&proven.original+
   (known(proven.original_statement)?" - "+proven.original_statement:"")],
  ["derived",proven.derived&&proven.derived+
   (known(proven.derived_statement)?" - "+proven.derived_statement:"")],
  ["observed",proven.observed_at]]));
 var acq=doc.acquisition||{};
 box.appendChild(el("h4",null,"Background-scan acquisition"));
 box.appendChild(kvTable([["evidence state",acq.evidence_state],
  ["acquisition complete",acq.acquisition_complete===true?"yes":
   (acq.acquisition_complete===false?"no":"not established")],
  ["events",acq.event_count],["pages",acq.page_count],
  ["captured bytes",acq.captured_bytes],["declared bytes",acq.declared_bytes],
  ["unretrieved bytes",acq.unretrieved_bytes],
  ["accumulated power on",known(acq.accumulated_power_on_hours)?
   acq.accumulated_power_on_hours+" h "+
   acq.accumulated_power_on_remainder_minutes+" min":null]]));
 if(known(acq.evidence_reason)){box.appendChild(el("p","note",acq.evidence_reason))}
 if(known(doc.surface_coverage_distinction)){
  box.appendChild(el("p","note",doc.surface_coverage_distinction))}
 var capabilities=doc.capabilities||[];
 if(capabilities.length>0){
  box.appendChild(el("h4",null,"Capability matrix"));
  var ct=el("table");
  capabilities.forEach(function(entry){var tr=el("tr");
   tr.appendChild(el("td",null,entry.name||"capability"));
   tr.appendChild(el("td",entry.support==="supported"?null:"unavailable",
    entry.support||"not established"));
   tr.appendChild(el("td",null,entry.status||entry.reason||""));
   ct.appendChild(tr)});
  box.appendChild(ct)}
 var lifetime=doc.lifetime;
 if(lifetime&&typeof lifetime==="object"){
  var rows=[];
  Object.keys(lifetime).slice(0,12).forEach(function(key){
   var value=lifetime[key];
   if(value===null||typeof value==="object"){return}
   rows.push([key,value])});
  if(rows.length>0){box.appendChild(el("h4",null,"Lifetime telemetry"));
   box.appendChild(kvTable(rows))}}
 var history=doc.self_test_history||[];
 box.appendChild(el("h4",null,"Self-test history"));
 // The report distinguishes the tests that were established from the allocated
 // slots that were empty: nineteen empty slots are not nineteen missing tests.
 // Both facts are shown, so neither is guessed from the other.
 if(known(doc.self_test_established)||known(doc.self_test_unused_slots)){
  box.appendChild(el("p","note","established tests: "+
   (known(doc.self_test_established)?String(doc.self_test_established):
    "not stated")+"; unused allocated slots: "+
   (known(doc.self_test_unused_slots)?String(doc.self_test_unused_slots):
    "not stated")))}
 if(history.length===0){box.appendChild(el("p","note",
   "the receipt states no established self-test entry"))}
 else{var st=el("table");var head=el("tr");
   ["slot","state","test","result","class","power-on hours","first failure LBA"]
    .forEach(function(name){head.appendChild(el("th",null,name))});
   st.appendChild(head);
   history.forEach(function(entry){var tr=el("tr");
    tr.appendChild(el("td",null,known(entry.index)?String(entry.index):""));
    tr.appendChild(el("td",null,entry.state||""));
    tr.appendChild(el("td",null,entry.test||""));
    tr.appendChild(el("td",null,entry.result||""));
    tr.appendChild(el("td",null,entry.result_class||""));
    tr.appendChild(el("td",null,entry.power_on_hours||""));
    tr.appendChild(el("td",null,entry.lba_first_failure||""));
    st.appendChild(tr)});
   box.appendChild(st)}
 renderInformationalExceptions(box,doc.informational_exceptions,
  "Informational exceptions");
 var distributions=doc.distributions||{};
 box.appendChild(el("h4",null,"Event distributions"));
 if(distributions.available===true){
  histogram(box,"LBA distribution",distributions.lba_buckets,
   function(b){return shortLba(b.from_lba)+" .. "+shortLba(b.to_lba)});
  histogram(box,"Operating-time distribution",
   distributions.operating_time_buckets,
   function(b){
    // The label states the derived hours **and** the remainder minutes, so two
    // interval starts that share a whole hour still read differently. It never
    // invents a calendar date from an accumulated duration.
    if(known(b.from_hours)&&known(b.from_remainder_minutes)){
     return b.from_hours+" h "+b.from_remainder_minutes+" min"}
    return known(b.from_minutes)?b.from_minutes+" min":
     String(b.from_minutes)});
  if(known(distributions.lba_bucket_basis)){
   box.appendChild(el("p","note",distributions.lba_bucket_basis))}}
 else{box.appendChild(el("p","note",distributions.reason||
  "no distribution is published"))}
 var events=doc.events||{};
 box.appendChild(el("h4",null,"Scan events"));
 if(!doc.acquisition||doc.acquisition.acquisition_complete!==true){
  box.appendChild(el("p","note","the event roster is a prefix of the events the "+
   "device holds, so an absent address is not evidence that the medium is clean"))}
 var et=el("table"),head=el("tr");
 ["index","lba","power on","sense","asc","ascq","reassign","recovered",
  "unresolved"].forEach(function(name){head.appendChild(el("th",null,name))});
 et.appendChild(head);
 (events.events||[]).forEach(function(event){var tr=el("tr");
  tr.appendChild(el("td",null,known(event.index)?String(event.index):""));
  tr.appendChild(el("td",null,event.lba||""));
  tr.appendChild(el("td",null,known(event.accumulated_power_on_hours)?
   event.accumulated_power_on_hours+" h":""));
  tr.appendChild(el("td",null,known(event.sense_key)?String(event.sense_key):""));
  tr.appendChild(el("td",null,known(event.asc)?String(event.asc):""));
  tr.appendChild(el("td",null,known(event.ascq)?String(event.ascq):""));
  tr.appendChild(el("td",null,event.reassign_status||""));
  tr.appendChild(el("td",null,event.recovered===true?"yes":
   (event.recovered===false?"no":"")));
  tr.appendChild(el("td",null,event.unresolved===true?"yes":
   (event.unresolved===false?"no":"")));
  et.appendChild(tr)});
 box.appendChild(et);
 var pageCount=events.page_count||0,shownPage=events.page||0;
 var pager=el("div","pager");
 pager.appendChild(el("span","note","page "+(shownPage+1)+" of "+
  Math.max(pageCount,1)+" - "+String(events.returned||0)+" of "+
  String(events.event_count||0)+" events"));
 var prev=el("button","chip","previous"),next=el("button","chip","next");
 /* A periodic refresh replaces this report. The two controls carry a focus key
    so a keyboard operator who was on "next" is put back on "next" instead of
    being dropped to the top of the document. */
 prev.setAttribute("data-focus-key","events-prev");
 next.setAttribute("data-focus-key","events-next");
 prev.disabled=shownPage<=0;next.disabled=shownPage+1>=pageCount;
 prev.addEventListener("click",function(){load(Math.max(shownPage-1,0))});
 next.addEventListener("click",function(){
  if(shownPage+1<pageCount){load(shownPage+1)}});
 pager.appendChild(prev);pager.appendChild(next);
 box.appendChild(pager);
 var raw=el("details");
 raw.appendChild(el("summary",null,"raw receipt inspector (bounded excerpt)"));
 var text=JSON.stringify(doc,null,1);
 var bounded=text.length>20000?text.slice(0,20000):text;
 raw.appendChild(el("pre","raw",bounded));
 /* The inspector is a **bounded excerpt** of the served projection, and the
    complete original evidence lives behind a read-only route that names no
    filesystem path: the service resolves it from the validated job identity.
    A reader is never told the excerpt is the whole document. */
 raw.appendChild(el("p","note",text.length>bounded.length?
  ("this inspector shows the first 20000 of "+text.length+" characters of the "+
   "served projection - the projection itself is complete"):
  "this inspector shows the complete served projection"));
 var fullLink=el("p","note");
 var receiptLink=el("span","link","open the complete original receipt");
 receiptLink.addEventListener("click",function(){
  window.open("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/receipt",
   "_blank","noopener")});
 fullLink.appendChild(receiptLink);
 raw.appendChild(fullLink);
 box.appendChild(raw)}
function renderDerivedPanel(box,doc,jobId){
 /* The corrected offline interpretation is **derived evidence**, not a fresh
    physical observation. The panel says so, names the receipt it read and the
    decoder that read it, and shows the provenance the service validated rather
    than trusting what the artifact asserts about itself. */
 box.appendChild(el("h3",null,"Corrected interpretation"));
 if(!doc||doc.available!==true){
  var state=(doc&&doc.state)||"unavailable";
  box.appendChild(el("p","note","no corrected interpretation is presented: "+
   state+" - "+((doc&&doc.reason)||"no reason was published")+
   ". The original terminal receipt remains available above."));
  return}
 box.appendChild(el("p","note","this is an offline reinterpretation of the "+
  "captured bytes - it is not a new physical diagnostic observation and forms "+
  "no new media verdict"));
 var binding=doc.binding||{};
 box.appendChild(el("h4",null,"Provenance"));
 /* Four distinct provenance facts, shown under four names so none is read as
    another: the service identity (which implementation is serving), the decoder
    identity the artifact asserts about itself, the receipt binding the service
    verified, and the chronology against the authoritative acquisition instant. */
 box.appendChild(kvTable([["source receipt SHA-256",
   binding.source_receipt_sha256],
  ["job",binding.job_id],
  ["service identity (serving this dashboard)",
   known(binding.service_identity)?binding.service_identity:
    "not established by this executable"],
  ["decoder identity (asserted by the artifact)",binding.decoder_identity],
  ["decoder asserted commit (asserted, not verified)",
   binding.decoder_asserted_commit],
  ["decoder asserted commit is a well-formed identity",
   binding.decoder_asserted_commit_established===true?"yes":
    (binding.decoder_asserted_commit_established===false?"no":
     "not established")],
  ["decoder assertion agrees with the serving identity",
   binding.decoder_assertion_agrees_with_service===true?"yes":
    (binding.decoder_assertion_agrees_with_service===false?"no":
     "not established")],
  ["receipt binding verified",
   binding.receipt_binding_verified===true?"yes":
    (binding.receipt_binding_verified===false?"no":"not established")],
  ["interpretation instant",binding.interpretation_timestamp],
  ["authoritative acquisition instant",binding.acquisition_timestamp],
  ["chronology established",
   binding.chronology_established===true?"yes":
    (binding.chronology_established===false?"no":"not established")],
  ["chronology consistent",
   binding.chronology_consistent===true?"yes":
    (binding.chronology_consistent===false?"no":"not established")],
  ["original receipt available",
   binding.original_receipt_available===true?"yes":"no"]]));
 if(known(binding.service_identity_statement)){
  box.appendChild(el("p","note",binding.service_identity_statement))}
 if(binding.chronology_established!==true){
  box.appendChild(el("p","note","the interpretation instant cannot be ordered "+
   "against the authoritative acquisition instant, so no chronology is claimed"))}
 var decoder=doc.decoder||{};
 box.appendChild(el("h4",null,"Decoder provenance"));
 box.appendChild(kvTable([["decoder identity",decoder.identity],
  ["interpretation timestamp",decoder.interpretation_timestamp],
  ["reproducibility timestamp",decoder.reproducibility_timestamp]]));
 var corrected=doc.corrected_observations||{};
 /* The corrected interpretation publishes the same structured observations the
    live report does; each is normalized into the incumbent presentation
    components rather than re-evaluated here. The panel never invents a value
    the document did not establish: an unavailable count stays unavailable. */
 renderCorrectedBackgroundScan(box,corrected.background_scan);
 renderCorrectedPendingDefects(box,corrected.pending_defects);
 renderCorrectedSelfTest(box,corrected.self_test,doc.correction);
 renderInformationalExceptions(box,corrected.informational_exceptions,
  "Informational exceptions (corrected)");
 renderLimitationDistinctions(box,doc)}
function renderCorrectedBackgroundScan(box,scan){
 box.appendChild(el("h4",null,"Background-scan acquisition (corrected)"));
 if(!scan||typeof scan!=="object"){
  box.appendChild(el("p","note","the corrected interpretation establishes no "+
   "background-scan acquisition observation; this is not a statement that the "+
   "device recorded no events"));
  return}
 box.appendChild(kvTable([["page",scan.page],["outcome",scan.outcome],
  ["status",scan.status],["captured bytes",scan.captured_bytes],
  ["declared total bytes",scan.declared_total_bytes],
  ["unretrieved bytes",scan.unretrieved_bytes],["events",scan.events],
  ["event roster complete",scan.events_complete===true?"yes":
   (scan.events_complete===false?"no":"not established")],
  ["truncated",scan.truncated===true?"yes":
   (scan.truncated===false?"no":"not established")]]));
 if(known(scan.detail)){box.appendChild(el("p","note",scan.detail))}
 var records=scan.event_records;
 if(Array.isArray(records)&&records.length>0){
  box.appendChild(el("h4",null,"Background-scan events (corrected)"));
  var et=el("table"),head=el("tr");
  ["index","lba","power on","sense","asc","ascq","reassign","recovered",
   "unresolved"].forEach(function(name){head.appendChild(el("th",null,name))});
  et.appendChild(head);
  records.forEach(function(event){var tr=el("tr");
   tr.appendChild(el("td",null,known(event.index)?String(event.index):""));
   tr.appendChild(el("td",null,event.lba||""));
   tr.appendChild(el("td",null,known(event.accumulated_power_on_minutes)?
    event.accumulated_power_on_minutes+" min":""));
   tr.appendChild(el("td",null,known(event.sense_key)?String(event.sense_key):""));
   tr.appendChild(el("td",null,known(event.asc)?String(event.asc):""));
   tr.appendChild(el("td",null,known(event.ascq)?String(event.ascq):""));
   tr.appendChild(el("td",null,event.reassign_status||""));
   tr.appendChild(el("td",null,event.recovered===true?"yes":
    (event.recovered===false?"no":"")));
   tr.appendChild(el("td",null,event.unresolved===true?"yes":
    (event.unresolved===false?"no":"")));
   et.appendChild(tr)});
  box.appendChild(et)}}
function renderCorrectedPendingDefects(box,pd){
 box.appendChild(el("h4",null,"Pending-defect capability (corrected)"));
 if(!pd||typeof pd!=="object"){
  box.appendChild(el("p","note","the corrected interpretation establishes no "+
   "pending-defect observation; this is not a statement that the device "+
   "reported zero pending defects"));
  return}
 box.appendChild(kvTable([["page",pd.page],["outcome",pd.outcome],
  ["capability support",pd.support],
  ["count observed",pd.count_observed===true?"yes":
   (pd.count_observed===false?"no":"not established")],
  ["pending-defect count",pd.count_observed===true?pd.count:null]]));
 if(pd.count_observed!==true){
  box.appendChild(el("p","note","the pending-defect count was not observed, "+
   "so it is stated as unavailable - an unavailable count is never a zero count"))}
 if(known(pd.detail)){box.appendChild(el("p","note",pd.detail))}}
function renderCorrectedSelfTest(box,st,correction){
 box.appendChild(el("h4",null,"Self-test (corrected)"));
 if(!st||typeof st!=="object"){
  box.appendChild(el("p","note","the corrected interpretation establishes no "+
   "self-test observation; this is not a statement that no test was recorded"));
  return}
 box.appendChild(el("p","note","established tests: "+
  (known(st.established)?String(st.established):"not stated")+
  "; unused allocated slots: "+
  (known(st.unused_slots)?String(st.unused_slots):"not stated")+
  (known(st.slots)?"; allocated slots: "+String(st.slots):"")));
 if(known(st.detail)){box.appendChild(el("p","note",st.detail))}
 var tests=st.tests;
 if(Array.isArray(tests)&&tests.length>0){
  var tt=el("table"),head=el("tr");
  ["slot","state","test","result","class","power-on hours","first failure LBA"]
   .forEach(function(name){head.appendChild(el("th",null,name))});
  tt.appendChild(head);
  tests.forEach(function(entry){var tr=el("tr");
   tr.appendChild(el("td",null,known(entry.index)?String(entry.index):""));
   tr.appendChild(el("td",null,entry.state||""));
   tr.appendChild(el("td",null,entry.test||""));
   tr.appendChild(el("td",null,entry.result||""));
   tr.appendChild(el("td",null,entry.result_class||""));
   tr.appendChild(el("td",null,entry.power_on_hours||""));
   tr.appendChild(el("td",null,entry.lba_first_failure||""));
   tt.appendChild(tr)});
  box.appendChild(tt)}
 if(correction&&typeof correction==="object"&&
    known(correction.self_test_rows_originally_reported)){
  box.appendChild(el("p","note","the original receipt published "+
   String(correction.self_test_rows_originally_reported)+" self-test row(s); "+
   "the corrected reading lists only the established tests and counts the "+
   "empty slots separately"))}}
function renderLimitationDistinctions(box,doc){
 box.appendChild(el("h4",null,"Limitations"));
 function list(title,items,absentNote){
  box.appendChild(el("h5",null,title));
  if(!Array.isArray(items)){
   box.appendChild(el("p","note",absentNote));
   return}
  if(items.length===0){
   box.appendChild(el("p","note",
    "this interpretation states none in this category"));
   return}
  var ul=el("ul","reasons");
  items.forEach(function(item){ul.appendChild(el("li",null,String(item)))});
  box.appendChild(ul)}
 list("Acquisition limitations",doc.acquisition_limitations,
  "the interpretation does not publish an acquisition-limitations list");
 list("Historical-decoder limitations",doc.historical_decoder_limitations,
  "the interpretation does not publish a historical-decoder-limitations list");
 list("Current decoder limitations",doc.decoder_limitations,
  "the interpretation does not publish a decoder-limitations list");
 list("Remaining limitations",doc.remaining_limitations,
  "the interpretation does not publish a remaining-limitations list")}
function appendDiagnosticPanel(parent,jobId){
 var id="diag-"+jobId;
 var det=el("details");det.open=ui.open[id]===true;
 det.appendChild(el("summary",null,
  "diagnostic report - capability matrix, telemetry, scan events"));
 var body=el("div","diag-body");
 det.appendChild(body);
 /* The interpretation control and the replaceable report content live in
    **separate** containers. When both shared one node, `present()` cleared the
    node with `textContent=""` and removed the chooser `mount()` had just
    appended, so the operator could select an interpretation once and never
    switch back. The control bar now survives every report replacement. */
 var controls=el("div","diag-controls");
 det.appendChild(controls);
 var chosen=ui.diagChoice[id]==="derived"?"derived":"original";
 var page=ui.diagPage[id]||0;
 var rendered=false;
 function chooser(){
  var bar=el("div","chips");bar.setAttribute("role","group");
  bar.setAttribute("aria-label","diagnostic interpretation");
  [["original","Original receipt"],["derived","Corrected interpretation"]]
   .forEach(function(pair){
   var chip=el("button","chip",pair[1]);
   chip.setAttribute("aria-pressed",String(chosen===pair[0]));
   chip.addEventListener("click",function(){
    if(chosen===pair[0]){return}
    chosen=pair[0];ui.diagChoice[id]=chosen;
    renderControls();load(page)});
   bar.appendChild(chip)});
  return bar}
 function renderControls(){
  controls.textContent="";
  controls.appendChild(chooser())}
 function load(nextPage){
  /* Every load carries a generation. A late answer of an older generation - a
     previous page, a previous interpretation, a previous selection - is
     recognised as stale and never overwrites the current view. The panel also
     keeps the page the operator chose, so a periodic refresh does not silently
     return them to page zero. */
  page=(typeof nextPage==="number"&&nextPage>=0)?nextPage:page;
  ui.diagPage[id]=page;
  var generation=(ui.detailGen[id]||0)+1;
  ui.detailGen[id]=generation;
  var key=diagCacheKey(jobId,chosen,page);
  function present(doc){
   body.textContent="";
   if(chosen==="derived"){
    renderDerivedPanel(body,doc,jobId);
    return}
   renderDiagnosticPanel(body,doc,jobId,page,load)}
  var cached=diagCacheGet(key);
  if(cached){present(cached);return}
  body.textContent="";
  body.appendChild(el("p","note","loading the diagnostic detail..."));
  /* Page zero is the **dashboard projection** at `/diagnostics/{id}`; the
     paginated projection is `/diagnostics/{id}/events/{page}`. `/receipt` is a
     different contract - the original terminal receipt byte-for-byte - and is
     reached only through the explicit "complete original receipt" link, never by
     the projection loader. Requesting `/receipt` here handed the raw receipt to
     a renderer that expects `acquisition`, `events`, `distributions` and
     `provenance`. */
  var url="/api/v1/diagnostics/"+encodeURIComponent(jobId)+
   (chosen==="derived"?"/interpretation":
    (page>0?"/events/"+page:""));
  fetchJson(url).then(function(doc){
   if(ui.detailGen[id]!==generation){return}
   diagCachePut(key,doc,chosen==="derived",jobId);
   present(doc)}).catch(function(error){
   if(ui.detailGen[id]!==generation){return}
   body.textContent="";
   body.appendChild(el("p","note","the diagnostic detail could not be read: "+
    (error&&error.message?error.message:"unknown error")))})}
 function mount(){
  body.textContent="";
  renderControls();
  load(page)}
 det.addEventListener("toggle",function(){ui.open[id]=det.open;
  if(det.open&&!rendered){rendered=true;mount()}
  else if(det.open){load(page)}});
 if(det.open){rendered=true;mount()}
 parent.appendChild(det)}
function appendEvidenceDetail(parent,title,collection,key){
 var id="ev-"+key+"-"+title;
 var det=el("details");det.open=ui.open[id]===true;
 det.addEventListener("toggle",function(){ui.open[id]=det.open});
 det.appendChild(el("summary",null,title+" detail"));
 var chosen=selectedOf(collection);
 if(!chosen){det.appendChild(el("p","note","no "+title.toLowerCase()+
  " is attributed to this device by a stable identity"));
  parent.appendChild(det);return}
 var t=el("table");
 function row(k,v){var tr=el("tr");tr.appendChild(el("td",null,k));
  tr.appendChild(el("td",known(v)?null:"unavailable",
   known(v)?String(v):"unavailable"));t.appendChild(tr)}
 row("established evidence",establishedOf(collection)?"yes":"no");
 row("job",chosen.job_id);row("operation",chosen.operation);
 row("execution state",chosen.execution_state);
 row("media verdict",chosen.media_verdict);
 row("establishes a measurement",chosen.establishes_evidence===true?"yes":"no");
 row("evidence basis",chosen.evidence_reason);
 row("accepted against capacity",chosen.capacity_bytes);
 row("recorded registration",chosen.registration);
 row("observed",chosen.observed_at);
 row("capacity consistency",chosen.capacity_note);
 // Applicability is three-valued. A `true` is a confirmed comparable capacity;
 // an unknown applicability is **not** "yes" - it is stated as unknown rather
 // than qualifying a capacity nobody compared.
 row("applies to current capacity",
  chosen.applies_to_current_capacity===true?"yes":
   (chosen.applies_to_current_capacity===false?"no":
    "unknown - the recorded and observed capacity cannot be compared"));
 var m=chosen.measurement||{};
 row("bytes read",m.bytes_read);row("capacity",m.capacity_bytes);
 row("coverage",known(m.coverage_basis_points)?pctText(m.coverage_basis_points):"");
 row("coverage complete",m.coverage_complete===true?"yes":
  (m.coverage_complete===false?"no":""));
 row("duration",known(m.duration_ms)?durationText(m.duration_ms):"");
 row("throughput",known(m.bytes_per_second)?bytes(m.bytes_per_second)+"/s":"");
 row("thermal min",m.thermal_min_celsius);row("thermal max",m.thermal_max_celsius);
 row("thermal observations",m.thermal_observations);
 row("grown defects",m.grown_defects);
 row("grown defects relation",m.grown_defects_relation);
 row("non-medium errors baseline",m.non_medium_errors_baseline);
 row("non-medium errors",m.non_medium_errors);
 row("pending-defect capability",m.pending_defect_capability);
 row("pending defects observed",m.pending_defect_count_observed===true?"yes":"no");
 row("pending defect count",m.pending_defect_count);
 row("pending-defect outcome",m.pending_defect_outcome);
 row("non-medium error entries",known(m.non_medium_error_count)?
  String(m.non_medium_error_count):"");
 row("captured responses",known(m.command_evidence_rows)?
  String(m.command_evidence_rows):"");
 det.appendChild(t);
 if(chosen.applicability){det.appendChild(el("p","note",chosen.applicability))}
 var reasons=chosen.adverse||[];
 if(reasons.length>0){det.appendChild(el("h3",null,"Adverse observations"));
  var ul=el("ul","reasons");
  reasons.forEach(function(r){ul.appendChild(el("li",null,r))});
  det.appendChild(ul)}
 renderHistoricalEvidence(det,collection,chosen);
 parent.appendChild(det)}
function tabButtonId(name){return "detail-tab-"+name}
function tabPanelId(name){return "detail-panel-"+name}
function detailTabs(){return [
 ["overview","Overview",buildOverview],
 ["surface","Surface",buildSurface],
 ["diagnostics","Diagnostics",buildDiagnostics],
 ["evidence","Evidence",buildEvidence]]}
function historicalNote(parent){
 /* One statement, repeated in every tab that shows historical evidence, so a
    historical observation is never read as a current health measurement. */
 parent.appendChild(el("p","note","These are historical observations recorded "+
  "by earlier operations. They are not current health measurements, and this "+
  "page performed no new device observation."))}
function activateDetailTab(name){
 if(typeof ui.activateDetailTab==="function"){ui.activateDetailTab(name)}}
function closeDetail(){
 var previous=ui.selected;
 var opener=ui.opener;
 ui.selected="";ui.selectedSignature="";ui.opener=null;
 var box=document.getElementById("detail");
 if(box){box.classList.add("hidden");box.textContent=""}
 var shell=document.getElementById("shell");
 if(shell){shell.classList.remove("two")}
 renderDevices();
 restoreDetailFocus(previous,opener)}
function deviceControlSelector(key){
 return '[data-device-key="'+String(key||"").replace(/["\\]/g,"")+'"]'}
function stillConnected(node){
 /* Focusing a detached node silently leaves focus on the document body, so a
    target is usable only while it is still part of the document. */
 var current=node;
 while(current){if(current===document.body){return true}current=current.parentNode}
 return false}
function restoreDetailFocus(previous,opener){
 /* Restoration order, and nothing else:
      1. the exact control that opened the region, if it is still attached and
         still names the device that was open;
      2. that device's control in the current view, found by its **stable
         identity** - never by kernel name, which a replacement disk can
         inherit;
      3. one documented focusable fallback: the first filter control, which is a
         real button and is always present.
    A card is never a target. It is a div, so `focus()` on it silently leaves
    focus on the body: that was the defect, not a fallback. */
 var key=String(previous||"");
 var target=null;
 if(opener&&stillConnected(opener)&&
    String(opener.getAttribute("data-device-key")||"")===key){target=opener}
 if(!target&&key.length>0&&document.querySelector){
  target=document.querySelector(deviceControlSelector(key))}
 if(!target&&document.querySelector){
  target=document.querySelector("#filters .chip")}
 if(target&&target.focus){target.focus()}}
function showDevice(d){
 var box=document.getElementById("detail");
 if(!box){return}
 box.textContent="";
 box.classList.remove("hidden");
 var shell=document.getElementById("shell");
 if(shell){shell.classList.add("two")}
 var head=el("div","head");
 var title=el("div");
 title.appendChild(el("div","dev",known(d.kernel_name)?d.kernel_name:"device"));
 var ident=[d.vendor,d.model].filter(function(x){return known(x)}).join(" \u00b7 ");
 title.appendChild(el("div","sub",ident||(known(d.heading)?d.heading:
  "identity not established")));
 head.appendChild(title);
 var close=el("button","close","Close");
 close.setAttribute("type","button");
 close.setAttribute("aria-label","close the device detail region");
 close.addEventListener("click",closeDetail);
 head.appendChild(close);
 box.appendChild(head);
 var tabs=detailTabs();
 var tablist=el("div");
 tablist.setAttribute("role","tablist");
 tablist.setAttribute("aria-label","device detail sections");
 box.appendChild(tablist);
 var host=el("div");
 box.appendChild(host);
 var buttons={},panels={};
 /* Every tab's panel container exists for as long as the detail region does, so
    no tab's `aria-controls` ever names a missing element. A panel that is not
    selected stays empty and hidden: the association is satisfied by the
    container, never by preloading evidence the operator did not ask for. */
 tabs.forEach(function(entry){
  var panel=el("div");
  panel.setAttribute("role","tabpanel");
  panel.setAttribute("aria-labelledby",tabButtonId(entry[0]));
  panel.id=tabPanelId(entry[0]);
  panel.hidden=true;
  panel.tabIndex=-1;
  panels[entry[0]]=panel;
  host.appendChild(panel)});
 function selectTab(name){
  if(!buttons[name]||!panels[name]){name="overview"}
  ui.tab=name;
  Object.keys(buttons).forEach(function(key){
   var on=key===name;
   buttons[key].setAttribute("aria-selected",on?"true":"false");
   buttons[key].tabIndex=on?0:-1});
  Object.keys(panels).forEach(function(key){
   var on=key===name;
   panels[key].hidden=!on;
   panels[key].tabIndex=on?0:-1});
  var panel=panels[name];
  panel.textContent="";
  var entry=null;
  for(var i=0;i<tabs.length;i++){if(tabs[i][0]===name){entry=tabs[i]}}
  if(entry){entry[2](panel,d)}}
 ui.activateDetailTab=selectTab;
 function moveTo(event,index){
  var next=null,key=event.key;
  if(key==="ArrowRight"||key==="Right"){next=(index+1)%tabs.length}
  else if(key==="ArrowLeft"||key==="Left"){next=(index-1+tabs.length)%tabs.length}
  else if(key==="Home"){next=0}
  else if(key==="End"){next=tabs.length-1}
  if(next===null){return}
  event.preventDefault();
  var name=tabs[next][0];
  selectTab(name);
  if(buttons[name]&&buttons[name].focus){buttons[name].focus()}}
 tabs.forEach(function(entry,index){
  var name=entry[0];
  var b=el("button",null,entry[1]);
  b.setAttribute("type","button");
  b.setAttribute("role","tab");
  b.id=tabButtonId(name);
  b.setAttribute("aria-controls",tabPanelId(name));
  b.setAttribute("data-focus-key","tab:"+name);
  b.addEventListener("click",function(){selectTab(name)});
  b.addEventListener("keydown",function(event){moveTo(event,index)});
  buttons[name]=b;
  tablist.appendChild(b)});
 selectTab(ui.tab||"overview")}
function diagnosticDimensionsOf(chosen){
 /* The dimension block the receipt itself states. A dimension the receipt does
    not state is absent: it is never complete and never zero. */
 return (chosen&&chosen.diagnostic_dimensions)||{}}
function diagnosticEvidenceState(chosen){
 /* Diagnostic completeness is a fact the receipt itself states, in its own
    `assessment.completeness`. It is not the background-scan evidence state,
    which describes one page of one result and has its own row, and it is not
    the retention of captured bytes, which is a separate dimension with its own
    row. A receipt that states no completeness supplies no state: the row reads
    unavailable rather than silently establishing the diagnostic, because an
    operation that could not obtain the evidence it needed has not established
    that the diagnostics are complete. */
 if(!chosen||chosen.establishes_evidence!==true){return null}
 var state=diagnosticDimensionsOf(chosen).diagnostic_completeness;
 if(!known(state)){return null}
 if(String(state)==="complete"){return "Established"}
 /* `humanLabel` already renders "partial" as the very phrase this row uses, so
    the label is not wrapped inside itself: "Partial evidence (Partial evidence)"
    would tell the operator nothing and read like a defect. */
 var label=humanLabel(state);
 return label.indexOf("Partial evidence")===0?label:
  ("Partial evidence ("+label+")")}
function evidenceRetentionText(chosen){
 /* Retention completeness: how much of the declared capture was retained. It
    states nothing about whether the questions were answered, so it is never
    merged into, or substituted for, the diagnostic completeness row. */
 if(!chosen||chosen.establishes_evidence!==true){return null}
 var retention=diagnosticDimensionsOf(chosen).evidence_retention_completeness;
 return known(retention)?humanLabel(retention):null}
function questionRosterText(chosen){
 /* Four different populations, stated separately:
      * the logical questions the profile planned, and the ones the run reached;
      * the transport commands that carried them, which may outnumber the
        questions because one question can take several commands;
      * the length-driven acquisition expansions;
      * the observations that actually measured something.
    A command is not a question and a captured response is not a measured
    quantity, so no figure here is derived from another. A count the receipt
    does not state is omitted rather than shown as zero. */
 if(!chosen||chosen.establishes_evidence!==true){return null}
 var dims=diagnosticDimensionsOf(chosen);
 var counts=chosen.evidence_counts||{};
 var parts=[];
 if(known(dims.planned_questions)){
  parts.push(String(dims.planned_questions)+" planned question(s)")}
 if(known(dims.attempted_questions)){
  parts.push(String(dims.attempted_questions)+" attempted")}
 var issued=known(dims.issued_commands)?dims.issued_commands:
  (known(counts.issued_commands)?counts.issued_commands:null);
 if(known(issued)){parts.push(String(issued)+" transport command(s) issued")}
 if(known(dims.acquisition_expansions)){
  parts.push(String(dims.acquisition_expansions)+" acquisition expansion(s)")}
 if(known(counts.established_measurements)){
  parts.push(String(counts.established_measurements)+
   " measured observation(s)")}
 return parts.length>0?parts.join(", "):null}
function backgroundScanText(chosen){
 /* The background-scan evidence state, presented as what it is: the state of
    one captured results page. Traffic to this row must never be read as the
    media verdict or as general diagnostic completeness. */
 if(!chosen||chosen.establishes_evidence!==true){return null}
 var scan=measurementOf(chosen).background_scan||{};
 return known(scan.evidence_state)?humanLabel(scan.evidence_state):null}
function appendDeviceOperations(parent,d){
 /* The history is the service's validated association, not a number
    comparison: an operation recorded against another disk that has since
    taken this number is listed separately and truthfully. */
 var history=lastJobs.filter(function(j){return associatedWith(j,d)});
 parent.appendChild(el("h3",null,"Operation history"));
 if(history.length===0){parent.appendChild(el("p","note",
   "no operation is attributed to this device by a stable identity"))}
 else{var ht=el("table");history.forEach(function(j){var tr=el("tr");
   tr.appendChild(el("td",null,j.created_at||""));
   tr.appendChild(el("td",null,j.job_id+" ["+humanLabel(j.state)+"]"+
    (known(j.state_reason)?" - "+j.state_reason:"")));
   ht.appendChild(tr)});parent.appendChild(ht)}
 var replaced=lastJobs.filter(function(j){var o=observedOf(j);
   return o.association==="identity_conflict"&&o.key===d.key});
 if(replaced.length>0){
   parent.appendChild(el("h3",null,
    "Operations recorded against another disk at this number"));
   var rt=el("table");replaced.forEach(function(j){var tr=el("tr");
    tr.appendChild(el("td",null,j.created_at||""));
    tr.appendChild(el("td",null,j.job_id+" ["+humanLabel(j.state)+"] - "+
     (observedOf(j).reason||"the identity does not match this device")));
    rt.appendChild(tr)});parent.appendChild(rt)}}
function buildOverview(panel,d){
 var surface=(d.evidence||{}).surface;
 var diagnostic=(d.evidence||{}).diagnostic;
 var chosen=selectedOf(surface);
 var m=measurementOf(chosen);
 var established=establishedOf(surface);
 historicalNote(panel);
 var rows=[];
 rows.push(["Surface coverage",(established&&known(m.coverage_basis_points))?
  pctText(m.coverage_basis_points):null]);
 /* The verdict is its own row. Coverage describes how much was read; the
    verdict describes what that reading supports. They are never merged, and a
    full coverage figure is not a clean bill of health. */
 rows.push(["Media verdict",(established&&known(chosen.media_verdict))?
  humanLabel(chosen.media_verdict):null]);
 rows.push(["Historical temperature range",
  (known(m.thermal_min_celsius)&&known(m.thermal_max_celsius))?
   (m.thermal_min_celsius+"\u2013"+m.thermal_max_celsius+" \u00b0C"+
    (known(m.thermal_observations)?" over "+String(m.thermal_observations)+
     " observations":"")):null]);
 rows.push(["Grown defects",(established&&known(m.grown_defects))?
  (m.grown_defects+(known(m.grown_defects_relation)?
   " ("+m.grown_defects_relation+")":"")):null]);
 rows.push(["Non-medium errors",(established&&known(m.non_medium_errors))?
  ((known(m.non_medium_errors_baseline)?m.non_medium_errors_baseline+
    " \u2192 ":"")+m.non_medium_errors):null]);
 rows.push(["Pending-defect count",
  (m.pending_defect_count_observed===true)?m.pending_defect_count:null]);
 var diagnosticChosen=selectedOf(diagnostic);
 /* The dimensions below are separate facts and are never collapsed:
      * the execution disposition states how the operation ended;
      * the diagnostic evidence state states how much of the acquisition was
        retained;
      * the question roster states the logical questions and the commands that
        carried them;
      * the background-scan state describes one captured results page;
      * the media verdict states what the surface reading supports.
    A truncated background page is not "the diagnostic is incomplete", and the
    background-scan state is not a media verdict. */
 rows.push(["Execution disposition",(diagnosticChosen&&
  known(diagnosticChosen.execution_state))?
  humanLabel(diagnosticChosen.execution_state):null]);
 rows.push(["Diagnostic evidence",diagnosticEvidenceState(diagnosticChosen)]);
 rows.push(["Question roster",questionRosterText(diagnosticChosen)]);
 rows.push(["Background-scan acquisition",backgroundScanText(diagnosticChosen)]);
 /* Retention completeness is its own row: a truncated capture states how much
    was retained, not whether the diagnostics were complete. */
 rows.push(["Evidence retention",evidenceRetentionText(diagnosticChosen)]);
 rows.push(["Evidence origin",(established||establishedOf(diagnostic))?
  "Historical observation":null]);
 rows.push(["Current operation",known(d.job_id)?
  (humanLabel(d.operation)||d.operation):null]);
 rows.push(["Primary attention reason",(d.needs_attention===true)?
  (humanText((d.attention_reasons||[])[0])||
   "the service marks this device as needing attention"):null]);
 panel.appendChild(kvTable(rows));
 if(established&&known(m.pending_defect_capability)&&
    m.pending_defect_capability!=="observed"){
  panel.appendChild(el("p","note","The pending-defect subpage was "+
   humanLabel(m.pending_defect_capability)+
   (known(m.pending_defect_capability_note)?": "+
    m.pending_defect_capability_note:"")+". That limits how completely the "+
   "assessment can be stated; it does not by itself establish a media failure."))}
 if(d.needs_attention===true){
  var reasons=d.attention_reasons||[];
  panel.appendChild(el("h3",null,"Attention reasons"));
  if(reasons.length===0){panel.appendChild(el("p","note",
   "the service marks this device as needing attention"))}
  else{var ul=el("ul","reasons");
   reasons.forEach(function(r){ul.appendChild(el("li",null,humanText(r)))});
   panel.appendChild(ul)}}
 if(known(d.job_id)){
  var line=el("p","note");
  line.appendChild(el("span",null,"running operation: "));
  var link=el("span","link",(humanLabel(d.operation)||d.operation||
   "operation")+" \u2014 open");
  link.setAttribute("role","button");
  link.addEventListener("click",function(){focusOperation(d.job_id)});
  line.appendChild(link);
  panel.appendChild(line)}
 appendDeviceOperations(panel,d)}
function buildSurface(panel,d){
 var collection=(d.evidence||{}).surface;
 var chosen=selectedOf(collection);
 historicalNote(panel);
 if(!establishedOf(collection)){
  panel.appendChild(el("p","note",(chosen&&known(chosen.job_id))?
   ("the latest surface attempt is "+humanLabel(chosen.execution_state||"")+
    ", and it established no surface observation"):
   "no surface observation is attributed to this device by a stable identity"));
  return}
 var m=measurementOf(chosen);
 panel.appendChild(kvTable([
  ["execution",humanLabel(chosen.execution_state)],
  ["covered bytes",known(m.bytes_read)?exactBytesText(m.bytes_read):null],
  ["capacity",known(m.capacity_bytes)?exactBytesText(m.capacity_bytes):null],
  ["coverage",known(m.coverage_basis_points)?pctText(m.coverage_basis_points):null],
  ["coverage complete",m.coverage_complete===true?"yes":
   (m.coverage_complete===false?"no":null)],
  ["duration",known(m.duration_ms)?durationText(m.duration_ms):null],
  ["throughput",known(m.bytes_per_second)?bytes(m.bytes_per_second)+"/s":null],
  ["transfers",m.transfers],
  ["thermal minimum",known(m.thermal_min_celsius)?
   m.thermal_min_celsius+" \u00b0C":null],
  ["thermal maximum",known(m.thermal_max_celsius)?
   m.thermal_max_celsius+" \u00b0C":null],
  ["thermal observations",m.thermal_observations],
  ["thermal approved limit",known(m.thermal_approved_limit_celsius)?
   m.thermal_approved_limit_celsius+" \u00b0C":null],
  ["grown defects",known(m.grown_defects)?
   (m.grown_defects+(known(m.grown_defects_relation)?
    " ("+m.grown_defects_relation+")":"")):null],
  ["non-medium errors",known(m.non_medium_errors)?
   ((known(m.non_medium_errors_baseline)?m.non_medium_errors_baseline+" \u2192 ":"")+
    m.non_medium_errors):null],
  ["media verdict",known(chosen.media_verdict)?humanLabel(chosen.media_verdict):null],
  ["observed",chosen.observed_at]]));
 /* Coverage and the verdict are two independent facts and are never merged
    into one figure: a full coverage bar is a complete read, not a clean bill
    of health. */
 panel.appendChild(el("p","note","Coverage describes how much of the surface "+
  "was read; the media verdict describes what that reading supports. Full "+
  "coverage does not change the verdict."));
 panel.appendChild(el("h3",null,"Original receipt"));
 /* The compact projection deliberately carries only the measurements a card
    renders. `direct_io`, the requested extent and the checkpoint publication
    are published by the receipt alone, so they are read from the immutable
    original receipt rather than reported as absent evidence. */
 panel.appendChild(el("p","note","The compact projection does not carry every "+
  "field of the receipt. The values below are read from the immutable original "+
  "receipt through the existing bounded endpoint. A field the projection omits "+
  "is not a field the receipt lacks."));
 var receiptHost=el("div","surface-receipt");
 panel.appendChild(receiptHost);
 mountSurfaceReceipt(receiptHost,chosen.job_id);
 panel.appendChild(el("h3",null,"Reason codes"));
 var adverse=chosen.adverse||[];
 if(adverse.length===0){panel.appendChild(el("p","note",
  "the receipt states no adverse reason code"))}
 else{var ul=el("ul","reasons");
  adverse.forEach(function(r){ul.appendChild(el("li",null,humanText(r)))});
  panel.appendChild(ul)}}
function renderSurfaceReceipt(host,doc,jobId){
 /* Every value is read from the receipt itself. A member the receipt does not
    publish is stated as unavailable; it is never filled from a different
    document, from an unchanged SMART counter or from the device capacity. */
 if(!receiptNamesJob(doc,jobId)){
  host.appendChild(el("p","note","the response does not identify "+jobId+
   " as the operation it describes, so it is not presented against this device"));
  return}
 var coverage=objectOf(doc,"coverage");
 var checkpoint=objectOf(doc,"checkpoint_publication");
 var requested=receiptExact(coverage,"bytes_requested");
 var capacity=receiptExact(coverage,"capacity_bytes");
 var covered=receiptExact(checkpoint,"covered_bytes");
 var digest=publicationDigestOf(doc);
 var readerErrors=(coverage===null)?null:coverage.reader_errors;
 host.appendChild(kvTable([
  ["requested bytes",known(requested)?exactBytesText(requested):null],
  ["capacity stated by the receipt",known(capacity)?exactBytesText(capacity):null],
  ["direct I/O",directIoText(coverage.direct_io)],
  ["reader errors",readerErrorText(readerErrors)],
  ["checkpoint covered bytes",known(covered)?exactBytesText(covered):null],
  ["checkpoint coverage source",known(checkpoint.coverage_source)?
   String(checkpoint.coverage_source):null],
  ["checkpoint publication digest",known(digest)?digest:null],
  ["receipt verdict",known(doc.verdict)?String(doc.verdict):null],
  ["receipt stage",known(doc.stage)?String(doc.stage):null]]));
 /* The requested extent and the device capacity are independent facts. A
    request smaller than the capacity is shown as the request it was. */
 if(known(requested)&&known(capacity)&&requested!==capacity){
  host.appendChild(el("p","note","The operation requested "+exactBytesText(requested)+
   " of a "+exactBytesText(capacity)+" device. The requested extent is shown as "+
   "itself; it is not replaced by the capacity."))}
 /* A checkpoint publication without its digest is an unverified claim of
    durability, not an established one, and no digest is reconstructed for it. */
 if(!known(digest)){
  host.appendChild(el("p","note","The receipt records a checkpoint publication "+
   "without publishing its digest, so acknowledged durability is not established "+
   "from it."))}
 if(coverage.direct_io!==true&&coverage.direct_io!==false){
  host.appendChild(el("p","note","This receipt states no direct-I/O mode, so the "+
   "mode is unavailable rather than assumed."))}}
function mountSurfaceReceipt(host,jobId){
 /* The receipt is immutable once published, so it is fetched once. A late
    answer for a previous selection is rejected by the generation guard: a
    response that arrives after the operator selected another device can never
    be rendered against the current one. */
 var generation=(ui.surfaceGen||0)+1;
 ui.surfaceGen=generation;
 function present(doc){
  if(ui.surfaceGen!==generation){return}
  host.textContent="";
  renderSurfaceReceipt(host,doc,jobId)}
 var cached=receiptCacheGet(jobId);
 if(cached){present(cached);return}
 host.appendChild(el("p","note","reading the original receipt\u2026"));
 fetchJson("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/receipt")
  .then(function(doc){
   if(ui.surfaceGen!==generation){return}
   receiptCachePut(jobId,doc);
   present(doc)})
  .catch(function(error){
   if(ui.surfaceGen!==generation){return}
   host.textContent="";
   host.appendChild(el("p","note","the original receipt could not be read: "+
    (error&&error.message?error.message:"unknown error")+
    ". The values above are the compact projection; the receipt-backed values "+
    "are not shown."));
   var retry=el("button","chip","retry the original receipt");
   retry.setAttribute("type","button");
   retry.addEventListener("click",function(){
    host.textContent="";
    mountSurfaceReceipt(host,jobId)});
   host.appendChild(retry)})}
function mountCorrected(box,jobId){
 /* The corrected interpretation is derived evidence. It is fetched through the
    existing bounded endpoint and the existing positive-admission cache, and a
    late answer for a previous job cannot replace the panel. */
 var generation=(ui.correctedGen||0)+1;
 ui.correctedGen=generation;
 var key=diagCacheKey(jobId,"derived",0);
 function present(doc){
  if(ui.correctedGen!==generation){return}
  box.textContent="";
  renderDerivedPanel(box,doc,jobId)}
 var cached=diagCacheGet(key);
 if(cached){present(cached);return}
 box.appendChild(el("p","note","loading the corrected interpretation\u2026"));
 fetchJson("/api/v1/diagnostics/"+encodeURIComponent(jobId)+"/interpretation")
  .then(function(doc){
   if(ui.correctedGen!==generation){return}
   diagCachePut(key,doc,true,jobId);
   present(doc)})
  .catch(function(error){
   if(ui.correctedGen!==generation){return}
   box.textContent="";
   box.appendChild(el("p","note","the corrected interpretation could not be "+
    "read: "+(error&&error.message?error.message:"unknown error")))})}
function buildDiagnostics(panel,d){
 var collection=(d.evidence||{}).diagnostic;
 var chosen=selectedOf(collection);
 historicalNote(panel);
 panel.appendChild(el("h3",null,
  "As acquired \u2014 original classification"));
 if(!establishedOf(collection)){
  panel.appendChild(el("p","note",(chosen&&known(chosen.job_id))?
   ("the latest diagnostic attempt is "+humanLabel(chosen.execution_state||"")+
    ", and it established no diagnostic observation"):
   "no diagnostic observation is attributed to this device"))}
 else{
  var m=measurementOf(chosen);
  var scan=m.background_scan||{};
  panel.appendChild(kvTable([
   ["execution",humanLabel(chosen.execution_state)],
   ["evidence completeness",known(scan.evidence_state)?
    humanLabel(scan.evidence_state):null],
   ["pending-defect capability",known(m.pending_defect_capability)?
    humanLabel(m.pending_defect_capability):null],
   ["pending-defect count",
    m.pending_defect_count_observed===true?m.pending_defect_count:null],
   ["background events",scan.event_count],
   ["background captured bytes",scan.captured_bytes],
   ["background declared bytes",scan.declared_total_bytes],
   ["accumulated power on",known(scan.accumulated_power_on_hours)?
    String(scan.accumulated_power_on_hours)+" h":null]]));
  if(known(m.pending_defect_detail)){
   panel.appendChild(el("p","note","Pending-defect detail: "+
    humanText(m.pending_defect_detail)))}
  if(known(scan.acquisition_scope)){
   panel.appendChild(el("p","note",scan.acquisition_scope))}
  panel.appendChild(el("p","note","Background-scan acquisition describes how "+
   "much of the results page was retrieved. It is not surface coverage, and it "+
   "never states how much of the medium has been read."))}
 var jobId=(chosen&&known(chosen.job_id))?chosen.job_id:"";
 panel.appendChild(el("h3",null,"Corrected offline interpretation"));
 if(!jobId){
  panel.appendChild(el("p","note","no diagnostic job is attributed to this "+
   "device, so there is no corrected interpretation to present"));
  return}
 panel.appendChild(el("p","note","The corrected reading below is derived "+
  "offline from the bytes the original acquisition captured. It is distinct "+
  "from the original classification above, it is not a new physical "+
  "observation, and it forms no new media verdict."));
 var corrected=el("div","corrected");
 panel.appendChild(corrected);
 mountCorrected(corrected,jobId);
 /* The full diagnostic report is mounted **here**. It carries the capability
    matrix, the lifetime telemetry, the self-test history, the informational
    exceptions, the background-scan history, the address and operating-time
    distributions, the bounded event table and the complete original receipt.
    Its former invocation disappeared with the detail redesign, which left
    these capabilities built but unreachable from every tab: the panel existed
    and nothing opened it. */
 appendDiagnosticPanel(panel,jobId);
 var back=el("button","open","View original acquisition evidence");
 back.setAttribute("type","button");
 back.addEventListener("click",function(){activateDetailTab("evidence")});
 panel.appendChild(back)}
function buildEvidence(panel,d){
 var surface=(d.evidence||{}).surface;
 var diagnostic=(d.evidence||{}).diagnostic;
 var sChosen=selectedOf(surface);
 var dChosen=selectedOf(diagnostic);
 var jobId="";
 if(dChosen&&known(dChosen.job_id)){jobId=dChosen.job_id}
 else if(sChosen&&known(sChosen.job_id)){jobId=sChosen.job_id}
 panel.appendChild(el("h3",null,"Provenance"));
 panel.appendChild(kvTable([
  ["stable device identity",d.selection_identity||d.wwn],
  ["world-wide name",d.wwn],
  ["serial",d.serial],
  ["vendor",d.vendor],
  ["model",d.model],
  ["kernel identity",known(d.kernel_name)?
   (d.kernel_name+(known(d.key)?" ("+d.key+")":"")):null],
  ["registration",d.registration],
  ["identity confidence",d.identity_confidence],
  ["historical job identity",known(jobId)?jobId:null],
  ["surface accepted",sChosen?sChosen.accepted_at:null],
  ["surface observed",sChosen?sChosen.observed_at:null],
  ["diagnostic observed",dChosen?dChosen.observed_at:null],
  ["applies to current capacity",sChosen?
   (sChosen.applies_to_current_capacity===true?"yes":
    (sChosen.applies_to_current_capacity===false?"no":
     "unknown - the recorded and observed capacity cannot be compared")):null],
  ["registration consistency",sChosen?sChosen.registration_consistency:null]]));
 panel.appendChild(el("p","note","Raw enum values and the full technical detail "+
  "remain available below. They are deliberately not translated here, so the "+
  "operator can always read the exact value the service published."));
 appendEvidenceDetail(panel,"Surface evidence",surface,"surface");
 appendEvidenceDetail(panel,"Diagnostic evidence",diagnostic,"diagnostic");
 if(known(jobId)){
  panel.appendChild(el("h3",null,"Corrected interpretation provenance"));
  panel.appendChild(el("p","note","The original receipt digest, the decoder "+
   "identity and asserted commit, the interpretation instant and the "+
   "applicability limitations are published by the corrected interpretation "+
   "itself and are opened here rather than restated."));
  var open=el("button","open","Open corrected interpretation provenance");
  open.setAttribute("type","button");
  open.addEventListener("click",function(){openCorrectedInterpretation(jobId)});
  panel.appendChild(open)}
 panel.appendChild(el("h3",null,"Bounded raw evidence"));
 panel.appendChild(el("p","note","Raw documents are retrieved through the "+
  "existing bounded endpoints (/api/v1/diagnostics/<job>/receipt and "+
  "/api/v1/diagnostics/<job>/events/<page>). The dashboard never fetches an "+
  "unbounded document and never renders device-supplied text as markup."))}
function selectDevice(key){
 var active=document.activeElement;
 /* The invoking control is remembered together with the identity it names. A
    control that names a different device is not this device's opener, so it is
    not restored as if it were. */
 ui.opener=(active&&active.getAttribute&&
  String(active.getAttribute("data-device-key")||"")===String(key))?active:null;
 ui.selected=key;
 var match=null;
 lastDevices.forEach(function(d){if(selectKeyOf(d)===key){match=d}});
 /* A transient key is remembered together with the consistency attributes the
    service published for the disk it pointed at, so a replacement at the same
    number cannot inherit the selection. A confirmed stable identity needs no
    such record: it is the association authority itself. */
 ui.selectedSignature=match?transientSignature(match):"";
 renderDevices();
 if(match){showDevice(match)}else{
  var box=document.getElementById("detail");
  box.classList.add("hidden");box.textContent=""}}
function renderDetail(){
 if(!ui.selected){return}
 var match=null;
 lastDevices.forEach(function(d){if(selectKeyOf(d)===ui.selected){match=d}});
 var box=document.getElementById("detail");
 if(!match){
  /* The selected disk is gone: its stale detail is cleared and the operator is
     told the truth rather than shown a panel that no longer describes anything
     on this host. The selection itself is kept, so a disk that returns with the
     same stable identity is re-displayed. */
  ui.selected="";ui.selectedSignature="";
  if(box){box.classList.add("hidden");box.textContent=""}
  return}
 if(ui.selected.indexOf("transient:")===0){
  /* A transient selection survives only when the service published a
     distinguishing signature that is unchanged. An insufficient signature (the
     empty string) never confirms it: replacement cannot be excluded, so the
     selection is dropped rather than silently describing another disk. */
  var sig=transientSignature(match);
  if(sig===""||sig!==ui.selectedSignature){
   ui.selected="";ui.selectedSignature="";
   if(box){box.classList.add("hidden");box.textContent=""}
   return}}
 showDevice(match)}
function terminalState(state){
 return ["refused","succeeded","completed","failed","cancelled","abandoned",
  "unresolved","recovery_required"].indexOf(state)>=0}
function operationCard(j){
 var active=!terminalState(j.state);
 var card=el("div","op "+(active?"active":"terminal")+
  (j.state==="failed"||j.state==="refused"?" failed":""));
 card.id=operationCardId(j.job_id);
 var o=observedOf(j),heading=(j.device&&j.device.heading)||"";
 var head=el("div","head"),left=el("div");
 /* The primary heading is the device identity: its kernel name, its
    vendor and its model. When no stable identity ties the operation to a
    card, the heading says what the record states and the note says why. */
 left.appendChild(el("div","title",known(heading)?heading:
  (o.present===true&&known(o.kernel_name)?o.kernel_name:
   "device identity unavailable")));
 left.appendChild(el("div","opname",
  j.operation+" - "+j.state+" - "+j.job_id));
 head.appendChild(left);
 head.appendChild(el("span","pill "+(active?"warn":
  (j.state==="failed"||j.state==="refused"?"bad":"ok")),j.state));
 card.appendChild(head);
 if(o.association!=="identity_confirmed"&&known(o.reason)){
  card.appendChild(el("p","note","not attributed to a disk card: "+o.reason))}
 else if(known(o.registration_note)){
  card.appendChild(el("p","note",o.registration_note))}
 var row=el("div","row");row.appendChild(el("span",null,"disk"));
 if(o.present===true&&known(o.key)){
  var link=el("span","link",(known(o.kernel_name)?o.kernel_name:o.key)+
   " - open");
  link.addEventListener("click",function(){focusDevice(o.key)});
  row.appendChild(link)}
 else{row.appendChild(el("b","unavailable","unavailable"))}
 card.appendChild(row);
 /* The full identity of the device the operation names, then the coverage:
    the validated terminal coverage for a finished run, the one indexed
    observation for an active one. The execution disposition and the media
    verdict are separate facts and are shown as such. */
 appendOperationIdentity(card,j);
 appendProgress(card,progressFor(j),j.state);
 value(card,"execution",executionState(j),
  "neither the terminal receipt nor the periodic progress states an " &
  "execution state");
 appendTelemetry(card,j);
 appendCheckpoint(card,j);
 value(card,"media verdict",j.terminal&&j.terminal.published?
  j.terminal.verdict:null,
  "the terminal receipt of this operation has not been published");
 if(known(j.state_reason)){card.appendChild(el("p","note",j.state_reason))}
 return card}
var RECENT_WINDOW_MS=900000;
function stampOf(j){return String((j&&(j.terminal_at||j.updated_at))||"")}
function timeOf(text){var t=Date.parse(text);return isFinite(t)?t:null}
function groupJobs(jobs,observedAt){
 var active=[],terminal=[];
 jobs.forEach(function(j){(terminalState(j.state)?terminal:active).push(j)});
 terminal.sort(function(a,b){return stampOf(b).localeCompare(stampOf(a))});
 /* The recent window is measured from the observation instant, never from the
    newest terminal stamp: anchoring on the newest operation would make every
    operation recent forever and leave the historical list permanently empty. */
 var anchor=timeOf(observedAt);
 if(anchor===null){
  terminal.forEach(function(j){var t=timeOf(stampOf(j));
   if(t!==null&&(anchor===null||t>anchor)){anchor=t}})}
 var recent=[],history=[];
 terminal.forEach(function(j){
  var t=timeOf(stampOf(j));
  if(anchor!==null&&t!==null&&(anchor-t)<=RECENT_WINDOW_MS&&recent.length<6){
   recent.push(j)}else{history.push(j)}});
 return {active:active,recent:recent,history:history}}
function renderJobs(doc){
 /* Every operation is rendered from the one presentation indexed for its job,
    so the operation card, the disk card and the execution state agree. */
 var jobs=[],listed=(doc&&doc.jobs)||[];
 listed.forEach(function(j){jobs.push(presentationFor(j.job_id)||j)});
 lastJobs=jobs;
 var groups=groupJobs(jobs,(doc&&doc.observed_at)||null);
 document.getElementById("jobs-pill").textContent=
  groups.active.length+" active / "+jobs.length+" total";
 document.getElementById("operations-note").textContent=groups.active.length===0?
  "no operation is active; completed operations are listed below":
  "ordered newest first; each operation links to its disk card";
 document.getElementById("recent-note").textContent=groups.recent.length===0?
  "no operation completed within the recent window":
  "completed recently; a short-lived diagnostic stays visible here";
 var box=document.getElementById("active-jobs");box.textContent="";
 groups.active.forEach(function(j){box.appendChild(operationCard(j))});
 var rbox=document.getElementById("recent-jobs");rbox.textContent="";
 groups.recent.forEach(function(j){rbox.appendChild(operationCard(j))});
 var hbox=document.getElementById("history-jobs");hbox.textContent="";
 groups.history.forEach(function(j){hbox.appendChild(operationCard(j))});
 document.getElementById("history-summary").textContent=
  "historical operations ("+groups.history.length+")"}
function fetchJson(url){return fetch(url,{cache:"no-store"}).then(function(r){
 if(!r.ok){throw new Error(url+" returned "+r.status)}return r.json()})}
function refreshStatus(s,error){
 var pill=document.getElementById("status-pill");
 if(error){pill.textContent="unreachable";pill.className="pill bad";return}
 pill.textContent=s.status==="running"?"service running":"service "+s.status;
 pill.className="pill "+(s.status==="running"?"ok":"bad");
 document.getElementById("stamp").textContent=s.observed_at||"-";
 document.getElementById("inventory-pill").textContent=
  "inventory "+(s.inventory_complete?"complete":"incomplete");
 /* The header states what the service itself reported about the executable it
    is running and the instance it is serving from. Neither is inferred from
    the port number, and neither is presented as the inventory it serves: the
    live service state, the copied inventory and the historical receipts are
    three different things and the header keeps them apart. */
 var src=(s&&s.source)||{};
 var sourcePill=document.getElementById("source-pill");
 if(sourcePill){
  var commit=known(src.commit)?String(src.commit).slice(0,10):"";
  sourcePill.textContent="source "+(commit||"unreported")+
   (known(src.build_variant)?" \u00b7 "+src.build_variant:"")}
 var instPill=document.getElementById("candidate-pill");
 if(instPill){
  var paths=(s&&s.paths)||{};
  instPill.textContent="instance "+(known(paths.dashboard)?
   String(paths.dashboard):"unreported");
  instPill.setAttribute("title","state directory "+
   String(paths.state_directory||"unreported")+"; executable "+
   String((s&&s.executable&&s.executable.path)||"unreported"))}
 var hd=document.getElementById("hdr-devices");
 if(hd&&known(s.device_count)){hd.textContent=String(s.device_count)}
 var ha=document.getElementById("hdr-active");
 if(ha&&s.active_job_count!==undefined&&s.active_job_count!==null){
  ha.textContent=String(s.active_job_count)}}
var refreshGeneration=0,refreshing=false,refreshWatchdog=null;
function focusSignature(){
 /* What the operator was on, expressed as the control's stable focus key. An
    element without a key contributes nothing: the refresh then leaves focus
    where the browser puts it rather than guessing at an equivalent. */
 var active=document.activeElement;
 if(!active||!active.getAttribute){return ""}
 var key=active.getAttribute("data-focus-key");
 return key===null?"":String(key)}
function restoreFocusSignature(signature){
 if(!signature||signature.length===0||!document.querySelector){return}
 /* A signature is captured **before** the rebuild, so it records a decision the
    operator made before the request was in flight. If focus now sits on a
    different keyed control, the operator made a later decision during the
    refresh and that decision wins: re-applying the stale key would undo an
    action taken after the refresh began. A focus that has left the region
    entirely is likewise not reclaimed. Only an unchanged decision is restored,
    and only to a control that exists in the **current** view. */
 var active=document.activeElement;
 var currentKey=(active&&active.getAttribute)?
  String(active.getAttribute("data-focus-key")||""):"";
 if(currentKey!==signature){return}
 /* Only a control that exists in the **current** view can be restored. A key
    with no surviving equivalent is not invented: focus stays where it is. */
 var target=document.querySelector('[data-focus-key="'+signature+'"]');
 if(target&&target.focus){target.focus()}}
function refresh(){
 /* ---- single flight ------------------------------------------------------
    A refresh that begins while one is still in flight is dropped. Without
    that exclusion a slow earlier request can finish after a newer one and
    overwrite the newer observation with an older one. */
 if(refreshing){return}
 var generation=++refreshGeneration;
 /* The refresh replaces the inventory and, when a device is open, the detail
    region too. What the operator was on is expressed as a focus key before the
    rebuild and re-applied after it. */
 var signature=focusSignature();
 refreshing=true;
 /* A request that never settles must not freeze the dashboard for ever: the
    watchdog abandons it and advances the generation, so a late answer of an
    abandoned request is recognised as stale below and is not applied. */
 refreshWatchdog=setTimeout(function(){
  refreshing=false;refreshWatchdog=null;refreshGeneration++},15000);
 /* The status, the inventory and the registry are fetched **once**, in one
    generation, and rendered from one index of whole job presentations. One
    endpoint therefore cannot report an active job while another reports its
    terminal receipt on the same screen. */
 Promise.all([fetchJson("/api/v1/status"),fetchJson("/api/v1/devices"),
              fetchJson("/api/v1/jobs")])
  .then(function(documents){
   if(generation!==refreshGeneration){return}
   clearTimeout(refreshWatchdog);refreshWatchdog=null;refreshing=false;
   var status=documents[0],devices=documents[1],jobs=documents[2],views=[];
   (devices.devices||[]).forEach(function(d){
    if(known(d.job_id)&&d.job){views.push(d.job)}});
   (jobs.jobs||[]).forEach(function(j){views.push(j)});
   indexPresentations(views);
   refreshStatus(status,null);renderDevices(devices);renderJobs(jobs);
   renderDetail();restoreFocusSignature(signature)},
   function(){
    if(generation!==refreshGeneration){return}
    clearTimeout(refreshWatchdog);refreshWatchdog=null;refreshing=false;
    refreshStatus(null,true)})}
bindFilters();refresh();setInterval(refresh,3000);
</script></body></html>
"""

func surfaceOperationNamesJson(): string =
  ## The closed surface-operation vocabulary, serialized for the document.
  ##
  ## Taken from `state.SurfaceOperationNames`, the authority the service itself
  ## classifies an operation's evidence family with. Substituting it at compile
  ## time means the browser admits a receipt into the surface family using the
  ## server's vocabulary rather than a second copy that could drift from it -
  ## and it never has to invent a media evaluator of its own.
  result = "["
  for index, name in SurfaceOperationNames:
    if index > 0:
      result.add ","
    result.add "\"" & name & "\""
  result.add "]"

const DashboardHtml* = DashboardTemplate
  .replace("{{STYLESHEET}}", DashboardStyle)
  .replace("{{TRANSPORT_BADGE_CLASSES}}", transportBadgeTable())
  .replace("{{SURFACE_OPERATION_NAMES}}", surfaceOperationNamesJson())
  ## The served document.
  ##
  ## The badge table is substituted at compile time, so the document carries
  ## the mapping that `transportBadgeClass` derives rather than a second copy
  ## of it that could drift from this one.
