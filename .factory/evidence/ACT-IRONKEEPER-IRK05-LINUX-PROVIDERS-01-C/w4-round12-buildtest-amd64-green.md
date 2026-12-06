# W4 round 12 — `build and test (amd64)` is fully GREEN at `ed26173`

Run `47604897972`, subject `ed26173`, job `145941177392` — **completed success**,
all 23 steps green:

| Step | Name | Conclusion |
| --- | --- | --- |
| 3–7 | pinned toolchain, PCRE runtime, environment record, pinned dependencies | success |
| 8 | Type-check, build and test | success |
| 9 | Verify the embedded schemas match the repository | success |
| 10 | Check the storage observation fixtures | success |
| 11 | Identify the build variants | success |
| **12** | **Check the storage non-vacuity witnesses** | **success** |
| **13** | **Fault-inject the production gates** | **success** |
| 14 | Check the CI toolchain bootstrap | success |
| 15 | Check the requalification decision | success |
| 16 | Check the qualification input integrity | success |
| 17 | Install the independent schema validator | success |
| **18** | **Independent schema validation and cross-check** | **success** |
| 19 | Release-mode compilation | success |
| 20 | Record the executable identity | success |
| 21–22 | Collect diagnostics, upload the build evidence | success |

## Receipt rows this changes

* `FULL_MUTATION_RESULT` — the storage non-vacuity witnesses and the fault-injection
  gate **passed on amd64** at `ed26173`. No full-gate verdict is claimed for arm64,
  whose build-and-test job was still executing when this session ended.
* `SCHEMA_AND_VALIDATOR_RESULTS` — independent schema validation and cross-check
  **passed** (step 18), alongside the separately-concluded `validator qualification`
  job `145941177622`.
* `TARGETED_MUTATION_RESULTS` — the non-vacuity witness gate passed on amd64.

## Still not claimed

`build and test (arm64)` `145941177552` was still executing step 12 when this session
ended, so **the overall `ci` run verdict is not claimed**, and no arm64 verdict is
claimed for the mutation, fault-injection or independent-schema gates.
