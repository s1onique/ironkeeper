#!/usr/bin/env python3
"""Focused controls for the strengthened checkpoint assertions.

Each control drives the *production* predicate used by
`run_checkpoint_live_witness.py` — the same function the live campaign calls —
with an observation that was not acquired, or with an identity that does not
bind, and asserts that the predicate refuses. The defects these controls witness
are the ones reproduced from the 2026-12-16 review:

  * CP02b passed on a 64-character string without comparing it to the digest the
    receipt acknowledged;
  * CP-R1 compared only two members per case, and an empty observation set
    satisfied its `all(...)` vacuously;
  * CP-R2 fell back to `{}` when the rehash could not be read, and hashed a
    hard-coded state path instead of the candidate's own;
  * CP08 passed when two failed reads were equal to each other.

Every refusal is paired with a positive control drawn from the same predicate,
so the fail-closed rule cannot have become a rule that refuses everything.

Exit status: 0 when every control behaves, 1 otherwise.
"""

import importlib.util
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location(
    "cp", HERE / "run_checkpoint_live_witness.py")
CP = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CP)

FAILURES = []
CHECKS = []

DIGEST = "a" * 64
OTHER = "b" * 64


def check(ident, statement, ok, detail=""):
    CHECKS.append(ident)
    print("%s %s %s%s" % (ident, "PASS" if ok else "FAIL", statement,
                          " [%s]" % detail if detail and not ok else ""))
    if not ok:
        FAILURES.append(ident)


# ---- CP02b: an independent digest must be the acknowledged identity ---------
check("CPC-01", "an independent digest equal to the acknowledged one agrees",
      CP.digests_agree(DIGEST, DIGEST))
check("CPC-02", "a different 64-character digest does not agree",
      not CP.digests_agree(DIGEST, OTHER))
check("CPC-03", "a non-hex 64-character string is not a digest",
      not CP.digests_agree("z" * 64, "z" * 64))
check("CPC-04", "an absent acknowledgement is not agreement",
      not CP.digests_agree(DIGEST, None))
check("CPC-05", "a short digest is not a digest",
      not CP.digests_agree("abc", "abc"))
check("CPC-06", "the acknowledged digest is read from the receipt it is bound in",
      CP.publication_digest_of(
          {"terminal": {"checkpoint_publication": {"publication_digest": DIGEST}}})
      == DIGEST)
check("CPC-07", "a document whose terminal names no publication has no digest",
      CP.publication_digest_of({"terminal": {"checkpoint_publication": {}}}) is None)
check("CPC-08", "a document without a terminal has no digest",
      CP.publication_digest_of({"job_id": "x"}) is None)

# ---- CP-R1: complete acquisition, then exact projection conservation --------
NAMES = ["a", "b"]
SAME = {"a": (True, "acknowledged", "", "2048", 1),
        "b": (True, "unverified", "reason", "2048", 2)}
check("CPC-09", "two complete, identical observations conserve every member",
      CP.acknowledgement_conserved(SAME, dict(SAME), NAMES)[0])
check("CPC-10", "an empty observation set does not establish conservation",
      not CP.acknowledgement_conserved({}, {}, NAMES)[0])
check("CPC-11", "an observation missing a declared case is refused",
      not CP.acknowledgement_conserved({"a": SAME["a"]}, dict(SAME), NAMES)[0])
CHANGED = dict(SAME, a=(True, "acknowledged", "", "4096", 1))
check("CPC-12", "a changed covered-byte count is refused",
      not CP.acknowledgement_conserved(SAME, CHANGED, NAMES)[0])
MOVED = dict(SAME, b=(True, "unverified", "reason", "2048", 3))
check("CPC-13", "a changed publication sequence is refused",
      not CP.acknowledgement_conserved(SAME, MOVED, NAMES)[0])
REASONED = dict(SAME, a=(True, "acknowledged", "different", "2048", 1))
check("CPC-14", "a changed acknowledgement reason is refused",
      not CP.acknowledgement_conserved(SAME, REASONED, NAMES)[0])

# ---- CP-R2: the bytes were not rewritten, and they were actually read -------
PUBLISHED = {"a": DIGEST, "b": OTHER}
check("CPC-15", "recomputed digests equal to the published ones establish stability",
      CP.publication_bytes_stable(True, dict(PUBLISHED), PUBLISHED)[0])
check("CPC-16", "an unacquired rehash establishes nothing",
      not CP.publication_bytes_stable(False, dict(PUBLISHED), PUBLISHED)[0])
