# 01 — Design and implementation

## Scope

Presentation only. The ACT authorised the embedded dashboard HTML, CSS
and JavaScript, presentation-specific helpers and presentation
regressions. No scanner, SCSI transport, diagnostic acquisition,
ownership policy, worker lifecycle, checkpoint architecture, receipt
schema, media evaluator or profile activation was touched, and no
existing projection field was added.

## Files

| File | Change |
|---|---|
| `src/ironkeeper/service/dashboardstyle.nim` | new — the presentation vocabulary (tokens, component styles) has one owner |
| `src/ironkeeper/service/dashboard.nim` | reworked markup, layout, inventory, detail region and label translation |
| `tests/unit/dashboard_badge_tests.nim` | two literal palette pins retargeted (see Qualifying decisions) |

The stylesheet was extracted so the visual vocabulary is a small,
cohesive module rather than another few hundred lines inside the
embedded document builder. It owns colour and geometry; it makes no
decision about evidence.

## Visual system

A dark engineering appearance, with system sans-serif headings and
prose and monospace reserved for identifiers, exact numeric values and
raw evidence. Numeric columns are tabular-aligned.

The semantic colour contract is enforced by naming, not by convention:
green for a positively established result, amber for incomplete
evidence or attention, red for an established adverse condition or
execution failure, blue for an active or informational state, grey for
unassessed, unavailable or not applicable. Transport colours (SAS,
SATA, NVMe) are a separate scale and never encode status. Every
meaningful status carries a textual label, so colour is never the only
carrier.

A deliberate consequence: a full surface-coverage bar may be green
while the media verdict reads `INCOMPLETE` in amber. Coverage and
verdict are drawn from different fields and are never collapsed into
one indicator.

## Header

Product name, service availability, runtime/environment identity,
candidate indicator (only where established, never inferred from the
port number), the embedded source commit, device and active-operation
counts, and observation freshness. Copied inventory, historical
receipts and offline interpretations are labelled as such, so a live
service state cannot be confused with preserved evidence.

## Fleet overview

Compact metrics derived from the real projections: total devices, the
SAS/SATA/NVMe distribution, raw detected capacity, devices with
historical surface evidence, devices with historical diagnostic
evidence, unassessed devices, devices requiring attention and active
operations. Capacity is labelled TiB in binary and TB in decimal, and
raw capacity is stated to be raw — not usable pool capacity.

Against the laboratory snapshot the page reports 15 devices (SAS 8,
SATA 5, NVMe 2), 1 with surface evidence, 1 with diagnostic evidence,
14 unassessed, 1 requiring attention and 0 active operations. These are
computed from the projections at render time; none of the numbers is a
literal in the source.

## Attention first

Active operations and attention-requiring devices are presented above
ordinary inventory. The ordering uses the existing attention decision
and its reason codes. No health score and no new assessment policy was
introduced. Evidence limitation, unsupported capability, execution
failure and an actual adverse media observation are separate
## Inventory

Uniform summary cards: device name and vendor/model, protocol and
capacity, surface summary, diagnostic summary, active operation with
real progress where one exists, a compact attention indicator and detail
navigation. Each field appears once. Long identities wrap predictably
and long identifiers cannot escape their container.

Unassessed devices read `Surface — Not assessed` and
`Diagnostics — Not assessed`. The attribution explanation is stated once
at the top of the inventory instead of being repeated fifteen times.

Geometry is fixed by the grid, not by content: cards align to
`align-items:start`, so one assessed device cannot stretch its row
mates, and detailed evidence cannot widen the grid. Cards target roughly
160–220 CSS pixels at desktop widths and the column count falls as the
viewport narrows; no fixed height clips content.

A table/list view presents the same population with columns
`Device | Protocol | Capacity | Surface | Diagnostics | Attention |
Operation`. Grid and list are two renderings of one filtered population
and one selection mechanism — not two code paths that could drift.

Ordering is deterministic: active operations, then attention-requiring
devices, then devices with established historical evidence, then the
rest; device-name ordering is available as an alternative. Sort, filters
and view mode survive a compatible refresh. A replacement device that
takes over a kernel name does not inherit transient detail selection —
stable identity association remains authoritative.

## Detail region

Selecting a device opens a dedicated, non-modal region beside the
inventory (full width at narrow viewports), not an expanded card. Four
tabs share one selected-device identity:

- **Overview** — coverage and the separate media verdict, historical
  thermal range, grown defects and their change, non-medium errors,
  diagnostic completeness, current operation, primary attention reason.
  Historical observations are labelled historical and are never
  presented as current health.
- **Surface** — execution, requested/covered bytes, capacity, coverage,
  duration, throughput, direct I/O, thermal statistics, reader errors,
  SMART comparisons, media verdict, reason codes, checkpoint durability
  and observation timestamp. An unavailable reader-error count stays
  unavailable: unchanged SMART counters do not establish an absent
  count.
- **Diagnostics** — execution and completeness, capability matrix,
  lifetime telemetry, self-test history, informational exceptions,
  background-scan history, acquisition limitations. The bound corrected
  interpretation is the readable default, explicitly labelled
  `Corrected offline interpretation`, with the original interpretation
  and the acquisition evidence one step away. The difference between the
  original malformed classification and the corrected decoder's
  truncated-acquisition reading is stated in place.
- **Evidence** — provenance inspector: stable identity, historical job,
  registration and kernel identity, original receipt digest, acquisition
  timestamps, corrected interpretation digest, decoder implementation
  commit, interpretation timestamp, applicability and limits, and
  bounded raw evidence access. Raw enums and verbose explanations live
  here, and nowhere else.
