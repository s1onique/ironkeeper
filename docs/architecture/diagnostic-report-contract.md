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
  join; `asc`, `ascq`, `temperature`, `temperature_unit`,
  `no_exception_reported`, `reported_exception`, and `parameters` preserved
  verbatim. `0x00/0x00` means "no informational exception was reported by
  that observation at that instant" and is **not** a media-health pass. An
  observation is emitted only for a field the response actually delivered: an
  unattempted page, a guard refusal, a device rejection, a transport failure or
  a missing parameter zero leaves `asc`/`ascq` **absent** (`unavailable`), a
  malformed or truncated parameter leaves them `invalid`, and a temperature of
  `0x00` is the standard "not reported" sentinel, so it is `unavailable` with a
  reason and never an observed 0 °C. A valid measured temperature is emitted as
  measured, including a legitimate 0 °C on a page that reported it.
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

## What a surface must not do

Do not present `media_verdict: null` as a pass, do not sum background-scan
events into a defect count, do not treat `evidence_retention_completeness`
alone as roster completeness, and do not show a diagnostic operation as
evidence of surface coverage or storage admission.
