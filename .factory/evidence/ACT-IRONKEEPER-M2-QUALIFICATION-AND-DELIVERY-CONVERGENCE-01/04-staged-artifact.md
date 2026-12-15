# 04 — Staged production candidate

## 1. Build

Built from a clean clone at `/root/irk-final-build` using the authoritative build
process with the exact final source subject, pinned Nim 2.4.2, ORC, native Linux
amd64, `IRK_BLKID=1`, the correct dependency include path and an explicit
embedded source identity. Exactly one authoritative successor was produced; no
second indistinguishable candidate was created.

## 2. Executable identity

| Property | Observed |
|---|---|
| Path | `/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/ironkeeper` |
| SHA-256 | `4b15eea8a0b28bb10f168aa8b58ce78e20311f7f10bae647c41936fb9f3c29f3` |
| Size | 4 207 952 bytes |
| ELF architecture | ELF64, x86-64, native amd64 |
| Build ID | `a1579d86…` |
| Embedded source commit | `ed9d1adca508b9cab1fb87384a984d79229a2792` |
| Build variant | `production` |
| Source qualification metadata | `source_qualified=true` |
| libblkid | linked, 2.41.5 |
| Metadata-writing interfaces | absent |
| Test and fixture seams | 0 hits, with a detecting control |

The seam-exclusion check has a **detecting control**: the same detection
procedure finds 1 seam in the testing build, so the 0-hit production result is a
measurement and not a vacuous scan. The embedded `source_qualified=true` field is
recorded as metadata only and is not treated as a substitute for the W3 gate
matrix (see `03-final-subject-and-gates.json`).

## 3. Detector applicability

The conserved seven-entry residual-detector record
(`9ca2dbe6f7aeb8ba19395c06f7ba1d4398844d3cba58fe1a0f3f7205a27da06c`, held at
`/var/lib/ironkeeper/qualification/residual-detectors.record`) was reconciled
against the candidate's actual linked libblkid implementation and configuration.

| Property | Observed |
|---|---|
| Record entries | 7 |
| libblkid implementation | 2.41.5 |
| Candidate linkage | 2.41.5 |
| Applicability | established |
| Campaign repeated | no |

The dashboard change does not alter the residual-detector surface, so repeating
the native detector campaign was not justified. No detector qualification was
created or promoted.

## 4. Corrected offline interpretation

Produced with the final-subject reinterpretation executable against an immutable
copy of `job-20261214T122710Z-0001/terminal.json`.

| Property | Value |
|---|---|
| Interpretation sha256 | `4b18a53e…` |
| Source | immutable `0444` copy |
| Original receipt sha256 | `61cbc4a2cb860cfe01d823c040873bbbb377e2d6288bc408c25a3bdbc2ec548f` |
| Original receipt after | unchanged |
| Origin | `offline_reinterpretation` |
| Job identity | `job-20261214T122710Z-0001` |
| Decoder implementation commit | final subject `ed9d1ad` |

Semantics carried:

- 41 validated background events
- 1 024 captured bytes
- 49 172 declared bytes
- 48 148 unretrieved bytes
- partial acquisition
- pending-defect count unavailable
- one established self-test and 19 unused slots
- informational exceptions ASC 0x00 / ASCQ 0x00
- reported informational-exceptions temperature 29 °C
- no invented acquisition and no new media verdict

The original surface verdict remains **INCOMPLETE**. The historical acquisition
remains historical and is not upgraded by reinterpretation.

## 5. Staged directory

`/root/ironkeeper-staging/ed9d1adca508b9cab1fb87384a984d79229a2792/`

| File | Identity |
|---|---|
| `ironkeeper` | sha256 `4b15eea8…`, mode `r-xr-xr-x` |
| `ironkeeper-reinterpret` | 574 632 bytes |
| `interpretation.json` | sha256 `4b18a53e…`, mode `r--r--r--` |
| `original-receipt-immutable-copy.json` | mode `r--r--r--` |
| `reconciled-candidate-residual-detectors.record` | 919 bytes |
| `gate-matrix.json` | 2 997 bytes |
| `MANIFEST.sha256` | 989 bytes |
| `HANDOFF.md` | 2 717 bytes, includes rollback instructions |

Staged bytes were verified against authoritative build outputs.

Four older staging directories were marked **SUPERSEDED** and unauthorized for
deployment. They are preserved rather than deleted, so that the supersession
record is inspectable and no historical candidate silently disappears.
