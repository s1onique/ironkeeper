# W2 — fixture transport containment and bounded fixture I/O

Reproduced and corrected at the entry subject with the repository-pinned Nim
2.4.2 on the invocation-owned native Linux tree. All fixture behaviour lives
inside `when defined(ironkeeperTestSeams)` in
`src/ironkeeper/service/diagnostic_executor.nim`; a production build contains
none of it.

## Reproduction at the entry implementation

Witnesses added to `tests/unit/service_diagnostic_tests.nim`
(`transportContainmentWitnesses`, which drives the **production** transport
selection `selectDeviceTransportForWitness -> deviceTransport`) and run against
the unmodified entry transport:

```text
FAIL service-diagnostic/transport (10 of 56 checks failed)
  - T: a journal symlinked out of the state root is refused: expected sooCommandRefused but got sooCompleted
  - T: the journal-escape refusal names the journal: expected to find journal in
  - T: expected the journal escape wrote nothing outside the state root
  - T: a journal whose final component is a symlink is refused: expected sooCommandRefused but got sooCompleted
  - T: expected the in-root journal symlink was not written through
  - T: a document that grows past the bound before the read is refused: expected sooCommandRefused but got sooCompleted
  - T: the oversized-document refusal names the size bound: expected to find maximum size in
  - T: the nonregular refusal names the object: expected to find regular file in the fixture transport document is outside the transport bound
  - T: a backing binding that names a directory is refused: expected sooCommandRefused but got sooCompleted
  - T: the wrong-backing refusal names the binding: expected to find backing in
```

The first three are the reproduced **final-component journal symlink escape**:
the journal `<root>/journal-link.log` was a symlink to a file outside the state
root, the containment check canonicalised only its **directory** (inside the
root), the writability observation followed the link, and the command was
answered while the journal line landed outside the invocation root.

## The bounded correction

* `journalRefusal` — the journal is refused unless its directory resolves inside
  the canonical trusted state root **and** its own final component, inspected with
  `lstat`, is neither a symlink nor a nonregular object, and it is writable. A
  symlink is refused even when it points inside the root: the journal of an
  invocation is the file it named.
* `appendJournalLine` — the write opens `O_WRONLY|O_APPEND|O_CREAT|O_NOFOLLOW|
  O_CLOEXEC` and verifies the **opened descriptor** with `fstat` before a byte is
  written, so a link planted after the construction-time check cannot redirect
  the write and the file written to is the file that was verified.
* `readFixtureDocument` — the document is read through the existing
  descriptor-verified bounded reader (`ironkeeper/json/boundedread`): the open is
  non-blocking and the regularity is decided by `fstat` on the descriptor, and the
  bound is applied to the **bytes actually read** (`limit + 1` overflow
  discriminator), not to a size observed before the open.
* The backing binding must resolve inside the state root, correspond to the
  operation's subject and registration, and be a **regular file** as decided by
  its opened descriptor. A directory, a device or another invocation's file is
  not this fixture's backing.
* Every refusal still returns `fixtureRefusal`, so a failed validation reaches no
  device: the synthetic-mode witnesses assert the native SG_IO probe stayed at
  zero, and the final control (synthetic mode off) shows the probe firing, so the
  zero readings are evidence rather than a dead instrument.

Not done: no new diagnostic command, no change to the command vocabulary, no
change to the production transport, and no fixture code compiled into production.

## Witnesses at the corrected subject

```text
ok   service-diagnostic/transport (57 checks, 44 ms)
unit_exit=0
```

Covered: an external-target journal symlink, an in-root journal symlink, a
document symlinked out of the root (pre-existing witness), a FIFO fixture
document, a document that grows past the bound **between the size observation and
the read**, a backing binding that names a directory, an invocation-owned
regular-file backing binding that is accepted, and the four independent refusal
paths' "no native transport" assertions.

## Non-vacuity

```text
entry implementation (no correction)        -> 10 of 56 checks failed (above)
W2-R2 actual read bound removed             -> 2 checks failed
W2-R3 backing identity check removed        -> 2 checks failed
W2-R1 journal final-component check removed -> 0 checks failed (see below)
restoration                                 -> restored_identical True, run_exit=0
```

`W2-R1` is reported as observed and not as a pass: removing **only** the
construction-time final-component check leaves the witnesses green, because the
write path (`O_NOFOLLOW` + `fstat`) independently refuses the escape and its
refusal also names the symbolic link. The property is therefore enforced by two
independent layers; the witness is non-vacuous against the entry transport, which
has neither layer, and that is the reversal recorded above. This is redundancy,
not an untested assumption — the entry-state failures name the escape directly.

## W2 disposition

The final-component journal escape is reproduced and eliminated; fixture I/O is
contained, identity-bound and bounded on the bytes actually read; a failed
validation never reaches native SG_IO; and the whole fixture transport remains
compiled out of production.
