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
<style>
:root{--bg:#0d1117;--panel:#161b22;--line:#30363d;--text:#c9d1d9;
--dim:#8b949e;--ok:#3fb950;--warn:#d29922;--bad:#f85149;--info:#58a6ff;
--transport-nvme:#a371f7;--transport-sata:#79c0ff;--transport-sas:#39c5cf;
--transport-unknown:#8b949e}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--text);
font:14px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace}
header{display:flex;flex-wrap:wrap;gap:12px;align-items:baseline;
padding:16px 20px;border-bottom:1px solid var(--line)}
h1{font-size:18px;margin:0;letter-spacing:.06em}
h2{font-size:13px;text-transform:uppercase;letter-spacing:.1em;
color:var(--dim);margin:24px 0 10px}
main{padding:0 20px 60px}
.pill{border:1px solid var(--line);border-radius:999px;padding:2px 10px;
font-size:12px;color:var(--dim)}
.pill.ok{color:var(--ok);border-color:var(--ok)}
.pill.warn{color:var(--warn);border-color:var(--warn)}
.pill.bad{color:var(--bad);border-color:var(--bad)}
/* The transport badge changes the colour of the pill and nothing else: the
   geometry, the typography and the placement belong to `.pill`. These
   classes carry no health, ownership, eligibility or operational meaning,
   and they never reuse a status token. */
.pill.t-nvme{color:var(--transport-nvme);border-color:var(--transport-nvme)}
.pill.t-sata{color:var(--transport-sata);border-color:var(--transport-sata)}
.pill.t-sas{color:var(--transport-sas);border-color:var(--transport-sas)}
.pill.t-unknown{color:var(--transport-unknown);border-color:var(--transport-unknown)}
.fleet{display:flex;flex-wrap:wrap;gap:10px;margin:0 0 6px}
.stat{background:var(--panel);border:1px solid var(--line);border-radius:12px;
padding:8px 14px;min-width:104px}
.stat .n{font-size:20px;font-weight:700;display:block;line-height:1.1}
.stat .l{font-size:11px;color:var(--dim);text-transform:uppercase;
letter-spacing:.08em}
.stat.sas .n{color:var(--transport-sas)}
.stat.sata .n{color:var(--transport-sata)}
.stat.nvme .n{color:var(--transport-nvme)}
.stat.attention .n{color:var(--warn)}
.filters{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:10px 0 14px}
.filters .label{color:var(--dim);font-size:11px;text-transform:uppercase;
letter-spacing:.08em;margin-right:2px}
.chip{background:var(--panel);border:1px solid var(--line);color:var(--text);
border-radius:999px;padding:3px 12px;font:inherit;font-size:12px;cursor:pointer}
.chip[aria-pressed="true"]{border-color:var(--info);color:var(--info)}
.chip:focus-visible{outline:2px solid var(--info);outline-offset:2px}
.grid{display:grid;gap:14px;
grid-template-columns:repeat(auto-fill,minmax(330px,1fr))}
.disk{background:var(--panel);border:1px solid var(--line);border-radius:14px;
padding:14px 16px;cursor:pointer;border-left:4px solid var(--line)}
.disk.member{border-left-color:var(--ok)}
.disk.candidate{border-left-color:var(--info)}
.disk.running{border-left-color:var(--warn)}
.disk.failed{border-left-color:var(--bad)}
.disk.unknown{border-left-color:var(--dim);border-style:dashed}
.disk.refused{border-left-color:var(--bad);border-style:dashed}
.disk.attention{outline:1px solid var(--warn);outline-offset:-1px}
.disk.selected{outline:2px solid var(--info);outline-offset:-1px}
.disk.operating{outline:1px solid var(--warn);outline-offset:-1px}
.disk .name{display:flex;justify-content:space-between;align-items:baseline;
gap:8px;margin-bottom:4px}
.disk .k{font-size:16px;font-weight:600;overflow-wrap:anywhere}
.row{display:flex;justify-content:space-between;gap:10px;font-size:12px;
color:var(--dim);padding:1px 0}
.row b{color:var(--text);font-weight:500;text-align:right;overflow-wrap:anywhere}
.unavailable{color:var(--warn);font-style:italic}
.ev{margin:10px 0 0;border-top:1px solid var(--line);padding-top:8px}
.ev .evhead{display:flex;justify-content:space-between;align-items:baseline;
gap:8px;font-size:11px;text-transform:uppercase;letter-spacing:.09em;
color:var(--dim);margin-bottom:4px}
.tag{border-radius:999px;padding:1px 9px;font-size:11px;border:1px solid var(--line);
text-transform:none;letter-spacing:0}
.tag.ok{color:var(--ok);border-color:var(--ok)}
.tag.warn{color:var(--warn);border-color:var(--warn)}
.tag.bad{color:var(--bad);border-color:var(--bad)}
.tag.dim{color:var(--dim)}
.tag.info{color:var(--info);border-color:var(--info)}
.meter{height:6px;background:#21262d;border-radius:4px;overflow:hidden;margin:4px 0 2px}
.meter span{display:block;height:100%;background:var(--info)}
.meter.ok span{background:var(--ok)}
table{width:100%;border-collapse:collapse;font-size:12px}
td{padding:3px 8px;border-bottom:1px solid var(--line);vertical-align:top}
td:first-child{color:var(--dim);white-space:nowrap}
.op{background:var(--panel);border:1px solid var(--line);border-radius:12px;
padding:12px 16px;margin-bottom:12px;border-left:4px solid var(--line)}
.op.active{border-left-color:var(--warn)}
.op.terminal{border-left-color:var(--ok)}
.op.failed{border-left-color:var(--bad)}
.op.focus{outline:2px solid var(--info);outline-offset:2px}
.op .head{display:flex;justify-content:space-between;align-items:baseline;
gap:8px}
.op .title{font-size:15px;font-weight:600;overflow-wrap:anywhere}
.op .opname{font-size:12px;color:var(--dim);overflow-wrap:anywhere}
.link{color:var(--info);cursor:pointer;text-decoration:underline;
text-underline-offset:2px}
.bar{height:10px;background:#21262d;border-radius:6px;overflow:hidden;margin:8px 0}
.bar span{display:block;height:100%;width:0;background:var(--info);
transition:width .4s}
.bar.terminal span{background:var(--ok)}
.bar.failed span{background:var(--bad)}
.note{color:var(--dim);font-size:12px;margin:6px 0 0}
.reasons{margin:6px 0 0;padding-left:16px;color:var(--warn);font-size:12px}
summary{cursor:pointer;color:var(--dim);font-size:12px;margin:0 0 10px}
#detail{background:var(--panel);border:1px solid var(--line);border-radius:14px;
padding:16px 20px;margin-top:16px}
#detail h3{font-size:12px;text-transform:uppercase;letter-spacing:.1em;
color:var(--dim);margin:18px 0 8px}
#detail .close{float:right}
.hidden{display:none}
.chart{display:flex;flex-direction:column;gap:3px;margin:0 0 12px}
.bar-row{display:grid;grid-template-columns:150px 1fr 46px;gap:8px;
 align-items:center;font-size:11px;color:var(--dim)}
