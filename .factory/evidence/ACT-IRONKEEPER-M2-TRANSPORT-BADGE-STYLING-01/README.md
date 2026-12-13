# ACT-IRONKEEPER-M2-TRANSPORT-BADGE-STYLING-01 — transport badge styling

## Scope

Colour the device transport badge of the embedded dashboard by transports
and by nothing else. The change is confined to the presentation of the
existing badge:

* `src/ironkeeper/service/dashboard.nim` — the design tokens, the four
  badge classes, the compile-time badge table and the derivation of the
  class from the normalized transport value.
* `tests/unit/dashboard_badge_tests.nim` — the bounded rendering test.
* `tests/unit/all_unit_tests.nim` — the suite registration.

Inventory collection, device classification, ownership, attestation,
worker supervision and the backend contracts are **not** modified. The
device payload the service publishes is unchanged: the badge class is
derived in the document from the `protocol` value that was already there.

## The mapping

| transport (`d.protocol`) | class | token | colour |
|---|---|---|---|
| `nvme` | `t-nvme` | `--transport-nvme` | `#a371f7` violet |
| `sata` | `t-sata` | `--transport-sata` | `#79c0ff` sky blue |
| `sas` | `t-sas` | `--transport-sas` | `#39c5cf` teal |
| `unknown`, unavailable, `scsi`, empty | `t-unknown` | `--transport-unknown` | `#8b949e` neutral grey |

`transportBadgeClass` is the single derivation; the JavaScript table the
document carries is generated from the same table at compile time, so the
tested derivation and the rendered derivation cannot drift apart. The
neutral class is the fallback, never a fourth transport colour.

The document's lookup reads only the table's **own** keys. A plain table
read would accept an inherited `Object.prototype` property, so
`constructor` rendered as `pill function Object() { [native code] }` and
`__proto__` as `pill [object Object]`; both now resolve to the neutral
class, like any other string the table does not carry.

Every badge class sets `color` and `border-color` from a token and
nothing else: `.pill` keeps `border:1px solid`, `border-radius:999px`,
`padding:2px 10px` and `font-size:12px`, the label is the unchanged
lowercase `protocol` string, and the placement in the card header and the
card layout are untouched. No inline style is introduced.

## Readability against the existing dark theme

WCAG 2 relative-luminance contrast, computed by the test from the tokens
the document itself declares:

| colour | vs `--panel` `#161b22` | vs `--bg` `#0d1117` |
|---|---|---|
| `#a371f7` nvme | 5.16:1 | 5.64:1 |
| `#79c0ff` sata | 8.89:1 | 9.73:1 |
| `#39c5cf` sas | 8.29:1 | 9.07:1 |
| `#8b949e` unknown | 5.62:1 | 6.15:1 |

The bar in the test is 4.5:1, the WCAG AA requirement for the 12px text
of the badge. The four colours are pairwise distinct and none of them is
a status token (`--ok`, `--warn`, `--bad`, `--info`), so a transport
colour cannot be read as a health, ownership, eligibility or operational
verdict.

## Gates

* `suite-pass.log` — the bounded suite on the production module:
  `ok dashboard-transport-badge (44 checks, 0 ms)`, exit 0.
* `served-dashboard.html` — the served document, dumped byte-for-byte from
  the exported `DashboardHtml` constant that `service/http.nim` answers
  with. The capture ends in the single trailing newline the document
  actually carries; it is re-dumped at a commit that changes the document
  and never edited by hand.
* `nim c ... src/ironkeeper.nim` — the executable compiles with the
  change (`BUILD_OK`); no backend module changed.

## The executed function

The suite cuts `transportBadge` and its table out of the served document,
executes that text in a JavaScript host if the workstation has one
(`node` when installed, otherwise the system's `osascript -l JavaScript`
on macOS) and checks the class for `nvme`, `sata`, `sas`, the empty
string, `scsi`, `constructor` and `__proto__`. A JavaScript runtime is
**not** a dependency of Ironkeeper: a workstation without a host prints
`inconclusive` and the source check still runs. This is engine-level
qualification of the served function, **not** live browser verification:
no browser was driven, and the visual attestation on the deployed
dashboard remains the operator's step.

## Non-vacuity witnesses

Each reversal was applied to the production module, the suite was run,
the failure was recorded, and the implementation was restored.

1. `reversal-mapping.log` — the nvme rule was made to emit `t-sata`.
   3 of the checks fail, including the mapping and the document's table.
2. `reversal-colour.log` — the violet token was dimmed to `#8957e5`.
   The contrast checks fail at 3.75:1 on a card and 4.11:1 on the page.
3. `reversal-own-property.log` — the own-key lookup was replaced with the
   plain table read. 3 of 44 checks fail: the source check, and the
   executed badge of `constructor` (`pill function Object() {...}`) and of
   `__proto__` (`pill [object Object]`).

## Environment notes

* The aggregate unit suite does **not** compile at the subject's
  predecessor HEAD, independently of this change:
  `tests/unit/service_durability_tests.nim` imports
  `syncFailureInjected`, which `service/atomic.nim` declares only under
  `when defined(ironkeeperTestSeams)`. That breakage belongs to the
  in-flight durability work and is neither touched nor hidden here. The
  new suite is exercised through its own driver against the production
  module, and is registered in `all_unit_tests.nim` for the aggregate
  run.
* The workstation cannot write `~/.cache/nim`, so every compile in this
  bundle used `--nimcache` inside the workspace and the vendored
  `.deps/jschema` on the path.
