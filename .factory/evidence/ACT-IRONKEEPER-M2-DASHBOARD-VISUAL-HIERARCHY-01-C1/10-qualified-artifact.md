# 10 — The qualified artifact (W7.1 – W7.3)

## 1. Build

One build, from the frozen subject, through the incumbent production path:

```
cd /root/irk-c1-9d86f0c
NIM=/root/irk-c2/nim/nim/nim-2.4.2/bin/nim \
IRK_DEPS_PATH=/opt/nimdeps/jschema/src \
IRK_BLKID=1 \
IRK_SOURCE_COMMIT=9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8 \
IRK_QUALIFIED_BUILD=1 \
bash tools/build.sh
```

The build log's own identity line, which is the whole point of `build.sh`:

```
==> embedded source subject: 9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8 (qualified=1, dirty=0)
==> build/ironkeeper links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1 and references no libblkid writing interface
==> build/ironkeeper-testing links libblkid.so.1 /lib/x86_64-linux-gnu/libblkid.so.1 and references no libblkid writing interface
==> build complete
```

`qualified=1` was granted by the script because the checkout's Git HEAD equals
`IRK_SOURCE_COMMIT` **and** the worktree was clean (`dirty=0`). Nothing was asserted
by hand: the same conditions that make the label true were re-derived by the script.

Note that `.git-archive-commit` carries the unsubstituted `$Format:%H$`
placeholder, so archive provenance was correctly refused and the checkout's Git
identity was used instead.

## 2. Artifact identity

| Property | Observed |
|---|---|
| SHA-256 | `0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd` |
| size | `4261192` bytes |
| ELF | `ELF 64-bit LSB pie executable, x86-64` |
| GNU build ID | `eeb9ae5d20f9d5c17f84f08a522685a63ba1245d` |
| `version --json` variant | `production` |
| embedded `source_commit` | `9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8` |
| `source_qualified` | `true` |
| libblkid linkage | `libblkid.so.1` → `/lib/x86_64-linux-gnu/libblkid.so.1` |
| libblkid writing interfaces | none referenced (`blkid_do_wipe`, `blkid_wipe_all` absent) |

`source_qualified=true` in the version output is the executable's own statement. It
is corroborated here by, and never a substitute for, the eight-gate record in
`09-native-qualification.json`, which is bound to the same commit.

## 3. Test-seam exclusion, with its detecting control

A search that finds nothing proves nothing unless the same search can find
something. The production and test-enabled binaries were searched identically:

| Search | `build/ironkeeper` (production) | `build/ironkeeper-testing` |
|---|---|---|
| `IRONKEEPER_TEST_TOOL_DIR` | **0** | **1** |

The control discriminates: the seam exists in the test variant and is absent from
the production artefact, so the zero is a real exclusion and not a dead probe.

An earlier attempt to use `IRONKEEPER_OWNERSHIP_ROOT` as the marker returned 0 in
*both* binaries, which means that string is simply not how the seam is spelled —
it was withdrawn as a control rather than reported as a pass.

## 4. Staging

```
/root/ironkeeper-staging/9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8/
  ironkeeper
  MANIFEST.sha256
```

`MANIFEST.sha256` records the digest, ABI, build ID and embedded subject together,
so the manifest cannot describe a different binary from the one beside it:

```
0a81b1599a0a5684b079c7d21493da1cab19d4d6d4c247a03ed5d667d53ae8bd  ironkeeper
abi: ELF 64-bit LSB pie executable, x86-64
build_id: eeb9ae5d20f9d5c17f84f08a522685a63ba1245d
source_commit: 9d86f0ca06ac0c7e971c5164d961f6b8e0c101e8
```

Exactly one successor is staged. The predecessor's visual-hierarchy preview
(`e6435e1a…`, `44300523…`) remains on disk, unmodified, and is now superseded and
not deployment-authorised; its executable and the evidence it produced are
preserved rather than deleted.

## 5. Acceptance state

```
C1-AC40 QUALIFIED_PRODUCTION_ARTIFACT_BUILT                PASS
C1-AC41 EXECUTABLE_IDENTITY_CONSERVED                      PASS (§2)
C1-AC42 LIBBLKID_APPLICABILITY_ESTABLISHED                 PASS (linked, and no writing interface)
C1-AC43 TEST_SEAM_EXCLUSION_WITH_DETECTING_CONTROL          PASS (§3)
C1-AC44 EXACTLY_ONE_QUALIFIED_SUCCESSOR_STAGED             PASS (§4)
```

`C1-AC42`: the detector qualification record's own seven-entry applicability is
reconciled in `13-production-conservation.md`; nothing was installed or activated by
this ACT, and its original bytes are untouched.
