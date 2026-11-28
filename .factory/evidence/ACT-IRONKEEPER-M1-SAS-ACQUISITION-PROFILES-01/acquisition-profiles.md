# The acquisition profiles and the scope record

## The profiles

| Profile | Command | Scope name |
|---|---|---|
| core | `smartctl -a --json=ov DEVICE` | `core_smart` |
| background | `smartctl -i -l background --json=ov DEVICE` | `extended_background` |
| sasphy | `smartctl -i -l sasphy --json=ov DEVICE` | `extended_sasphy` |
| defects | `smartctl -i -l defects --json=ov DEVICE` | `extended_defects` |
| capacity | `sg_readcap --readonly --long --json DEVICE` | `capacity` |

An ATA or an NVMe device keeps `smartctl -x --json=o DEVICE` for its
core acquisition. The whole extended output is never requested in one
command, and a counter-reset variant is never invoked.

The profiles live in `src/ironkeeper/storage/profiles.nim`. The
argument list of a profile is closed: there is no way to pass an
arbitrary argument to the tool, and there is no plugin mechanism.

## The scope record

`src/ironkeeper/storage/scopeexecution.nim` runs one scope. It owns:

* the identity check **before** and **after** the invocation;
* the continuation decision, which is a single decision that every
  refusal sets;
* the evidence artefacts of the scope, which are named after the scope
  and are therefore never overwritten by another scope;
* the scope record itself.

The scope record is published in the `acquisition_groups` member of the
observation document, and it carries:

| Member | Meaning |
|---|---|
| `scope` | the stable wire name of the scope |
| `requested` | whether the operator requested the scope |
| `invoked` | whether the tool was actually invoked |
| `command` | the actual invocation |
| `outcome` | the outcome of the process |
| `exit_status` | the exit status of the process |
| `state` | `complete`, `partial`, `unsupported` or `not_requested` |
| `attribution` | `bound` or `refused` |
| `observation_count` | how many observations the scope produced |
| `reasons` | why the scope is not complete |
| `findings` | the findings of the scope |
| `evidence` | the names of the evidence artefacts of the scope |

## The rules of the scopes

1. A successful core acquisition remains complete when an independent
   optional acquisition fails.
2. A failed extended acquisition remains explicitly partial.
3. The completeness of the collection is derived from the scope that was
   actually requested.
4. An unrequested operation is not a failed operation: it is reported as
   `not_requested`.
5. `unsupported` requires positive evidence of an unsupported
   capability. The only marker that Ironkeeper accepts is the exact
   line that the tool prints for the background scan results log.
6. The exit bit 2 alone does not establish an unsupported capability.
7. A missing observation never becomes an observed zero.
8. The health-only exit bits keep their existing semantics.
9. No successful acquisition erases an earlier failure.
10. No failing acquisition contributes a fabricated measurement.

## The CLI contract

```sh
ironkeeper device inspect --wwn WWN --smart --capacity --allow-wake --json
ironkeeper device inspect --wwn WWN --smart --smart-extended --capacity --allow-wake --json
```

* `--smart-extended` requires `--smart`; the combination without it is
  refused as an invalid invocation.
* An active profile always requires `--allow-wake`.
* The passive inspection stays passive: it runs no scope.
* No arbitrary `smartctl` argument is exposed.
