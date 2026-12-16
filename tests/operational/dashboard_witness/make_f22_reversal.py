"""Build a DISPOSABLE reversed copy of dashboard.nim for F22 non-vacuity.

The accepted tree is never modified: extract_dashboard_asset.py honours
IRK_DASHBOARD_SOURCE, so the reversal is applied to a throwaway copy. Restoring
the original bytes is therefore trivially guaranteed - the original is untouched.
"""
import pathlib
import sys

src = pathlib.Path("src/ironkeeper/service/dashboard.nim").read_text()
out = src

# 1. drop the positive-surface-evidence guard (the family-only admission)
out = out.replace(" if(!surfaceEvidenceEstablished(doc)){return false}\n", "")

# 2/3. rebuild the pre-correction body faithfully: no array-shape guard, the
#    early return keyed on the `complete` flag placed BEFORE the count checks,
#    and no completion-consistency check. This must reproduce the original
#    semantics exactly, or the reversal proves nothing about those guards.
start_marker = ' if(Array.isArray(coverage)){return false}\n'
end_marker = '  if(basis!==""&&basis!=="10000"){return false}}\n'
i = out.find(start_marker)
j = out.find(end_marker)
if i < 0 or j < 0:
    sys.exit("reversal anchors not found")
out = out[:i] + (
    ' var capacity=exactIntegerText(coverage.capacity_bytes);\n'
    ' var read=exactIntegerText(coverage.bytes_read);\n'
    ' var basis=exactIntegerText(coverage.coverage_basis_points);\n'
    ' if(coverage.complete!==true){return true}\n'
    ' if(capacity!==""&&read!==""&&exactDecimalGreater(read,capacity)){return false}\n'
    ' if(basis!==""&&exactDecimalGreater(basis,"10000")){return false}\n'
) + out[j + len(end_marker):]

for probe in ("if(!surfaceEvidenceEstablished(doc)){return false}",
              "if(Array.isArray(coverage)){return false}",
              "read!==capacity"):
    if probe in out:
        sys.exit("reversal incomplete: " + probe)
if out.count('if(coverage.complete!==true){return true}') != 1:
    sys.exit("reversal did not restore exactly one early return")

pathlib.Path("/tmp/dashboard-reversed.nim").write_text(out)
print("reversed copy written: /tmp/dashboard-reversed.nim")
