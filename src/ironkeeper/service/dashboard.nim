## The embedded Ironkeeper dashboard.
##
## The page is served by the service itself: no build pipeline, no bundler,
## no CDN, no separate frontend deployment. Every device string is written
## into the document with `textContent`, never with `innerHTML`, so a serial
## number or a model name cannot inject markup into the browser.
##
## The page is **read-only**. Starting and cancelling an operation are
## Unix-socket methods; the dashboard observes and never decides.

const DashboardHtml* = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ironkeeper</title>
<style>
:root{--bg:#0d1117;--panel:#161b22;--line:#30363d;--text:#c9d1d9;
--dim:#8b949e;--ok:#3fb950;--warn:#d29922;--bad:#f85149;--info:#58a6ff}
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
.grid{display:grid;gap:14px;
grid-template-columns:repeat(auto-fill,minmax(300px,1fr))}
.disk{background:var(--panel);border:1px solid var(--line);border-radius:14px;
padding:14px 16px;cursor:pointer;border-left:4px solid var(--line)}
.disk.member{border-left-color:var(--ok)}
.disk.candidate{border-left-color:var(--info)}
.disk.running{border-left-color:var(--warn)}
.disk.failed{border-left-color:var(--bad)}
.disk.unknown{border-left-color:var(--dim);border-style:dashed}
.disk.refused{border-left-color:var(--bad);border-style:dashed}
.disk .name{display:flex;justify-content:space-between;align-items:baseline}
.disk .k{font-size:16px;font-weight:600}
.row{display:flex;justify-content:space-between;gap:10px;font-size:12px;
color:var(--dim);padding:1px 0}
.row b{color:var(--text);font-weight:500;text-align:right;
overflow-wrap:anywhere}
.unavailable{color:var(--warn);font-style:italic}
table{width:100%;border-collapse:collapse;font-size:12px}
td{padding:3px 8px;border-bottom:1px solid var(--line);vertical-align:top}
td:first-child{color:var(--dim);white-space:nowrap}
.op{background:var(--panel);border:1px solid var(--line);border-radius:12px;
padding:12px 16px;margin-bottom:12px}
.bar{height:10px;background:#21262d;border-radius:6px;overflow:hidden;
margin:8px 0}
.bar span{display:block;height:100%;width:0;background:var(--info);
transition:width .4s}
.bar.terminal span{background:var(--ok)}
.bar.failed span{background:var(--bad)}
.note{color:var(--dim);font-size:12px;margin:6px 0 0}
#detail{background:var(--panel);border:1px solid var(--line);
border-radius:14px;padding:16px 20px;margin-top:16px}
.hidden{display:none}
</style></head><body>
<header><h1>IRONKEEPER</h1>
<span class="pill" id="status-pill">connecting</span>
<span class="pill" id="inventory-pill">inventory</span>
<span class="pill" id="jobs-pill">jobs</span>
<span class="pill" id="stamp">-</span></header>
<main>
<h2>Detected media</h2>
<div class="note" id="inventory-note"></div>
<div class="grid" id="devices"></div>
<div id="detail" class="hidden"></div>
<h2>Operations</h2>
<div id="jobs"></div>
</main>
<script>
"use strict";
function el(tag,cls,text){var n=document.createElement(tag);
 if(cls){n.className=cls}
 if(text!==undefined&&text!==null){n.textContent=text}return n}
function known(v){return v!==undefined&&v!==null&&String(v).length>0}
function value(parent,label,v){var row=el("div","row");
 row.appendChild(el("span",null,label));
 if(known(v)){row.appendChild(el("b",null,String(v)))}
 else{row.appendChild(el("b","unavailable","unavailable"))}
 parent.appendChild(row)}
function bytes(n){n=Number(n);if(!isFinite(n)||n<=0){return ""}
 var u=["B","KiB","MiB","GiB","TiB"],i=0;
 while(n>=1024&&i<u.length-1){n=n/1024;i++}
 return (Math.round(n*10)/10)+" "+u[i]}
function pct(bp){bp=Number(bp);if(!isFinite(bp)){return "unavailable"}
 return (Math.floor(bp/100)+"."+String(bp%100).padStart(2,"0"))+"%"}
function deviceClass(d){
 if(d.operation&&d.operation.length>0){return "disk running"}
 if(d.usage&&d.usage.state==="mounted"){return "disk member"}
 if(d.eligibility&&d.eligibility.state==="refused"){return "disk refused"}
 if(d.usage&&d.usage.state==="not_observed"){return "disk unknown"}
 if(d.usage&&d.usage.state==="no_mount_observed"){return "disk candidate"}
 return "disk unknown"}
function renderDevices(doc){
 var box=document.getElementById("devices");box.textContent="";
 var devices=doc.devices||[];
 document.getElementById("inventory-pill").textContent=
  devices.length+" device"+(devices.length===1?"":"s");
 document.getElementById("inventory-note").textContent=doc.complete?"":
  ("the inventory is incomplete: "+((doc.findings||[]).join("; ")||
   "no reason was published"));
 devices.forEach(function(d){
  var card=el("div",deviceClass(d)),head=el("div","name");
  head.appendChild(el("span","k",d.kernel_name));
  head.appendChild(el("span","pill",d.protocol||"unknown"));
  card.appendChild(head);
  value(card,"wwn",d.wwn);value(card,"serial",d.serial);
  value(card,"model",d.model);value(card,"capacity",bytes(d.capacity_bytes));
  value(card,"temperature",d.temperature&&known(d.temperature.celsius)?
   d.temperature.celsius+" C":null);
  value(card,"smart health",d.smart&&known(d.smart.health)?d.smart.health:null);
  value(card,"usage",d.usage?d.usage.state:null);
  value(card,"ownership",d.ownership?d.ownership.state:null);
  value(card,"eligibility",d.eligibility?d.eligibility.state:null);
  value(card,"operation",known(d.operation)?d.operation:null);
  card.addEventListener("click",function(){showDevice(d)});
  box.appendChild(card)})}
