## The stylesheet of the embedded Ironkeeper dashboard.
##
## The sheet is embedded exactly like the document itself: no build pipeline,
## no bundler, no CDN, no remote font. It is a separate module so that the
## presentation vocabulary - the design tokens, the geometry and the type -
## has one owner and one reason to change, instead of competing for space
## with the document's structure and its script.
##
## **The colour contract.** A token carries one meaning and no other:
##
## * `--ok` green means a successful execution or a positively established
##   result.
## * `--warn` amber means incomplete evidence, a limitation, or an attention
##   requirement. It is deliberately not a failure colour: a disk whose
##   *evidence* is incomplete has not been shown to be bad.
## * `--bad` red means an established adverse condition, a rejection, or an
##   execution failure.
## * `--info` blue means an active operation or an informational state.
## * `--neutral` grey means unassessed, unavailable or not applicable.
##
## The three `--transport-*` colours are **independent of the status
## colours**: they say which protocol attached the device and nothing about
## its health. `dashboard_badge_tests` measures that independence, the
## contrast of each transport colour against both surfaces, and the exact
## geometry of `.pill`, so the badge cannot drift into a health signal.
##
## A full coverage bar is drawn in `--info`, not in `--ok`: covering every
## byte of a surface is not a media verdict, and the bar must not claim one.

