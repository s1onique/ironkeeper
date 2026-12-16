# C2 - W3 / F13 and F14

## F14 checkpoint publication member: REPRODUCED_CORRECTED (partially qualified)

Three authorities must name the same member:

| Role | Location | Member |
|---|---|---|
| producer | `service/worker.nim:1060` | `checkpoint_publication.publication_digest` |
| validation authority | `service/state.nim:345` (`durabilityOf`) | `publication_digest` |
| dashboard consumer (before) | `service/dashboard.nim` `publicationDigestOf` | `publication_sha256` (wrong) |

The consumer is reachable: `dashboard.nim:2047` calls `publicationDigestOf(doc)`
and the result drives the "checkpoint publication digest" row (line 2057) and
the note at 2068-2071 stating acknowledged durability is not established. With
the wrong member the digest is always empty, so every receipt that *does*
publish a digest is presented as not establishing durability.

Correction: the member selection reads `publication_digest`. No compatibility
alias was added: no producer ever wrote `publication_sha256`, so the consumer
reading a name the producer does not write is the defect. Acknowledgement is
still decided by `state.durabilityOf`, which continues to require
`acknowledged==true`, a matching `covered_bytes`, a non-empty named digest and
equality with the on-disk document digest.

Verification by execution: rebuilt with Nim 2.4.2, served on the invocation-owned
listener, and the served page fetched - `publication_sha256` occurrences 0,
`publication_digest` occurrences 3.

## CP01-CP08 and DS01-DS15: NOT_EXECUTED

No CP or DS witness was executed in this session. In particular these remain
unestablished: an historical receipt lacking a publication digest remaining
unverified; a validated matching publication being acknowledged; equal coverage
with a mismatched digest not being acknowledged; a malformed digest not being
acknowledged; `acknowledged=false` never implying acknowledgement; a foreign
job or attempt checkpoint failing to establish durability; the historical
checkpoint remaining byte-identical (its digest 8cc1cbd8... is unchanged, which
is conservation, not an acknowledgement witness).

## F13 diagnostic completeness: NOT_EXECUTED

No F13 defect was reproduced or disproven. The two consumption paths named by
the ACT (`diagnosticEvidenceState()`, `questionRosterText()`) were not exercised
against a receipt, so no claim is made that missing completeness stays
unavailable, that logical questions are not compared against transport
commands, or that background-page acquisition is not substituted for general
diagnostic completeness. The requirement that the frontend must not reconstruct
a second diagnostic evaluator is therefore unresolved rather than satisfied.