check("CPC-17", "a rehash that could not be parsed establishes nothing",
      not CP.publication_bytes_stable(True, None, PUBLISHED)[0])
check("CPC-18", "a rewritten publication is detected",
      not CP.publication_bytes_stable(True, {"a": OTHER, "b": OTHER}, PUBLISHED)[0])
check("CPC-19", "a different digest population is refused",
      not CP.publication_bytes_stable(True, {"a": DIGEST}, PUBLISHED)[0])

# ---- CP08: historical preservation needs acquired, non-empty observations ---
DOC = {"job_id": "job-1", "state": "completed"}
EVIDENCE = "abc  /usr/local/bin/ironkeeper\n"
check("CPC-20", "two acquired, identical observations preserve the historical state",
      CP.historical_preserved(DOC, dict(DOC), True, EVIDENCE, EVIDENCE)[0])
check("CPC-21", "two failed reads never establish preservation",
      not CP.historical_preserved(None, None, True, EVIDENCE, EVIDENCE)[0])
check("CPC-22", "two empty documents never establish preservation",
      not CP.historical_preserved({}, {}, True, EVIDENCE, EVIDENCE)[0])
check("CPC-23", "preservation is refused when the evidence was not acquired",
      not CP.historical_preserved(DOC, dict(DOC), False, EVIDENCE, EVIDENCE)[0])
check("CPC-24", "preservation is refused when the evidence observation was empty",
      not CP.historical_preserved(DOC, dict(DOC), True, "", "")[0])
check("CPC-25", "a changed historical projection is refused",
      not CP.historical_preserved(DOC, {"job_id": "job-1", "state": "failed"},
                                  True, EVIDENCE, EVIDENCE)[0])
check("CPC-26", "changed production evidence is refused",
      not CP.historical_preserved(DOC, dict(DOC), True, EVIDENCE,
                                  "def  /usr/local/bin/ironkeeper\n")[0])

# ---- CP08/CP02b: the stable projection and the receipt it is bound to -------
RECORDED = {"job_id": "job-1", "state": "completed", "checkpoint": {"sequence": 1},
            "terminal": {"published": True}, "authority": {"digest": DIGEST},
            "executable": {"digest": OTHER}, "device": {"observed_at": "t1"},
            "telemetry": {"uptime": 10}, "updated_at": "2026-01-01T00:00:00Z"}
ok_projection, projection, _ = CP.stable_projection(RECORDED)
check("CPC-27", "a recorded projection is established and excludes live members",
      ok_projection and "device" not in projection and "telemetry" not in projection
      and "updated_at" not in projection and projection["checkpoint"] == {"sequence": 1})
moved = dict(RECORDED, device={"observed_at": "t2"}, telemetry={"uptime": 99},
             updated_at="2026-01-01T00:05:00Z")
ok_moved, moved_projection, _ = CP.stable_projection(moved)
check("CPC-28", "a change in live members alone does not change the projection",
      ok_moved and moved_projection == projection)
check("CPC-29", "a projection without its recorded state is refused",
      not CP.stable_projection(dict(RECORDED, state=""))[0])
check("CPC-30", "an empty document is not a projection",
      not CP.stable_projection({})[0])
check("CPC-31", "an absent document is not a projection",
      not CP.stable_projection(None)[0])
check("CPC-32", "a changed recorded member is a different projection",
      CP.stable_projection(dict(RECORDED, state="failed"))[1] != projection)

REAL_SSH = CP.ssh
CP.ssh = lambda host, command, stdin_text=None: subprocess.CompletedProcess(
    args=["ssh"], returncode=255, stdout="", stderr="Permission denied")
ok_ack, acknowledged, independent, ack_detail = CP.publication_identity(
    "root@unreachable", "/var/lib/irk-c2-final/state", "job-synthetic-cp03")
check("CPC-33", "an unobservable receipt establishes no acknowledgement",
      not ok_ack and acknowledged is None and independent is None, ack_detail)
CP.ssh = lambda host, command, stdin_text=None: subprocess.CompletedProcess(
    args=["ssh"], returncode=0, stdout="not json" + chr(10), stderr="")
ok_ack, acknowledged, independent, ack_detail = CP.publication_identity(
    "root@candidate", "/var/lib/irk-c2-final/state", "job-synthetic-cp03")
check("CPC-34", "an unparsable receipt establishes no acknowledgement",
      not ok_ack and acknowledged is None, ack_detail)
CP.ssh = REAL_SSH

print("controls: %d  failed: %d" % (len(CHECKS), len(FAILURES)))
sys.exit(0 if not FAILURES else 1)