.bar-track{background:var(--line);border-radius:4px;height:8px;overflow:hidden}
.bar{display:block;height:8px;border-radius:4px;
 background:var(--accent,#5eead4)}
.bar-value{text-align:right;font-variant-numeric:tabular-nums}
.pager{display:flex;gap:8px;align-items:center;margin:8px 0 12px}
.pager .note{margin:0;flex:1}
pre.raw{background:#0b0f14;border:1px solid var(--line);border-radius:8px;
 padding:10px;font-size:11px;line-height:1.5;max-height:320px;overflow:auto;
 font-family:var(--mono,ui-monospace,monospace);color:var(--dim)}
</style></head><body>
<header><h1>IRONKEEPER</h1>
<span class="pill" id="status-pill">connecting</span>
<span class="pill" id="inventory-pill">inventory</span>
<span class="pill" id="jobs-pill">jobs</span>
<span class="pill" id="stamp">-</span></header>
<main>
<h2>Fleet</h2>
<div class="fleet" id="fleet"></div>
<div class="note" id="inventory-note"></div>
<div class="filters" id="filters">
<span class="label">transport</span>
<button class="chip" type="button" data-filter="transport" data-value="all" aria-pressed="true">all</button>
<button class="chip" type="button" data-filter="transport" data-value="sas" aria-pressed="false">SAS</button>
<button class="chip" type="button" data-filter="transport" data-value="sata" aria-pressed="false">SATA</button>
<button class="chip" type="button" data-filter="transport" data-value="nvme" aria-pressed="false">NVMe</button>
<button class="chip" type="button" data-filter="transport" data-value="other" aria-pressed="false">other</button>
<span class="label">evidence</span>
<button class="chip" type="button" data-filter="evidence" data-value="all" aria-pressed="true">all</button>
<button class="chip" type="button" data-filter="evidence" data-value="attention" aria-pressed="false">needs attention</button>
<button class="chip" type="button" data-filter="evidence" data-value="assessed" aria-pressed="false">with evidence</button>
<button class="chip" type="button" data-filter="evidence" data-value="unassessed" aria-pressed="false">unassessed</button>
</div>
<h2>Active operations</h2>
<div class="note" id="operations-note"></div>
<div id="active-jobs"></div>
<h2>Detected media</h2>
<div class="grid" id="devices"></div>
<div id="detail" class="hidden" aria-live="polite"></div>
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
function transportBadge(protocol){var key=String(protocol||"").toLowerCase();
 /* Only an own key of the table names a transport: `constructor`,
    `__proto__` and every other inherited property resolve to a built-in,
    and reading one would dress an unrecognized transport as a classified
    one. */
 if(!Object.prototype.hasOwnProperty.call(transportBadgeClasses,key)){key=""}
 return "pill "+transportBadgeClasses[key]}
var lastJobs=[],lastDevices=[],lastFleet={};
/* ---- the operator state, preserved across refreshes ----------------------
   A refresh replaces the documents, never the operator's view: the selected
   device, the transport filter, the evidence filter and the expanded detail
   sections survive because they live here and are re-applied on every render. */
var ui={transport:"all",evidence:"all",selected:"",open:{}};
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
function visibleDevices(){
 return lastDevices.filter(function(d){
  if(ui.transport!=="all"){
   var p=transportOf(d);
   if(ui.transport==="other"){if(p==="sas"||p==="sata"||p==="nvme"){return false}}
   else if(p!==ui.transport){return false}}
  if(ui.evidence==="attention"){return d.needs_attention===true}
  if(ui.evidence==="assessed"){return deviceHasEvidence(d)}
  if(ui.evidence==="unassessed"){return !deviceHasEvidence(d)}
  return true})}
function syncFilters(){
 var buttons=document.getElementById("filters").querySelectorAll(".chip");
 Array.prototype.forEach.call(buttons,function(b){
  var on=ui[b.getAttribute("data-filter")]===b.getAttribute("data-value");
  b.setAttribute("aria-pressed",on?"true":"false")})}
function bindFilters(){
 var buttons=document.getElementById("filters").querySelectorAll(".chip");
 Array.prototype.forEach.call(buttons,function(b){
  b.addEventListener("click",function(){
   ui[b.getAttribute("data-filter")]=b.getAttribute("data-value");
   syncFilters();renderDevices()})});
 syncFilters()}
function renderFleet(fleet){
 lastFleet=fleet||{};
 var box=document.getElementById("fleet");box.textContent="";
 var t=(fleet&&fleet.transport)||{};
 var rows=[["sas","SAS",t.sas],["sata","SATA",t.sata],["nvme","NVMe",t.nvme],
  ["other","other",t.other],["","devices",fleet&&fleet.device_count],
  ["","surface evidence",fleet&&fleet.surface_evidence],
  ["","diagnostic evidence",fleet&&fleet.diagnostic_evidence],
  ["","unassessed",fleet&&fleet.unassessed],
  ["attention","need attention",fleet&&fleet.attention]];
 rows.forEach(function(r){
  var s=el("div","stat"+(r[0]?" "+r[0]:""));
  s.appendChild(el("span","n",known(r[2])?String(r[2]):"\u2013"));
  s.appendChild(el("span","l",r[1]));box.appendChild(s)})}
function observedOf(j){return (j&&j.device&&j.device.observed)||{}}
function associatedWith(j,d){
 /* The service decides the association from a stable identity; the card
    only reads that decision. A job whose identity is unconfirmed is not
    listed against a card, whatever its kernel device number says. */
 var o=observedOf(j);
 return o.present===true&&o.key===d.key}
function deviceCardId(d){return "device-"+String(d.key||d.kernel_name||"unknown")
 .replace(/[^A-Za-z0-9_-]/g,"-")}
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
function renderDevices(doc){
 doc=doc||{};
 if(doc.devices){lastDevices=doc.devices}
 if(doc.fleet){renderFleet(doc.fleet)}
 var box=document.getElementById("devices");box.textContent="";
 var devices=visibleDevices();
 document.getElementById("inventory-pill").textContent=
  devices.length+" of "+lastDevices.length+" devices";
 document.getElementById("inventory-note").textContent=doc.complete?"":
  ("the inventory is incomplete: "+((doc.findings||[]).join("; ")||
   "no reason was published"));
 devices.forEach(function(d){
  var card=el("div",deviceClass(d));card.id=deviceCardId(d);
  var head=el("div","name");
  head.appendChild(el("span","k",known(d.heading)?d.heading:
   (d.kernel_name||"device identity unavailable")));
  head.appendChild(el("span",transportBadge(d.protocol),d.protocol||"unknown"));
  card.appendChild(head);
  if(d.needs_attention===true){card.classList.add("attention")}
  if(ui.selected===d.key){card.classList.add("selected")}
  value(card,"capacity",bytes(d.capacity_bytes));
  value(card,"device number",d.key);
  appendEvidenceCard(card,"Surface evidence",(d.evidence||{}).surface);
  appendEvidenceCard(card,"Diagnostic evidence",(d.evidence||{}).diagnostic);
  if(d.needs_attention===true){(d.attention_reasons||[]).slice(0,2).forEach(
   function(r){card.appendChild(el("div","note","attention: "+r))})}
  if(known(d.job_id)){
   var running=el("div","row");
   running.appendChild(el("span",null,"operation"));
   var open=el("span","link",(d.operation||"operation")+" - open");
   open.addEventListener("click",function(event){
    if(event&&event.stopPropagation){event.stopPropagation()}
    focusOperation(d.job_id)});
   running.appendChild(open);card.appendChild(running);
   /* The card is rendered from the one presentation indexed for the job, and
      not from the copy embedded in this device document: the embedded copy and
      the registry answer can be two observations of one run. */
   var job=presentationFor(d.job_id)||d.job||{};
   appendProgress(card,progressFor(job),job.state);
   value(card,"execution",executionState(job),
    "neither the terminal receipt nor the periodic progress states an " &
    "execution state");
   appendTelemetry(card,job)}
  else if(d.operation_unattributed){
   card.appendChild(el("p","note","an operation names this device number "+
    "but is not attributed to it: "+
    (d.operation_unattributed.reason||"no stable identity was compared")))}
  value(card,"wwn",d.wwn);value(card,"serial",d.serial);
  value(card,"capacity",bytes(d.capacity_bytes));
  value(card,"protocol",d.protocol);
  value(card,"drive temperature",d.temperature&&known(d.temperature.celsius)?
   d.temperature.celsius+" C":null);
  value(card,"smart health",d.smart&&known(d.smart.health)?d.smart.health:null);
  value(card,"usage",d.usage?d.usage.state:null);
  value(card,"ownership",d.ownership?d.ownership.state:null);
  value(card,"eligibility",d.eligibility?d.eligibility.state:null);
  card.appendChild(el("div","note","device number "+
   (known(d.key)?d.key:"unavailable")+" - registration "+
   (known(d.registration)?d.registration:"unavailable")));
  card.setAttribute("tabindex","0");
  card.setAttribute("role","button");
  card.addEventListener("click",function(){selectDevice(d.key)});
  card.addEventListener("keydown",function(event){
   if(event.key==="Enter"||event.key===" "||event.key==="Spacebar"){
    event.preventDefault();selectDevice(d.key)}});
  box.appendChild(card)})}
function selectedOf(collection){
 if(!collection){return null}
 if(establishedOf(collection)){return collection.latest_established}
 if(collection.latest_attempt&&known(collection.latest_attempt.job_id)){
  return collection.latest_attempt}
 return null}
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
  value(block,"throughput",bytes(m.bytes_per_second)+"/s")}
 if(known(m.thermal_min_celsius)&&known(m.thermal_max_celsius)){
  value(block,"thermal range",m.thermal_min_celsius+"-"+m.thermal_max_celsius+" C")}
 if(known(m.grown_defects)){
  value(block,"grown defects",m.grown_defects+
   (known(m.grown_defects_relation)?" ("+m.grown_defects_relation+")":""))}
 if(known(m.non_medium_errors)){
  value(block,"non-medium errors",(known(m.non_medium_errors_baseline)?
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
  var track=el("span","bar-track"),fill=el("span","bar");
  fill.style.width=(max>0?Math.round(b.count*100/max):0)+"%";
  track.appendChild(fill);
  line.appendChild(name);line.appendChild(track);
  line.appendChild(el("span","bar-value",String(b.count)));
  chart.appendChild(line)});
 box.appendChild(chart)}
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
 if(history.length===0){box.appendChild(el("p","note",
  "the receipt states no self-test slot"))}
 else{var st=el("table");
  history.forEach(function(entry){var tr=el("tr");
   Object.keys(entry||{}).slice(0,5).forEach(function(key){
    tr.appendChild(el("td",null,String(entry[key])))});
   st.appendChild(tr)});
  box.appendChild(st)}
 var exceptions=doc.informational_exceptions||[];
 box.appendChild(el("h4",null,"Informational exceptions"));
 if(exceptions.length===0){box.appendChild(el("p","note",
  "the receipt records no informational exception"))}
 else{var ul=el("ul","reasons");
  exceptions.slice(0,20).forEach(function(entry){
   ul.appendChild(el("li",null,typeof entry==="object"?
    JSON.stringify(entry):String(entry)))});
  box.appendChild(ul)}
 var distributions=doc.distributions||{};
 box.appendChild(el("h4",null,"Event distributions"));
 if(distributions.available===true){
  histogram(box,"LBA distribution",distributions.lba_buckets,
   function(b){return shortLba(b.from_lba)+" .. "+shortLba(b.to_lba)});
  histogram(box,"Operating-time distribution",
   distributions.operating_time_buckets,
   function(b){return (known(b.from_hours)?b.from_hours+" h":
    b.from_minutes+" min")});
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
 prev.disabled=shownPage<=0;next.disabled=shownPage+1>=pageCount;
 prev.addEventListener("click",function(){load(Math.max(shownPage-1,0))});
 next.addEventListener("click",function(){
  if(shownPage+1<pageCount){load(shownPage+1)}});
 pager.appendChild(prev);pager.appendChild(next);
 box.appendChild(pager);
 var raw=el("details");
 raw.appendChild(el("summary",null,"raw receipt inspector"));
 var text=JSON.stringify(doc,null,1);
 var bounded=text.length>20000?text.slice(0,20000):text;
 raw.appendChild(el("pre","raw",bounded));
 if(text.length>bounded.length){raw.appendChild(el("p","note",
  "the inspector shows the first 20000 characters of "+text.length+
  "; the served document itself is complete"))}
 box.appendChild(raw)}
function appendDiagnosticPanel(parent,jobId){
 var id="diag-"+jobId;
 var det=el("details");det.open=ui.open[id]===true;
 det.appendChild(el("summary",null,
  "diagnostic report - capability matrix, telemetry, scan events"));
 var body=el("div");
 det.appendChild(body);
 function load(page){
  body.textContent="";
  body.appendChild(el("p","note","loading the diagnostic detail..."));
  var url="/api/v1/diagnostics/"+encodeURIComponent(jobId)+
   (page>0?"/events/"+page:"");
  fetchJson(url).then(function(doc){
   body.textContent="";
   renderDiagnosticPanel(body,doc,jobId,page||0,load)}).catch(function(error){
   body.textContent="";
   body.appendChild(el("p","note","the diagnostic detail could not be read: "+
    (error&&error.message?error.message:"unknown error")))})}
 det.addEventListener("toggle",function(){ui.open[id]=det.open;
  if(det.open){load(0)}});
 if(det.open){load(0)}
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
 row("applies to current capacity",
  chosen.applies_to_current_capacity===false?"no":"yes");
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
 parent.appendChild(det)}
function showDevice(d){
 var box=document.getElementById("detail");box.textContent="";
 box.classList.remove("hidden");
 box.appendChild(el("h2",null,"Device "+(known(d.heading)?d.heading:
  (d.kernel_name||"identity unavailable"))));
 var t=el("table");
 [["stable identity",d.wwn],["serial",d.serial],["vendor",d.vendor],
  ["model",d.model],["protocol",d.protocol],
  ["capacity",bytes(d.capacity_bytes)],
  ["device number",d.key],["registration",d.registration],
  ["identity confidence",d.identity_confidence],["observed",d.observed_at],
  ["usage",d.usage?d.usage.state+" - "+d.usage.detail:null],
  ["smart",d.smart?d.smart.health+" - "+d.smart.reason:null],
  ["temperature",d.temperature&&known(d.temperature.celsius)?
    d.temperature.celsius+" C observed "+(d.temperature.observed_at||""):null],
  ["ownership",d.ownership?d.ownership.state+" - "+d.ownership.reason:null],
  ["eligibility",d.eligibility?
    d.eligibility.state+" - "+d.eligibility.reason:null]
 ].forEach(function(p){var tr=el("tr");
  tr.appendChild(el("td",null,p[0]));
  tr.appendChild(el("td",known(p[1])?null:"unavailable",
   known(p[1])?p[1]:"unavailable"));t.appendChild(tr)});
 box.appendChild(t);
 appendEvidenceDetail(box,"Surface evidence",(d.evidence||{}).surface,"surface");
 appendEvidenceDetail(box,"Diagnostic evidence",(d.evidence||{}).diagnostic,
  "diagnostic");
 var diagnosticCollection=(d.evidence||{}).diagnostic;
 var diagnosticChosen=diagnosticCollection?selectedOf(diagnosticCollection):null;
 if(diagnosticChosen&&known(diagnosticChosen.job_id)){
  appendDiagnosticPanel(box,diagnosticChosen.job_id)}
 if(d.needs_attention===true){
  box.appendChild(el("h3",null,"Attention"));
  var reasons=d.attention_reasons||[];
  if(reasons.length===0){box.appendChild(el("p","note",
   "the service marks this device as needing attention"))}
  else{var ul=el("ul","reasons");
   reasons.forEach(function(r){ul.appendChild(el("li",null,r))});
   box.appendChild(ul)}}
 if(known(d.job_id)){
  var line=el("p","note");
  line.appendChild(el("span",null,"operation: "));
  var link=el("span","link",(d.operation||"operation")+" - open");
  link.addEventListener("click",function(){focusOperation(d.job_id)});
  line.appendChild(link);box.appendChild(line)}
 /* The history is the service's validated association, not a number
    comparison: an operation recorded against another disk that has since
    taken this number is listed separately and truthfully. */
 var history=lastJobs.filter(function(j){return associatedWith(j,d)});
 box.appendChild(el("h2",null,"Operation history"));
 if(history.length===0){box.appendChild(el("p","note",
  "no operation is attributed to this device by a stable identity"))}
 else{var ht=el("table");history.forEach(function(j){var tr=el("tr");
  tr.appendChild(el("td",null,j.created_at||""));
  tr.appendChild(el("td",null,j.job_id+" ["+j.state+"]"+
   (known(j.state_reason)?" - "+j.state_reason:"")));
  ht.appendChild(tr)});box.appendChild(ht)}
 var replaced=lastJobs.filter(function(j){var o=observedOf(j);
  return o.association==="identity_conflict"&&o.key===d.key});
 if(replaced.length>0){
  box.appendChild(el("h2",null,
   "Operations recorded against another disk at this number"));
  var rt=el("table");replaced.forEach(function(j){var tr=el("tr");
   tr.appendChild(el("td",null,j.created_at||""));
   tr.appendChild(el("td",null,j.job_id+" ["+j.state+"] - "+
    (observedOf(j).reason||"the identity does not match this device")));
   rt.appendChild(tr)});box.appendChild(rt)}}
function selectDevice(key){
 ui.selected=key;
 renderDevices();
 var match=null;
 lastDevices.forEach(function(d){if(d.key===key){match=d}});
 if(match){showDevice(match)}else{
  var box=document.getElementById("detail");
  box.classList.add("hidden");box.textContent=""}}
function renderDetail(){
 if(!ui.selected){return}
 var match=null;
 lastDevices.forEach(function(d){if(d.key===ui.selected){match=d}});
 if(match){showDevice(match)}}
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
  "inventory "+(s.inventory_complete?"complete":"incomplete")}
var refreshGeneration=0,refreshing=false,refreshWatchdog=null;
function refresh(){
 /* ---- single flight ------------------------------------------------------
    A refresh that begins while one is still in flight is dropped. Without
    that exclusion a slow earlier request can finish after a newer one and
    overwrite the newer observation with an older one. */
 if(refreshing){return}
 var generation=++refreshGeneration;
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
   renderDetail()},
   function(){
    if(generation!==refreshGeneration){return}
    clearTimeout(refreshWatchdog);refreshWatchdog=null;refreshing=false;
    refreshStatus(null,true)})}
bindFilters();refresh();setInterval(refresh,3000);
</script></body></html>
"""

const DashboardHtml* = DashboardTemplate.replace("{{TRANSPORT_BADGE_CLASSES}}",
                                                 transportBadgeTable())
  ## The served document.
  ##
  ## The badge table is substituted at compile time, so the document carries
  ## the mapping that `transportBadgeClass` derives rather than a second copy
  ## of it that could drift from this one.
