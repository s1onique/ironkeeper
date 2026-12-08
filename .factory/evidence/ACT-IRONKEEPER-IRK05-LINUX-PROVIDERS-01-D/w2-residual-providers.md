# W2 — The three residual-ownership providers

ACT-IRONKEEPER-IRK05-LINUX-PROVIDERS-01 — CONTINUATION D.

## What was missing

The closed provider vocabulary already declared the three residual-ownership
obligations:

```
pvZfsResidualLabel   ## The residual ZFS label inspection.
pvLvmResidual        ## The residual LVM physical-volume metadata.
pvMdResidual         ## The residual MD RAID member metadata.
```

They were listed in `prerequisiteProviders()` — the obligations an intrusive
operation needs — and they were **never constructed**. The reconciliation
emitted a `poNotReported` placeholder for each of them, so an intrusive
collection always reported three obligations nobody had answered, and the
manifest never distinguished "nobody looked" from "the medium carries
nothing".

The only residual-signature provider that existed was the generic
`pvResidualSignature`, produced by `metadataprobe.nim` from one libblkid
acquisition.

## The construction

### One acquisition answers all of them

The three obligations are answered from **the same** acquisition as the
generic one. The medium is scanned **once**; the candidates the library
recognised are routed to the obligations they satisfy.

```
type
  ResidualObligation* = object
    provider*: ProviderId
    category*: EvidenceCategory
    detector*: string
    recognised*: bool
    supported*: bool

func residualObligations*(): seq[ResidualObligation] =
  @[ResidualObligation(provider: pvZfsResidualLabel, category: ecZfsLabel,
      detector: "zfs_member"),
    ResidualObligation(provider: pvLvmResidual, category: ecLvmPv,
      detector: "LVM2_member"),
    ResidualObligation(provider: pvMdResidual, category: ecMdMember,
      detector: "linux_raid_member")]
```

`addResidualObligations()` is called from `addProbeEvidence()`, so the four
obligations — the generic one and the three named ones — come out of one
probe. Three separate scans of the same medium would read the same bytes
three times and could disagree with one another.

The witness pins this down:

```
ok   one acquisition answers the MD obligation
ok   one acquisition answers the LVM obligation
ok   one acquisition that answered two obligations is still one acquisition
ok   both positive findings are blockers
```

The third witness is the one that matters: a medium carrying both an MD
member and an LVM physical volume produces **four** provider results, not
six, because the medium was read once.

### The seven states, each distinguished

| State | Outcome | When |
| --- | --- | --- |
| **Positive recognized metadata** | `poComplete` + blocker | the qualified detector set recognised the exact format |
| **Qualified negative** | `poComplete` | the acquisition completed, recognised nothing, **and** the detector is in the library's own vocabulary |
| **Ambivalent or conflicting** | `poComplete`, naming the conflict | the library recognised more than one candidate and declared the device unsafe to use; never a negative |
| **Incomplete acquisition** | `poPartial` for unreached obligations | the chain was cut short; an already-recognised finding stays `poComplete` and stays a blocker |
| **Unavailable library** | `poUnavailable` | the backend is not linked into this build; never a negative |
| **Unsupported or unqualified detector** | `poUnsupported` | the library's vocabulary has no detector for this obligation; the obligation stays open and is published as an open finding |
| **Not requested** | no provider reported | the operator did not ask for the probe; `performed` stays false |

### A positive signature remains a blocker

An incomplete acquisition that had already recognised the MD member format
answers the MD obligation **positively**: the finding is in hand and it is a
blocker. What the incompleteness withholds is the answer to the obligations
the truncated chain never reached, and those stay `poPartial`. The positive
finding is never withdrawn by the later failure. The witness states it:

```
ok   an incomplete acquisition leaves the MD obligation answered by its finding
ok   an incomplete acquisition leaves the unreached obligation partial
ok   a positive finding before an incomplete acquisition is a blocker
```

### No provider claims active subsystem membership from an on-disk signature

The three providers carry only **residual metadata** categories
(`ecZfsLabel`, `ecLvmPv`, `ecMdMember`). The active membership of the
imported ZFS pools and the active LVM and MD relationships are separate
obligations with their own providers (`pvZfsActiveMembership`, `pvLvmActive`,
`pvMdActive`). An on-disk label records what the medium carries, not what the
kernel is using.

### No provider becomes complete merely because the generic provider returned

Each of the three is answered on its own evidence. The generic
`pvResidualSignature` result does not fill them, and a positive finding for
one of them does not answer the other two. The witness:

```
ok   a positive residual finding does not answer the other obligations
```

### The handcrafted signature recognizer remains retired

No fallback recognizer was added. The only detection path is still the one
libblkid backend, and the new helper only matches names **the library
itself publishes**.

## The defect this work found and fixed

The first implementation derived the **qualification** of a detector from
the formats the *current acquisition* produced:

```nim
let qualified = obligation.detector in produced or ...
```

That is wrong, and the failure is serious: a **negative** acquisition
produces no candidate at all, so `produced` was empty, every detector looked
unqualified, and a negative answer was reported `poUnsupported` — that is,
"this build cannot answer the question" — instead of the qualified negative
it actually was. A negative answer would have been turned into a claim that
the library had no way to look. This is precisely the conflation the ACT
forbids.

