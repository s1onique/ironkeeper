# W4 — Independent diagnostic assessment

Subject: `job-20261214T122710Z-0001`, `sas_diagnostics` on
`naa.5000c50059ad07db`. Source of every statement below: the exported receipt
`receipt/terminal.json` (13 commands, 56 observations, 41 background-scan
events). Nothing here is inferred from a build flag, a prior document or an
expectation; where the receipt does not say something, this assessment says so.

## 1. The original question

The previous full-surface campaign (`job-20261213T153619Z-0001`, a
`media_qualification` under `irk-media-qualification-policy-1`) ended with the
media verdict `INCOMPLETE` and this single reason:

```
mandatory_observation_missing:
  scsi.pending_defect_count was not observed at both points of the scan
```

That receipt is a media-qualification receipt: it carries no command roster and
no per-command evidence, so it records *that* the observation was missing but
not *why*. The diagnostic receipt answers the why directly, because it records
the command, the CDB, the returned sense and the decoding outcome.

## 2. Answer: the device rejects the pending-defects subpage

`scsi.pending_defect_count` is sourced from `LOG SENSE` page `0x15` subpage
`0x01`, parameter `0x0000`. In this receipt that command is `cmd-11`:

| field | value |
| --- | --- |
| command | `LOG SENSE 0x15/0x01` |
| CDB | `4d005501000000040000` |
| support | `observed_unsupported` |
| outcome | `device_rejected` |
| sense class | `invalid_field` |
| sense | `sense_key=0x05 asc=0x24 ascq=0x00` |
| rejected field | `subpage code` (CDB byte 3) |
| requested / available / raw | `1024` / `0` / `0` bytes |

and the observation itself is recorded honestly rather than as a zero:

```
scsi.pending_defect_count  status=unavailable  value=""  unit=defects
source_field 0x15/0x01 parameter 0x0000 via cmd-11
reason: "the device rejected the subpage code field of this request, which is
         CDB byte 3 (sense_key=0x05 asc=0x24 ascq=0x00)"
```

`0x05/0x24/0x00` is ILLEGAL REQUEST / INVALID FIELD IN CDB, and the decoder
localised the invalid field to the **subpage code byte**. The device therefore
does not implement subpage `0x01` of log page `0x15`: it answered the command,
it did not ignore it, and it named the field it refused.

**Classification among the seven candidates the instruction names:**

* **Command rejection — yes, and this is the observed mechanism.** The command
  reached the device, a CHECK CONDITION came back, and the sense names the
  refused CDB field. `command_rejected` is `false` in the receipt because the
  *command* is supported while a *field value* is not; the receipt carries the
  finer distinction (`field_rejected: "subpage code"`) instead of collapsing the
  two, and this assessment keeps that distinction too.
* **Unsupported diagnostic page — yes, and this is what the rejection means.**
  The rejection is positive evidence of non-implementation, not an absence of
  evidence: the drive named the subpage-code field as invalid. The parallel
  observation `scsi.capability.15_01` is `unsupported` for exactly that reason.
* **Supported but unavailable observation — no.** That category would apply to
  a page the device serves but whose value cannot be extracted. Here the device
  serves nothing at subpage `0x01`; `available_length` is `0`.
* **Transport failure — no.** Thirteen of thirteen commands were issued, no
  transfer failed (`failed_pages: 0`), no command was left unattempted
  (`unattempted_commands: 0`), and the same page `0x15` at subpage `0x00` was
  answered on the same descriptor seconds earlier. The path to the device
  works.
* **Malformed or truncated response — not for this command.** `raw_bytes: 0`
  for `cmd-11`: there is no response body to be malformed. (A malformed
  response *does* affect a different page — see §4.)
* **Decoder defect — no.** The decoder produced the sense, the sense class, the
  rejected field, the byte counts and a fail-closed `unavailable` status with a
  reason that matches the bytes. A decoder defect would mis-state one of those;
  none is mis-stated, and the same decoder correctly decoded eleven other pages
  in the same run.
* **Successfully observed pending-defect count — no.** `count_observed: false`,
  `count: ""`, `records_complete: false`. No count exists and none is claimed.

**One sentence.** The pending-defect count was unavailable because this
firmware rejects `LOG SENSE 0x15/0x01` — the subpage that carries it — with
ILLEGAL REQUEST / INVALID FIELD IN CDB at the subpage-code byte, so the
observation is unavailable on this device by design of the device, and the
previous campaign's `INCOMPLETE` verdict was the truthful outcome rather than a
tool failure.

## 3. The three dispositions, kept apart

| disposition | value | basis |
| --- | --- | --- |
| execution | `completed` | `execution.state=completed`, `admission_refused=false`, `stop=gsComplete`, `roster_exhausted=true`, `service_disposition="completed"`, unit `Result=success`, `ExecMainStatus=0` |
| diagnostic completeness | `partial` | 13/13 planned and issued, 10 answered fully, 3 unsupported pages, 1 advertisement not complete, `missing_measurements=["background_scan"]`, `enumeration_problems=1` |
| media verdict | unchanged, not claimed | `media_verdict=null`; the diagnostic establishes no surface coverage and no media acceptance. The historical `INCOMPLETE` verdict on `job-20261213T153619Z-0001` is untouched and was not re-adjudicated. |

