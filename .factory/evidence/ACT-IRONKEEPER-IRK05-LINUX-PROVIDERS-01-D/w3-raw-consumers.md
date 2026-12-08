# W3 — The raw-consumer provider

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## What was missing

The provider vocabulary declared `pvRawConsumers` — "the raw consumers of the
device" — and listed it among the obligations an **intrusive** operation
requires. It was never constructed, so the reconciliation emitted a
`poNotReported` placeholder for it: an intrusive collection always reported
an obligation nobody had answered.

The gap is real. The kernel block graph names the **devices** that consume a
device — a device-mapper mapping, an MD array, a multipath aggregate. It does
not name the **processes** that hold a block device open directly: a process
that opens `/dev/sdb` and reads from it leaves no trace in sysfs. Such a
process is a consumer of the medium, and an intrusive operation must know
about it.

## The construction

A new module, `src/ironkeeper/storage/ownership/rawconsumers.nim`, owns the
observation. It has one reason to change: it answers "which processes hold
this device open".

### The identity of a descriptor is its device number

The kernel publishes the device number of a block-device descriptor in the
descriptor's own `fdinfo`:

```
pos:	0
flags:	020000
mnt_id:	9
ino:	1234
dev:	8:16
```

That is what the observation reads. The **pathname** the descriptor link
happens to point at is not used: a link is a name, and a name can be replaced
between the moment it is read and the moment it is acted upon.

An `fdinfo` that carries no device line describes a descriptor that is not a
block device — a socket, a pipe, a file, a character device. That is not a
failure; it is simply not a block-device consumer. An `fdinfo` that **cannot
be read** is an access failure, and it is reported as one: it is never read
as "this descriptor holds nothing".

### The ownership is propagated through the canonical graph

The set of devices whose consumer is a consumer of the subject is the
subject itself, its partition descendants (`descendantsOf`) and every device
that transitively depends on it (`dependentsOf`). Both traversals are the
**canonical** graph's own — `ironkeeper/storage/ownership/graph.nim`.

**No parallel dependency graph was introduced.** A second graph would be a
second authority about which device depends on which, and the two could
disagree.

### The three outcomes of a descriptor read are kept apart

`readDescriptorNames()` distinguishes:

| Outcome | Meaning |
| --- | --- |
| `ok` | the descriptor directory was read |
| `exited` | the process **disappeared** between the enumeration and the read — a race |
| neither | the descriptor directory could not be read — an **access failure**; the process may hold the device |

A process that exited is not a permission failure, and an access failure is
not an absence of a consumer.

### The guard's own descriptors are excluded, but only established ones

The pass that performs the observation holds descriptors of its own. Those
are not external consumers, and a pass that reported them as such would
block every operation on the device it was asked to examine.

The exclusion is made **only** for the descriptors whose identity and
ownership are established — the device numbers this invocation resolved and
opened. A descriptor of this process that is **not** in that set is reported
as a consumer, because dropping it would be a guess.

### No universal absence is inferred

The enumeration is a **point-in-time** view of a moving host. It cannot
establish that a device has *no* consumer: a process that opens the device a
microsecond after the enumeration is not in the inventory, and a process that
holds it through an interface this enumeration does not reach is not in the
inventory either.

So the provider never reports a complete "the device has no consumer":

* with **no** consumer seen, the outcome is `poPartial` and the reason says
  the enumeration is a point-in-time view;
* with a **positive** consumer, the outcome is `poComplete` only when the
  coverage was complete, and `poPartial` otherwise — a positive consumer
  survives an unrelated observation failure.

### The provider is wired into the pass, not beside it

`src/ironkeeper/storage/ownership/collect.nim` runs the observation **inside**
the pass, over the same observation environment the pass already reads
(`roots.procRoot`), and its records join the pass before it is finalised like
every other observation.

It runs only when the pass **undertook** `pvRawConsumers`:

```nim
if request.undertaken.anyIt(it == pvRawConsumers):
```

A passive pass does not report an obligation it never undertook, and an
intrusive pass does not skip one it promised.

A consumer is a **blocker**: "the process 101 (consumer-of-the-device) holds
the subject open through the descriptor 3".

## The witnesses

The witnesses use an **invocation-owned** procfs tree: a directory this suite
creates, naming the processes, the descriptors and the device numbers the
observation is to see.

| # | Case | What it establishes |
| --- | --- | --- |
| 1 | another process holds the selected block device | found; names the process, the device, the registration and the command; published as evidence and as a finding |
| 2 | another process holds a **partition** of the selected disk | a consumer, propagated through the canonical graph |
| 3 | a consumer holds an **unrelated** device | not a consumer of the subject |
| 4 | the process **exits** during the observation | reported as exited — never as an access failure, never as an absence |
| 5 | the descriptor inventory is **inaccessible** | reported as neither exited nor read |
| 6 | the process enumeration is **incomplete** | the provider is `poUnavailable`; never an empty process list |
| 7 | the **PID identity changes** | the observation names the process whose inventory it actually read |
| 8 | the **guard's own descriptor** | excluded when its ownership is established; **reported** when it is not |
| 9 | a **positive consumer survives** an unrelated observation failure | the consumer that was seen is a consumer, whatever else could not be read |
| 10 | **no universal absence** | the provider does not claim completeness, and the reason says "point-in-time" |

### A failing witness disclosed a real behaviour

The first version of case (4) created the process directory, so the
observation correctly reported an *unreadable inventory* rather than an
*exit*. The fixture was corrected — the directory is **not** created —
because a process that was enumerated and is gone by the time its descriptors
are read is exactly what the race looks like to the observation.

The production behaviour was not changed to make the witness pass; the
witness was corrected to describe the race it was meant to describe.

## The result

```
ok   storage-ownership (454 checks, 893 ms)
ok   unit-suites
exit 0
```

The ownership suite rose from 433 to 454 checks: the twenty-one new
raw-consumer witnesses.

`nim check` on `rawconsumers.nim` and on `collect.nim` is clean.

Three Nim-2.2.4 compile issues were fixed along the way: the `sort`
overload needed `algorithm` imported, the `seq[string]` inference needed an
explicit local, and `pcLink` does not exist in this Nim version — the
descriptor directory entries are taken by name, because every entry of that
directory **is** a descriptor.

## What is not claimed

* The **native** end of this work — a real process holding a real block
  device, observed on a real host — is not established here. This host has no
  Linux block-device fixtures and no authorised native runner in this
  session. The native fixture rows belong to the authorised native CI
  environment and to the final qualification item.
* The module reads **procfs of one environment**: the `procRoot` the pass
  already reads. It never enters a namespace, never changes a namespace
  membership and never opens a device.