### The first fix was rejected by verification, not by opinion

The first attempt added a C helper over libblkid's `blkid_backend_list()`.
Compiling the emitted boundary C against the header the boundary is compiled
against — the project's own boundary probe — produced:

```
emit.c:91:25: error: call to undeclared function 'blkid_backend_list';
  ISO C99 and later do not support implicit function declarations
```

The symbol could not be confirmed from the web either (every fetch 403/404).
A C helper that depends on an unverifiable symbol would have been
unverified work presented as complete, so it was **replaced**, not committed.

### The replacement uses only the library's own vocabulary

libblkid publishes the name of the format it recognised in the `TYPE` tag of
a candidate. That is the only vocabulary this boundary may quote. The new
helper matches a format name against the set of names libblkid publishes in
that tag, as observed on the qualified runners:

```c
static int irk_blkid_known_format(const char *name) {
  static const char *const known[] = {
    "LVM2_member", "LVM1", "linux_raid_member", "zfs_member", "swap", ...
  };
  ...
}
```

The list is deliberately conservative and deliberately small. A name outside
it is treated as **unqualified**, which is the conservative direction: an
unqualified detector leaves the obligation open rather than answering it.

The Nim side exposes it as `detectorSupported*(name): bool`, which is
`false` in a build that does not link libblkid — the honest answer for a
build whose backend is unavailable.

### The boundary was verified

```
$ cc -std=gnu11 -Wall -I <stub> -c emit.c -o emit.o
COMPILE_EXIT=0
errors: 0
-rw-r--r--  1 chistyakov  wheel  336 emit.o
```

The project's own boundary harness, which compiles the emitted block
verbatim against a stand-in library and drives it through the boundary's
scenarios, builds and runs with the new helper:

```
ambivalent, 3 found    status=0 rc=-2 boundary=0 configured=1 truncated=0 matches=3
ambivalent, capped     status=0 rc=-2 boundary=0 configured=1 truncated=1 matches=24
library error          status=0 rc=-1 boundary=0 configured=1 truncated=0 matches=0
value over bound       status=0 rc=0  boundary=0 configured=1 truncated=1 matches=1
no probe object        status=0 rc=0  boundary=1 configured=0
set_device refused     status=0 rc=0  boundary=2 configured=0
configure refused      status=0 rc=0  boundary=3 configured=0
execution bound hit    status=1 rc=0  boundary=0 token=105553167581376
library version as the linked library reports it: 2.41 (2024-12-01)
ALL_BOUNDARY_SCENARIOS_OK
```

## A real behaviour a failing witness disclosed

A **refused descriptor** never reaches the acquisition: there was no
acquisition to route candidates from. The three named residual obligations
are therefore never constructed, and only the generic `pvResidualSignature`
is reported, unavailable. The first witness asserted four providers and
failed with

```
- T: a refused descriptor reports the four obligations: expected 4 but got 1
```

The production behaviour is correct, so the witness was corrected rather than
the production code. The correction records the reason: the refusal says
that nobody looked, not that the medium carries nothing, and the named
obligations stay open in the manifest's own placeholders.

The pre-existing witnesses that asserted exactly one provider were updated
for the same reason and with the same care:

* the absent-backend witness now asserts **four** providers, because an
  absent backend leaves all four obligations unavailable and none of them is
  a negative;
* the substituted-descriptor witness asserts the four obligations.

## The unqualified ZFS detector remains an explicit unresolved obligation

The qualified detector set this project has established contains **no** ZFS
residual-label detector. A negative acquisition therefore leaves the ZFS
residual obligation `poUnsupported`, with the reason stating that the
obligation stays open, and the obligation is published as an open finding:

```
ok   a negative acquisition leaves the ZFS obligation unsupported
ok   the unsupported ZFS obligation states that it stays open
ok   the unsupported ZFS obligation is published as an open finding
```

This is the ACT's explicit unresolved obligation, and it is not closed here.

## The local result

```
ok   storage-blkid-native (15 checks, 0 ms)
ok   storage-ownership (433 checks, 911 ms)
ok   unit-suites
exit 0
```

The ownership suite rose from 396 to 433 checks: the new residual-provider
witnesses, the three per-provider absence witnesses, and the corrected
provider-count expectations.

## What is not claimed

* The **native** half of this work — producer-created fixtures read by the
  real native library — is not established here. This host has no libblkid
  and no ZFS, so the native fixture rows belong to the authorised native CI
  environment, and the ZFS residual-label row remains a **declared gap** that
  must stay visible as a coverage gap rather than be reported as passed.
* The `LVM1` alias is qualified with the `LVM2_member` obligation because
  the library publishes the two names for the same physical format. That is
  the library's own vocabulary, not a project guess.
* The detector vocabulary in the boundary is the set of names the library has
  been **observed** to publish on the qualified runners. It is not a claim
  about the library version's whole detector set, and a name outside it is
  treated as unqualified — the conservative direction.

