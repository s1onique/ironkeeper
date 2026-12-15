# The diagnostic report contract for operator-facing surfaces

This document is the handoff from
`ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-EVIDENCE-CORRECTION-01` to the dashboard
work. It names the fields an operator surface may present, what each one
means, and the three ways a reader can be misled by them. It is a contract,
not a design: this ACT does not implement a dashboard.

Source of the fields: the terminal receipt of a `sas_diagnostics` job, as
returned by the JSON-RPC method `attestation.report` (`result`) and by the
read-only HTTP endpoint `GET /api/v1/jobs/<job_id>`
(`terminal.diagnostic_report`). Both carry the same document; the HTTP view
omits the execution block, which is published as `terminal.execution`.

## The six dimensions are separate

`evidence_semantics` states them once, by name, and
`dimensions_are_independent` is always `true`:

| field | meaning |
|---|---|
| `execution_disposition` | what happened to the **execution**: `completed`, `refused`, `cancelled` or `failed`. `null` in a report read on its own; the receipt states it. |
| `diagnostic_completeness` | how much of the planned evidence the device answered: `complete`, `partial` or `failed`. |
| `command_roster_completion` | whether every planned question was asked: `complete` or `incomplete`. |
| `evidence_retention_completeness` | whether every returned byte was retained within the evidence budget: `complete` or `partial`. |
| `per_measurement_status` | counts per observation status plus `individual_status_per_observation: true`; every observation carries its own status. |
| `media_verdict` | always `null` here. A diagnostic operation establishes no media verdict and no surface coverage. |

Three confusions these fields exist to prevent:

* a **completed execution** may carry **partial** diagnostic evidence — the
  roster was asked in full and the device still answered less;
* a **fully retained** response (`evidence_retention_completeness: complete`)
  may still be a **prefix** the acquisition could not expand, so the page's
  own `events_complete` is the authority on roster completeness;
* an **unsupported** capability is not a measurement of **zero**: its
  observation status is `unsupported` and its value is the empty string.

## Acquisition limitations

`limitations` names every limit that applied. A length-limited page yields a
sentence that begins `acquisition of <question>:`, followed by the declared
response size, the ceiling that stopped the expansion and the reason
(`allocation_field`, `page_ceiling`, `evidence_budget`,
`expansion_already_issued`, `expansion_refused`, `expansion_failed`). A
surface must show these beside the measurement, never instead of it.

## Per-question evidence

`assessment` separates the logical questions from the commands:

| field | meaning |
|---|---|
| `planned_questions` | the plan's size (13 for `sas-used-v1`) |
| `attempted_questions` | questions for which a command reached the question |
| `answered_questions` | questions the authoritative response answered |
| `unsupported_questions` | questions whose response established non-support |
| `unattempted_questions` | questions no command was ever issued for |
| `transport_commands` | **actual** commands issued, counted per command |
| `acquisition_expansions` | expansions that were **issued** through the guarded transport |
| `refused_expansions` | expansions the guarded boundary **refused** before any command was issued |

A header probe and its expansion answer **one** question with two commands, so
`transport_commands` may exceed `attempted_questions`. An expansion that was
refused reached no device and is counted only as `refused_expansions`; the two
counters are disjoint, and their sum is the number of times the boundary was
consulted. The two responses an expansion produces are both charged to the
retention budget before the second command is built, and the parser's parameter
bound is explicit and finite (`MaxLogParameters`, derived from the 65,536-byte
maximum admissible response), so a large page is retained whole or refused in
named terms, never silently truncated.
`command_evidence` carries one row per actual command: `id` (`cmd-N` for the
planned command, `cmd-N.2` for its expansion), `question`, `attempt`, `cdb`,
`timestamp`, `outcome`, `raw_hex` and the response digests.

## Asynchronous observation status

Every member of `observations` carries `name`, `status`
(`observed`/`derived`/`unavailable`/`unsupported`/`invalid`/`conflicting`),
`value`, `unit`, `source_field`, `collected_at` and `reason`. An absent
measurement is `unavailable` with a reason, never `0`.

## Page-specific members

