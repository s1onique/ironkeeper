# W4 round 10 — `ed26173` ci run: four jobs green, build-and-test still running

Run `47604897972`, subject `ed26173`, read at the point this session ended:

| Job | Job id | Conclusion |
| --- | --- | --- |
| libblkid provider (amd64) | `145941177589` | **success** |
| libblkid provider (arm64) | `145941177573` | **success** |
| validator qualification | `145941177622` | **success** |
| secret scan | `145941177586` | **success** |
| build and test (amd64) | `145941177392` | **still running** |
| build and test (arm64) | `145941177552` | **still running** |

`kernel-qualification` at `ed26173` (run `47604898018`) concluded **success**, the
sixth consecutive green subject.

## What is NOT observed

The `build and test` jobs were **still in progress** when this session ended. Their
remaining steps include `Check the storage non-vacuity witnesses`, `Fault-inject the
production gates`, `Check the requalification decision`, `Independent schema
validation and cross-check` and `Release-mode compilation`. **No verdict is claimed
for any of them at this subject**, and `FULL_MUTATION_RESULT` therefore remains
unexecuted for `ed26173`.

The overall `ci` run verdict is consequently **not claimed** — four of its six jobs
are green and two were still running.

## What IS established

* `LIBBLKID_NATIVE_QUALIFICATION` — **passed** on amd64 and arm64.
* `NATIVE_DEVICE_ABI_QUALIFICATION` — **passed** and durable across six subjects.
* `SCHEMA_AND_VALIDATOR_RESULTS` — validator qualification **success**.
* `SECRET_SCAN_STATUS` — **success**.
