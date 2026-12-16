"""Build a DISPOSABLE reversed copy of dashboard.nim for F21 non-vacuity.

Reverses only the canonical-decimal comparison, restoring the pre-correction
length-first test on the RAW text. The accepted tree is never modified:
extract_dashboard_asset.py is pointed at this copy with IRK_DASHBOARD_SOURCE.
"""
import pathlib
import sys

src = pathlib.Path("src/ironkeeper/service/dashboard.nim").read_text()

patched = (
    ' var x=canonicalDigits(a),y=canonicalDigits(b);\n'
    ' if(x.length!==y.length){return x.length>y.length}\n'
    ' return x>y}'
)
reversed_body = (
    ' if(a.length!==b.length){return a.length>b.length}\n'
    ' return a>b}'
)
if patched not in src:
    sys.exit("F21 reversal anchor not found")
out = src.replace(patched, reversed_body)

if "var x=canonicalDigits(a)" in out:
    sys.exit("reversal incomplete: canonicalisation still present")

pathlib.Path("/tmp/dashboard-reversed-f21.nim").write_text(out)
print("reversed copy written: /tmp/dashboard-reversed-f21.nim")