* `informational_exceptions` — the standard page `0x2F/0x00` under its
  canonical name, with `legacy_name: "vendor_page_2f"` so historical reports
  join. It carries `asc`, `ascq`, `ascq_meaning_established`, `temperature`,
  `temperature_unit`, `temperature_raw_encoding`,
  `temperature_at_or_below_zero`, `temperature_unavailable`,
  `no_exception_reported`, `reported_exception`, and `parameters` preserved
  verbatim. The field semantics are the standard's own (Seagate SCSI Commands
  Reference Manual Rev. J, doc 100293068, section 5.2.12, Table 312, page 338),
  and a surface must render all three of the following distinctions:

  | wire value | meaning | how a surface shows it |
  |---|---|---|
  | field absent (`temperature_raw_encoding: -1`) | the parameter length did not carry the field | no value; `unavailable` |
  | `0x00` | the **saturated** encoding: the temperature is **at or below zero** degrees, not exactly zero | `≤ 0 °C`, a bounded rendering, never a bare `0 °C` |
  | `0x01`–`0xFE` | an exact observed reading in degrees Celsius | the value with `°C` |
  | `0xFF` (`temperature_unavailable: true`) | the device could not detect a valid temperature | `unavailable`, never `255 °C` |

  The raw encoded byte travels in `temperature_raw_encoding`, so a reader can
  always check the encoding behind the interpretation, and
  `temperature_at_or_below_zero` is the flag a bounded rendering uses. The
  no-exception decision is keyed on the **ASC alone**: `asc: "0x00"` means no
  informational exception was reported by that observation, whatever `ascq`
  contains. `ascq` is always the **raw** wire byte;
  `ascq_meaning_established` states whether that qualifier actually qualifies a
  reported condition. A nonzero `ascq` beside a zero `asc` therefore has **no
  specified meaning**: preserve it verbatim, do not interpret it, and never
  render it as an exception. "No informational exception was reported" is not a
  media-health pass.

  An observation is emitted only for a field the response actually delivered:
  an unattempted page, a guard refusal, a device rejection, a transport failure
  or a missing parameter zero leaves `asc`/`ascq` absent (`unavailable`), and a
  malformed or truncated parameter leaves them `invalid`.
* `temperature` — the `0x0D` page's current temperature. The
  `scsi.informational_exceptions_temperature` observation is a **second,
  separate source** with its own instant; the two are compared, never merged.
* `self_test_history` — established tests only. `self_test_slots` is the full
  allocation roster (`unused`/`established`/`malformed`), with
  `self_test_established` and `self_test_unused_slots` as counts. An unused
  slot is not a completed test.
* `background_scan` — `status`, `events_complete` and `events`. The events are
  a partial history when `events_complete` is `false`; they are never a
  pending-defect count and a recovered event is not a currently unreadable
  sector.
* `pending_defects` — `count_observed` is the authority on whether a count
  exists. When the device rejected the subpage the classification is
  `device_rejected`, the count is the empty string and the measurement is
  unavailable. Never render it as `0`.

## Completeness of a page is not completeness of a history

`diagnostic_completeness` and `evidence_retention_completeness` describe the
**operation**: whether the planned questions were answered, and whether the
bytes that came back were retained. `background_scan.events_complete` describes
the **acquired page's** event roster. Neither is a statement about the device's
entire lifetime scan history: a complete roster of the page that was read says
that this page was read whole, not that the device recorded nothing before it,
and an acquired prefix never becomes "the device recorded no further events". A
missing page is `unavailable`, never a log containing zero events. A completed
execution may therefore carry partial evidence, and a completely retained
response may still be a prefix the acquisition could not expand.

## Historical and current interpretation are separate

A terminal receipt states what an execution established with the decoders that
ran at the time. An offline reinterpretation (`origin:
"offline_reinterpretation"`, `offline: true`) states what the corrected
decoders now make of the same captured bytes. It publishes two lists a surface
must keep apart:

| list | what it means |
|---|---|
| `inherited_limitations` | facts the **input evidence** establishes: the receipt's own recorded limitations, and the state of each question whose response the acquisition did not obtain, obtained only in part or could not interpret |
| `decoder_limitations` | what **this reading** does not claim, and which holds for every receipt |