const DashboardStyle* = """
:root{--bg:#10151c;--panel:#19212b;--raised:#202a36;--line:#303a46;
--text:#e2e8f0;--dim:#94a3b8;--ok:#43b875;--warn:#eab95b;--bad:#ef6464;
--info:#60a5fa;--neutral:#94a3b8;
--transport-nvme:#b394ee;--transport-sata:#79b6ff;--transport-sas:#48b8c5;
--transport-unknown:#94a3b8;
--mono:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;
--sans:system-ui,-apple-system,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;
--radius:10px;--gap:12px}
*{box-sizing:border-box}
html,body{max-width:100%}
body{margin:0;background:var(--bg);color:var(--text);
font:14px/1.55 var(--sans);-webkit-font-smoothing:antialiased}
code,.mono,.num{font-family:var(--mono);font-variant-numeric:tabular-nums}
header.site{display:flex;flex-wrap:wrap;align-items:center;gap:8px 14px;
padding:11px 20px;background:var(--panel);border-bottom:1px solid var(--line);
position:sticky;top:0;z-index:20}
.brand{display:flex;align-items:baseline;gap:9px;margin-right:6px}
.brand .mark{font-size:15px;font-weight:700;letter-spacing:.16em}
.brand .sub{font-size:11px;color:var(--dim);letter-spacing:.04em}
.hstats{display:flex;gap:14px;margin-left:auto;flex-wrap:wrap}
.hstat{font-size:11px;color:var(--dim);text-transform:uppercase;
letter-spacing:.07em}
.hstat b{display:block;font-size:17px;font-weight:600;color:var(--text);
font-family:var(--mono);letter-spacing:0}
main{padding:16px 20px 72px;max-width:1800px}
h2{font-size:11px;font-weight:600;text-transform:uppercase;letter-spacing:.12em;
color:var(--dim);margin:22px 0 9px;display:flex;align-items:center;gap:8px}
h2 .count{font-family:var(--mono);color:var(--text);letter-spacing:0}
.pill{border:1px solid var(--line);border-radius:999px;padding:2px 10px;
font-size:12px;color:var(--dim);white-space:nowrap}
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
.pill.mono{font-family:var(--mono)}
/* ---- the fleet overview ---------------------------------------------------
   Compact metrics: a label, a number and, where the number needs a unit, the
   unit beside it. The numbers are tabular so a column of them lines up. */
.fleet{display:grid;gap:8px;margin:0 0 4px;
grid-template-columns:repeat(auto-fit,minmax(112px,1fr))}
.metric{background:var(--panel);border:1px solid var(--line);
border-radius:var(--radius);padding:8px 11px}
.metric .n{display:block;font-size:19px;font-weight:650;line-height:1.15;
font-family:var(--mono);font-variant-numeric:tabular-nums;color:var(--text)}
.metric .l{display:block;font-size:10px;color:var(--dim);text-transform:uppercase;
letter-spacing:.08em;margin-top:2px}
.metric .u{font-size:11px;color:var(--dim);font-weight:500}
.metric.sas .n{color:var(--transport-sas)}
.metric.sata .n{color:var(--transport-sata)}
.metric.nvme .n{color:var(--transport-nvme)}
.metric.attention .n{color:var(--warn)}
.metric.active .n{color:var(--info)}
/* ---- the attention band ---------------------------------------------------
   Active operations and attention-requiring devices sit above the ordinary
   inventory so the disk that needs a decision is not buried in the fleet. */
.band{display:grid;gap:10px;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));
margin:0 0 6px}
.alert{background:var(--panel);border:1px solid var(--line);
border-left:3px solid var(--warn);border-radius:var(--radius);padding:9px 12px}
.alert.active{border-left-color:var(--info)}
.alert .who{display:flex;justify-content:space-between;align-items:baseline;
gap:8px;margin-bottom:3px}
.alert .who b{font-family:var(--mono);font-size:14px;letter-spacing:.01em}
.alert .why{font-size:12px;color:var(--warn);margin:0;overflow-wrap:anywhere}
.alert .why.info{color:var(--info)}
.alert .cta{margin-top:6px}
/* ---- controls: filters, view switch, sort -------------------------------- */
.controls{display:flex;flex-wrap:wrap;gap:8px 16px;align-items:center;
margin:8px 0 12px}
.controls .group{display:flex;flex-wrap:wrap;gap:5px;align-items:center}
.controls .label{color:var(--dim);font-size:10px;text-transform:uppercase;
letter-spacing:.08em;margin-right:1px}
.chip{background:var(--panel);border:1px solid var(--line);color:var(--text);
border-radius:999px;padding:3px 11px;font:inherit;font-size:12px;cursor:pointer}
.chip[aria-pressed="true"]{border-color:var(--info);color:var(--info)}
.chip:focus-visible{outline:2px solid var(--info);outline-offset:2px}
/* ---- the compact inventory ------------------------------------------------
   Uniform summary cards. The card footprint is stable because the card
   carries a *summary*: the long identities, the provider findings, the raw
   enums and the verbose explanations live in the detail region. An assessed
   device therefore does not enlarge its neighbours, and a detailed evidence
   block cannot stretch the grid.

   `align-items:start` is deliberate. Without it a grid item is stretched to
   the height of its tallest row-mate, which is exactly how one assessed
   device used to drag every card in its row to its own height. With it each
   card keeps its own bounded height and a taller card never resizes a
   neighbour. The ~160-220 CSS px target is met by `min-height` plus the
   clamped identity and attention lines; no fixed height is imposed, so
   accessibility text growth is never clipped. */
.grid{display:grid;gap:10px;align-items:start;
grid-template-columns:repeat(auto-fill,minmax(238px,1fr))}
.card{background:var(--panel);border:1px solid var(--line);
border-radius:var(--radius);padding:10px 12px;display:flex;
flex-direction:column;gap:0;min-height:172px;position:relative}
.card.attention{border-color:var(--warn)}
.card.selected{outline:2px solid var(--info);outline-offset:-1px}
.card.busy{border-color:var(--info)}
.card .top{display:flex;justify-content:space-between;align-items:baseline;
gap:8px}
.card .dev{font-family:var(--mono);font-size:15px;font-weight:650;
overflow-wrap:anywhere}
.card .ident{font-size:11px;color:var(--dim);margin:1px 0 6px;
overflow-wrap:anywhere;display:-webkit-box;-webkit-line-clamp:2;
-webkit-box-orient:vertical;overflow:hidden;min-height:2.9em;line-height:1.45}
.card .cap{font-family:var(--mono);font-size:13px;font-variant-numeric:tabular-nums;
margin:0 0 8px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.card .facts{display:grid;grid-template-columns:auto 1fr;gap:2px 8px;
font-size:12px;margin-bottom:8px}
.card .facts dt{color:var(--dim)}
.card .facts dd{margin:0;text-align:right;overflow-wrap:anywhere;
font-variant-numeric:tabular-nums}
.card .flag{font-size:12px;color:var(--warn);margin:0 0 6px;
display:flex;gap:5px;align-items:flex-start;overflow-wrap:anywhere}
.card .foot{margin-top:auto;display:flex;justify-content:space-between;
align-items:center;gap:8px;padding-top:6px;border-top:1px solid var(--line)}
.card .open{background:none;border:0;color:var(--info);font:inherit;font-size:12px;
cursor:pointer;padding:2px 0;text-decoration:underline;text-underline-offset:2px}
.card .open:focus-visible{outline:2px solid var(--info);outline-offset:2px}
.card .facts dd.warn{color:var(--warn)}
.card .facts dd.ok{color:var(--ok)}
button.open{background:none;border:0;color:var(--info);font:inherit;font-size:12px;
cursor:pointer;padding:2px 0;text-decoration:underline;text-underline-offset:2px;
text-align:left}
button.open:focus-visible{outline:2px solid var(--info);outline-offset:2px}
.card .flag{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;
overflow:hidden}
.card:focus-visible{outline:2px solid var(--info);outline-offset:-1px}
.muted{color:var(--dim)}
.muted.italic{font-style:italic}
/* ---- the list view --------------------------------------------------------
   One table, the same filtered population as the grid, the same selection. */
.listwrap{overflow-x:auto;border:1px solid var(--line);border-radius:var(--radius)}
table.list{width:100%;border-collapse:collapse;font-size:12.5px;
min-width:720px}
table.list th{text-align:left;font-size:10px;text-transform:uppercase;
letter-spacing:.08em;color:var(--dim);padding:8px 10px;
border-bottom:1px solid var(--line);white-space:nowrap;background:var(--raised)}
table.list td{padding:7px 10px;border-bottom:1px solid var(--line);
vertical-align:middle}
table.list tr:last-child td{border-bottom:0}
table.list tbody tr{cursor:pointer}
table.list tbody tr:focus-visible{outline:2px solid var(--info);outline-offset:-1px}
table.list tbody tr.selected{background:rgba(96,165,250,.10)}
table.list .dev{font-family:var(--mono);font-weight:600}
table.list .num{text-align:right;font-variant-numeric:tabular-nums;
font-family:var(--mono);white-space:nowrap}
/* ---- the detail region ----------------------------------------------------
   A dedicated region, not an expanded card. It is non-modal: the inventory
   stays readable beside it and the operator can retarget the selection
   without closing a dialog. */
.shell{display:grid;gap:16px;align-items:start}
@media(min-width:1100px){.shell.two{grid-template-columns:minmax(0,1fr) minmax(430px,40%)}
.shell.two .detail{position:sticky;top:60px;max-height:calc(100vh - 76px);
overflow-y:auto}}
.detail{background:var(--panel);border:1px solid var(--line);
border-radius:var(--radius);padding:14px 16px}
.detail .head{display:flex;justify-content:space-between;align-items:flex-start;
gap:10px;margin-bottom:2px}
.detail .head .dev{font-family:var(--mono);font-size:18px;font-weight:700}
.detail .head .sub{font-size:12px;color:var(--dim);overflow-wrap:anywhere}
.detail .close{background:var(--raised);border:1px solid var(--line);
color:var(--dim);border-radius:8px;font:inherit;font-size:12px;padding:3px 10px;
cursor:pointer;white-space:nowrap}
.detail .close:hover{color:var(--text)}
.detail .close:focus-visible{outline:2px solid var(--info);outline-offset:2px}
/* tabs, per the W3C ARIA Authoring Practices tabs pattern */
[role="tablist"]{display:flex;gap:2px;border-bottom:1px solid var(--line);
margin:12px 0 12px;overflow-x:auto}
[role="tab"]{background:none;border:0;border-bottom:2px solid transparent;
color:var(--dim);font:inherit;font-size:12.5px;padding:7px 12px;cursor:pointer;
white-space:nowrap}
[role="tab"][aria-selected="true"]{color:var(--text);border-bottom-color:var(--info)}
[role="tab"]:focus-visible{outline:2px solid var(--info);outline-offset:-2px;
border-radius:6px 6px 0 0}
[role="tabpanel"]:focus-visible{outline:2px solid var(--info);outline-offset:2px}
.detail h3{font-size:11px;text-transform:uppercase;letter-spacing:.1em;
color:var(--dim);margin:16px 0 7px}
.detail h3:first-child{margin-top:2px}
/* ---- facts, tables and meters -------------------------------------------- */
table{width:100%;border-collapse:collapse;font-size:12.5px}
td{padding:4px 8px;border-bottom:1px solid var(--line);vertical-align:top}
td:first-child{color:var(--dim);white-space:nowrap}
td:last-child{overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
.unavailable{color:var(--warn);font-style:italic}
.note{color:var(--dim);font-size:12px;margin:6px 0 0;overflow-wrap:anywhere}
.reasons{margin:6px 0 0;padding-left:16px;color:var(--warn);font-size:12px}
.meter{height:6px;background:var(--raised);border-radius:4px;overflow:hidden;
margin:5px 0 3px}
.meter span{display:block;height:100%;background:var(--info)}
.meter.ok span{background:var(--ok)}
.bar{height:10px;background:var(--raised);border-radius:6px;overflow:hidden;
margin:8px 0}
.bar span{display:block;height:100%;width:0;background:var(--info);
transition:width .4s}
.bar.terminal span{background:var(--ok)}
.bar.failed span{background:var(--bad)}
.tag{border-radius:999px;padding:1px 9px;font-size:11px;border:1px solid var(--line);
white-space:nowrap}
.tag.ok{color:var(--ok);border-color:var(--ok)}
.tag.warn{color:var(--warn);border-color:var(--warn)}
.tag.bad{color:var(--bad);border-color:var(--bad)}
.tag.dim{color:var(--dim)}
.tag.info{color:var(--info);border-color:var(--info)}
/* ---- operations ----------------------------------------------------------- */
.op{background:var(--panel);border:1px solid var(--line);border-radius:var(--radius);
padding:10px 14px;margin-bottom:8px;border-left:3px solid var(--line)}
.op.active{border-left-color:var(--info)}
.op.terminal{border-left-color:var(--ok)}
.op.failed{border-left-color:var(--bad)}
.op.focus{outline:2px solid var(--info);outline-offset:2px}
.op .head{display:flex;justify-content:space-between;align-items:baseline;gap:8px}
.op .title{font-size:14px;font-weight:600;overflow-wrap:anywhere;
font-family:var(--mono)}
.op .opname{font-size:12px;color:var(--dim);overflow-wrap:anywhere}
.link{color:var(--info);cursor:pointer;text-decoration:underline;
text-underline-offset:2px}
.link:focus-visible{outline:2px solid var(--info);outline-offset:2px}
.empty{background:var(--raised);border:1px dashed var(--line);
border-radius:var(--radius);padding:9px 12px;color:var(--dim);font-size:12px}
/* ---- the background-scan chart -------------------------------------------
   The address distribution is drawn with the same track geometry for every
   row so the bars are comparable, and the axes are labelled. An empty bucket
   is an empty bucket: it is not evidence that no event exists there. */
.chart{display:flex;flex-direction:column;gap:4px;margin:6px 0 10px}
.bar-row{display:grid;grid-template-columns:minmax(96px,150px) 1fr auto;
gap:10px;align-items:center;font-size:11px;color:var(--dim)}
.bar-track{background:var(--raised);border-radius:4px;height:9px;overflow:hidden}
.hist-fill{display:block;height:9px;border-radius:4px;
background:var(--accent,#5eead4)}
.bar-value{text-align:right;font-variant-numeric:tabular-nums;
font-family:var(--mono);min-width:44px}
.pager{display:flex;gap:8px;align-items:center;margin:8px 0 12px;flex-wrap:wrap}
.pager .note{margin:0;flex:1}
pre.raw{background:var(--bg);border:1px solid var(--line);border-radius:8px;
padding:10px;font-size:11px;line-height:1.5;max-height:320px;overflow:auto;
font-family:var(--mono);color:var(--dim);margin:6px 0 0}
summary{cursor:pointer;color:var(--dim);font-size:12px}
.hidden{display:none}
.chips{display:flex;gap:6px;flex-wrap:wrap;margin:0 0 10px}
"""