The receipt states the boundary itself: *"a diagnostic operation establishes no
surface coverage and no media acceptance"*. `sas-used-v2` was not activated; the
profile in force is `sas-used-v1`.

## 4. The one real malformation, and what it does not affect

Page `0x15/0x00` (SAS Background Scan results) **is** supported, but its
parameter list does not close inside the response: `cmd-10` returned the full
1024 requested bytes (`available_length=1024`, `raw_bytes=1024`) and the
decoder reports `parameter 0x002A runs past the end of the page`, giving
`outcome=truncated`, `background_scan.outcome=malformed` and
`events_complete=false`. The scan results are therefore partially reported, not
absent, and `background_scan` is the single entry in `missing_measurements`.
This is a **separate** limitation from §2: it explains why background-scan
*history* is incomplete, and it does not explain the pending-defect answer,
which comes from a different subpage that the device refuses outright.

The two other unsupported pages are `0x00/0xFF` (`cmd-2`, subpage-code field
rejected) and `0x0E/0x00` (`cmd-8`, same sense). The `0x0E/0x00` rejection is
why `scsi.start_stop_count`, `scsi.load_unload_count` and the two specified
cycle counts are `unavailable` rather than zero: the device has no `0x0E` page
for them and the receipt does not invent values. The `0x00/0xFF` rejection is
the single advertisement the assessment counts as not established
(`enumeration_problems=1`; `declared_length=0`, `pairs=0`,
`outcome="not_attempted"`).

## 5. Telemetry, from actual observations only

**Background-scan history.** Status `waiting_bms_interval_timer`; accumulated
power-on `2081448` minutes (`34690` hours); `scans_performed=1594`,
`medium_scans_performed=1594`; `scan_progress_percent=0.00`. 41 scan events
were decoded before the page ran out, each carrying its LBA, power-on minutes,
sense and reassignment status; every decoded event is
`recovered_via_rewrite_in_place` (`sense_key=1 asc=23 ascq=1`, `recovered=true`,
`unresolved=false`). `events_complete=false`, so this is a partial history and
is reported as one.

**Error counters** (monotonic, `outcome=observed` for all three directions):

| direction | corrected total | uncorrected total | bytes processed | correction invocations |
| --- | --- | --- | --- | --- |
| write | 0 | 0 | 85,837,179,589,912 | 0 |
| read | 1,950,544,535 | 0 | 1,433,037,704,762,096 | 0 |
| verify | 796,988,762 | 0 | 305,229,452,611,080 | 1 |

The uncorrected totals are zero in all three directions. The corrected read and
verify totals are large; they are read-error counters that include corrected
errors, and this assessment does not convert a large corrected counter into a
health verdict — it records the values and leaves the media question to the
media policy, which this operation may not answer.

**Temperature.** `scsi.temperature_current = 29 °C`, `kind=gauge`,
`outcome=observed`, from page `0x0D/0x00` (`cmd-7`).

**Self-test history.** 20 entries from page `0x10/0x00` (`cmd-9`); every entry
is `result=completed` with result code 0, `sense_key=0 asc=0 ascq=0` and no
first-failure LBA. Entry 1 is a `background_long` test at `34063` power-on
hours; the remaining entries are the device's `default` slots, whose own
power-on fields read `0`. No entry reports a failure, an aborted test or an
in-progress test (`in_progress=false` throughout).

**Non-medium errors.** `scsi.non_medium_errors = 55887`, monotonic,
`observed`, from page `0x06/0x00` (`cmd-6`).

**SAS transport telemetry.** Page `0x2F/0x00` (`cmd-13`) returned two parameter
codes (`1` and `2`), 104 bytes each, preserved in `port_parameters` as an
inventory of parameter codes and bytes. They are **not decoded**, by stated
limitation: *"the protocol-specific port page is preserved as an inventory of
parameter codes and bytes; per-PHY counters are observed through sysfs and are
never decoded from those bytes"*. No transport error-rate value is claimed from
those bytes and no per-PHY error claim is made in this assessment. The second
stated limitation — that this decoder does not read the informational-exceptions
log page, so no informational-exception observation is claimed — is likewise
respected.

**Lifetime.** The device exposes no `0x0E` page, so manufacture year/week and
all four cycle counters are `present=false` / `unavailable`, not zero.

## 6. What this assessment does not claim

* It does not claim the medium is healthy or unhealthy. `media_verdict` is
  `null` and the historical `INCOMPLETE` verdict stands unchanged.
* It does not claim the pending-defect count is zero. No count was observed and
  the absence is carried as `unavailable`, never as `0`.
* It does not claim the background-scan history is complete. The page is
  malformed and `events_complete=false` with 41 events decoded.
* It does not claim SAS transport health from page `0x2F/0x00` bytes, which this
  decoder deliberately does not interpret.
* It does not attribute the previous campaign's gap to the tooling. The evidence
  shows the device refused the subpage; the previous verdict was correct, and the
  new evidence explains it rather than overturning it.
* It does not claim the previous campaign issued the same command roster: that
  receipt carries no roster. What is established is the device's present answer
  to the command that carries the observation, and that answer is a rejection.