Neither list may be manufactured. A receipt that carries no command evidence
produces no device-specific statement, a complete acquired roster produces no
incompleteness claim, and an unobserved question produces "not observed" rather
than a conclusion about the device. The pending-defect state is distinguished
the same way: an absent command is *not observed*, an unattempted one *not
attempted*, a guard refusal *not acquired*, a transport failure *acquisition
failed, support unknown*, a conclusive subpage rejection *unsupported with
provenance*, an inconclusive rejection *support indeterminate*, and a
successful measurement the *actual observed count*. `remaining_limitations` is
the union of the two lists, kept for readers of the predecessor document.

## What a surface must not do

Do not present `media_verdict: null` as a pass, do not sum background-scan
events into a defect count, do not treat `evidence_retention_completeness`
alone as roster completeness, and do not show a diagnostic operation as
evidence of surface coverage or storage admission.

Do not render the saturated zero temperature (`0x00`) as an exact `0 °C`, and
do not render the unavailable temperature encoding (`0xFF`) as `255 °C`; show
the first as a bound and the second as unavailable. Do not render a raw `ascq`
beside a zero `asc` as an informational exception, and do not present "no
informational exception was reported" as a health verdict. Do not present a
complete roster of the acquired page as the device's whole history, and do not
present an inherited limitation as a limitation of the current decoder, or the
reverse.

## A spatial distribution is bucketed by address, not by population

A chart of background-scan event addresses must divide the **address space**
into fixed-width integer intervals, never the observed events into groups of
equal size. Equal-population groups produce near-equal bar heights by
construction, so the one thing the operator needs from the chart - where the
events concentrate - is precisely what that geometry destroys.

Two modes exist, and a surface must say which one it is in:

| mode | geometry | what the buckets mean |
|---|---|---|
| geometry established | the historical addressable LBA range of the diagnostic subject | twelve intervals of approximately equal width covering the addressable medium; an event outside the range stays out-of-range and is reported, never clamped into the nearest bucket |
| geometry unavailable | the observed address range only | an explicitly labelled distribution over the range the events happen to occupy |

The second mode must not be presented as a percentage of the medium, and the
current geometry of a device must not be used to reinterpret historical
addresses: the applicability of that geometry has to be established first, not
assumed from the fact that the same stable identity is still present.

Interval boundaries are integer values and are published, not implied; the
counts conserve the authoritative roster exactly; and arithmetic stays within
the exact-integer range rather than being carried through a JavaScript number
that cannot represent a large LBA. An empty bucket in a partially acquired
roster establishes no clean region.

### The exact partition convention

One convention governs every published distribution, and it is stated in the
document itself (`partition_convention`) so an independent reader can recompute
it:

* the domain is the inclusive integer range `[lowest, highest]` of the
  observations actually parsed;
* the interval count is the **nominal** count (12) **capped by the domain
  width**, `count = min(12, max(highest - lowest, 1))`, so every interval holds
  at least one integer;
* the boundary offsets are `floor(i * span / count)` for `i` in
  `0 .. count-1`, where `span = highest - lowest`;
* interval `i` is `[lowest + offset[i], lowest + offset[i+1] - 1]`, and the
  final interval ends at `highest` exactly.

The consequences are the requirements, not accidents of the implementation:
every interval is non-empty, the intervals are strictly increasing and
therefore disjoint, no interval is duplicated, the final boundary is not
overlapped by a successor, and the union is the domain. A domain narrower than
the nominal count publishes **fewer** intervals: two intervals of the form
`[10,10]` do not partition anything, they count one address twice while a
different address falls outside the buckets altogether. Every parsed
observation is assigned to exactly one interval, `lba_observations` states the
number of parsed addresses, `lba_unparsed` states the number that could not be
parsed, and no total may be omitted.

The accumulated operating-time distribution follows the same convention in its
own source unit (`from_minutes`/`to_minutes`), with
`operating_time_observations` as its conservation total; an hour value beside
the minute boundaries is a derivation of an interval start, never a calendar
instant.

A distribution that declares `lba_partition_mode: "medium_geometry"` must also
publish the domain it partitioned (`lba_domain_from`/`lba_domain_to`) and
account for every observation outside that domain in `lba_out_of_range`; such
an observation stays out of range and is reported, never clamped into the
nearest interval. A distribution that publishes only the observed range says so
(`lba_partition_mode: "observed_range"`) and can have nothing out of range.


Accumulated operating time is the same kind of statement: the source unit is
power-on minutes, derived hours and remaining minutes are published as a
derivation, and no calendar instant is invented from an accumulated counter.