var lastJobs=[];
function showDevice(d){
 var box=document.getElementById("detail");box.textContent="";
 box.classList.remove("hidden");
 box.appendChild(el("h2",null,"Device "+d.kernel_name));
 var t=el("table");
 [["stable identity",d.wwn],["serial",d.serial],["model",d.model],
  ["protocol",d.protocol],["capacity",bytes(d.capacity_bytes)],
  ["device number",d.key],["registration",d.registration],
  ["identity confidence",d.identity_confidence],["observed",d.observed_at],
  ["usage",d.usage?d.usage.state+" - "+d.usage.detail:null],
  ["smart",d.smart?d.smart.health+" - "+d.smart.reason:null],
  ["temperature",d.temperature&&known(d.temperature.celsius)?
    d.temperature.celsius+" C observed "+d.temperature.observed_at:null],
  ["ownership",d.ownership?d.ownership.state+" - "+d.ownership.reason:null],
  ["eligibility",d.eligibility?
    d.eligibility.state+" - "+d.eligibility.reason:null]
 ].forEach(function(p){var tr=el("tr");
  tr.appendChild(el("td",null,p[0]));
  tr.appendChild(el("td",known(p[1])?null:"unavailable",
   known(p[1])?p[1]:"unavailable"));t.appendChild(tr)});
 box.appendChild(t);
 var history=lastJobs.filter(function(j){return j.device&&(j.device.key===d.key||
  (known(d.wwn)&&j.device.wwn===d.wwn))});
 box.appendChild(el("h2",null,"Operation history"));
 if(history.length===0){box.appendChild(el("p","note",
  "no operation has been recorded for this device"))}
 else{var ht=el("table");history.forEach(function(j){var tr=el("tr");
  tr.appendChild(el("td",null,j.created_at||""));
  tr.appendChild(el("td",null,j.job_id+" ["+j.state+"]"+
   (known(j.state_reason)?" - "+j.state_reason:"")));
  ht.appendChild(tr)});box.appendChild(ht)}}
function renderJobs(doc){
 var box=document.getElementById("jobs");box.textContent="";
 var jobs=doc.jobs||[];
 document.getElementById("jobs-pill").textContent=
  jobs.length+" job"+(jobs.length===1?"":"s");
 if(jobs.length===0){box.appendChild(el("p","note",
  "no operation has been submitted to this service"));return}
 jobs.forEach(function(j){
  var card=el("div","op");
  card.appendChild(el("div",null,j.job_id+"  "+j.operation+" ["+j.state+"]"));
  var p=j.progress||{},bar=el("div","bar"+
   (j.state==="completed"||j.state==="succeeded"||j.state==="cancelled"?
     " terminal":"")+
   (j.state==="failed"||j.state==="refused"?" failed":"")),fill=el("span");
  fill.style.width=((Number(p.percent_basis_points)||0)/100)+"%";
  bar.appendChild(fill);card.appendChild(bar);
  value(card,"coverage",known(p.bytes_read)?
   bytes(p.bytes_read)+" of "+bytes(p.capacity_bytes):null);
  value(card,"percentage",known(p.percent_basis_points)?
   pct(p.percent_basis_points):null);
  value(card,"throughput",known(p.bytes_per_second)?
   bytes(p.bytes_per_second)+"/s":null);
  value(card,"elapsed",known(p.elapsed_seconds)?p.elapsed_seconds+" s":null);
  value(card,"remaining",known(p.remaining_seconds)?
   p.remaining_seconds+" s":null);
  value(card,"temperature",known(p.temperature_celsius)?
   p.temperature_celsius+" C":null);
  value(card,"read errors",known(p.read_errors)?p.read_errors:null);
  value(card,"admission",known(p.admission_state)?p.admission_state:null);
  value(card,"execution",known(p.execution_state)?p.execution_state:null);
  value(card,"device",j.device?j.device.key:null);
  value(card,"verdict",j.terminal?j.terminal.verdict:null);
  if(known(j.state_reason)){card.appendChild(el("p","note",j.state_reason))}
  box.appendChild(card)})}
function fetchJson(url){return fetch(url,{cache:"no-store"}).then(function(r){
 if(!r.ok){throw new Error(url+" returned "+r.status)}return r.json()})}
function tick(){
 fetchJson("/api/v1/status").then(function(s){
  var pill=document.getElementById("status-pill");
  pill.textContent=s.status==="running"?"service running":"service "+s.status;
  pill.className="pill "+(s.status==="running"?"ok":"bad");
  document.getElementById("stamp").textContent=s.observed_at||"-";
  document.getElementById("inventory-pill").textContent=
   "inventory "+(s.inventory_complete?"complete":"incomplete")})
  .catch(function(){var pill=document.getElementById("status-pill");
   pill.textContent="unreachable";pill.className="pill bad"});
 fetchJson("/api/v1/devices").then(renderDevices).catch(function(){});
 fetchJson("/api/v1/jobs").then(renderJobs).catch(function(){})}
tick();setInterval(tick,3000);
</script></body></html>
"""
