#!/usr/bin/env python3
"""Focused negative controls for the F31 service-recovery oracles.

Every control drives the *production* oracle of `probe_f31_recovery.py` — the
same functions the live campaign calls — with an observation that was not
acquired, and asserts that the oracle refuses to conclude. The defects these
controls witness are the ones reproduced from the 2026-12-16 review:

  * a failed SSH observation became an empty claim roster that compared equal to
    another failed observation;
  * two failed before/after observations established conservation;
  * missing or empty neighbouring job documents established neighbour
    preservation;
  * the absence of a live worker unit was read as proof that no replay was
    decided or launched.

A negative control that passes either way proves nothing, so each refusal is
paired with a positive control drawn from the same oracle: the fail-closed rule
must not have become a rule that refuses everything.

Exit status: 0 when every control behaves, 1 otherwise.
"""

import importlib.util
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("f31", HERE / "probe_f31_recovery.py")
F31 = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(F31)

FAILURES = []
CHECKS = []


def check(ident, statement, ok, detail=""):
    print("%s %s %s%s" % (ident, "PASS" if ok else "FAIL", statement,
                          " [%s]" % detail if detail and not ok else ""))
    CHECKS.append(ident)
    if not ok:
        FAILURES.append(ident)


def fake(returncode=0, stdout="", stderr=""):
    return subprocess.CompletedProcess(args=["ssh"], returncode=returncode,
                                       stdout=stdout, stderr=stderr)


REAL_SSH = F31.ssh


def patch(returncode=0, stdout="", stderr=""):
    """Make every observation in the module report this outcome."""
    F31.ssh = lambda host, command, stdin_text=None: fake(returncode, stdout, stderr)


STATE = "/var/lib/irk-c2-final/state"

# ---- claim roster -----------------------------------------------------------
patch(returncode=255, stderr="Permission denied (publickey)")
ok, roster, detail = F31.claims("root@unreachable", STATE)
check("F31C-01", "a failed SSH observation is not a claim roster",
      not ok and roster is None, "ok=%r roster=%r %s" % (ok, roster, detail))

patch(stdout="null\n")
ok, roster, detail = F31.claims("root@unreachable", STATE)
check("F31C-02", "an absent requests directory is not an empty roster",
      not ok and roster is None, "ok=%r roster=%r %s" % (ok, roster, detail))

patch(stdout="{}\n")
ok, roster, detail = F31.claims("root@candidate", STATE)
check("F31C-03", "a genuinely empty roster in an existing directory is observed",
      ok and roster == {}, "ok=%r roster=%r %s" % (ok, roster, detail))

# ---- neighbour conservation -------------------------------------------------
failed = F31.neighbour_projection((0, None), F31.TEMPLATE)
kept, detail = F31.conserved(failed, failed)
check("F31C-04", "two failed observations never establish conservation",
      not kept, detail)

absent_a = F31.neighbour_projection((404, None), F31.TEMPLATE)
absent_b = F31.neighbour_projection((404, None), F31.TEMPLATE)
check("F31C-05", "two absent neighbouring documents never establish preservation",
      not F31.conserved(absent_a, absent_b)[0], F31.conserved(absent_a, absent_b)[1])

empty_a = F31.neighbour_projection((200, {}), F31.TEMPLATE)
check("F31C-06", "two empty neighbouring documents never establish preservation",
      not F31.conserved(empty_a, empty_a)[0], F31.conserved(empty_a, empty_a)[1])

wrong_identity = F31.neighbour_projection(
    (200, {"job_id": "job-other", "state": "completed",
           "operation": "surface_read"}), F31.TEMPLATE)
check("F31C-07", "a neighbouring document naming another job is refused",
      not wrong_identity[0], wrong_identity[2])

without_state = F31.neighbour_projection(
    (200, {"job_id": F31.TEMPLATE, "state": "", "operation": "surface_read"}),
    F31.TEMPLATE)
check("F31C-08", "a neighbouring document without its recorded state is refused",
      not without_state[0], without_state[2])

good = {"job_id": F31.TEMPLATE, "state": "completed", "state_reason": "",
        "attempt": 1, "operation": "surface_read", "checkpoint": {"page": 41},
        "terminal": {"status": "complete"}, "authority": {"admission": "granted"},
        "executable": "sha256:abc", "device": {"observed_at": "t1"}}
first = F31.neighbour_projection((200, good), F31.TEMPLATE)
second = F31.neighbour_projection(
    (200, dict(good, device={"observed_at": "t2"})), F31.TEMPLATE)
admitted, detail = F31.conserved(first, second)
check("F31C-09", "two acquired observations of the same job do establish "
      "conservation, and the live device member is excluded",
      admitted and first[1]["checkpoint"] == {"page": 41}, detail)

changed = F31.neighbour_projection((200, dict(good, state="failed")), F31.TEMPLATE)
check("F31C-10", "a changed neighbouring projection is refused",
      not F31.conserved(first, changed)[0], F31.conserved(first, changed)[1])

# ---- worker unit and launch decision ---------------------------------------
patch(returncode=255, stderr="unreachable")
ok, count, detail = F31.units("root@unreachable", F31.BAD)
check("F31C-11", "a failed worker-unit observation is not a count of zero",
      not ok and count is None, "ok=%r count=%r %s" % (ok, count, detail))

patch(returncode=0, stdout="garbage\n")
ok, count, detail = F31.units("root@candidate", F31.BAD)
check("F31C-12", "a non-numeric worker-unit answer is refused",
      not ok and count is None, "ok=%r count=%r %s" % (ok, count, detail))

patch(returncode=2, stdout="0\n", stderr="no journal")
ok, count, detail = F31.launch_decisions("root@candidate", "irk-c2-final",
                                         F31.BAD, "2026-12-16T00:00:00Z")
check("F31C-13", "an unreadable service log establishes no replay decision",
      not ok and count is None, "ok=%r count=%r %s" % (ok, count, detail))

patch(returncode=1, stdout="0\n")
ok, count, detail = F31.launch_decisions("root@candidate", "irk-c2-final",
                                         F31.BAD, "2026-12-16T00:00:00Z")
check("F31C-14", "a log that records no mention is an observation of zero",
      ok and count == 0, "ok=%r count=%r %s" % (ok, count, detail))

patch(returncode=1, stdout="3\n")
ok, count, detail = F31.launch_decisions("root@candidate", "irk-c2-final",
                                         F31.BAD, "2026-12-16T00:00:00Z")
check("F31C-15", "a log that records replay attempts is observed as non-zero",
      ok and count == 3, "ok=%r count=%r %s" % (ok, count, detail))

# ---- restart ---------------------------------------------------------------
patch(returncode=255, stderr="unreachable")
restarted, detail = F31.restart("root@unreachable", "irk-c2-final")
check("F31C-16", "a restart whose unit was never observed is not a successful "
      "restart", not restarted, detail)

patch(returncode=1, stdout="", stderr="Job for irk-c2-final.service failed")
restarted, detail = F31.restart("root@candidate", "irk-c2-final")
check("F31C-17", "a failed systemctl restart is not a successful restart",
      not restarted, detail)

# ---- containment -----------------------------------------------------------
patch(returncode=255, stderr="unreachable")
problems = F31.containment("root@unreachable", "irk-c2-final", STATE)
check("F31C-18", "an unobservable target cannot pass containment",
      len(problems) > 0, "; ".join(problems))

problems = F31.containment("root@unreachable", "ironkeeper",
                           "/var/lib/ironkeeper/state")
check("F31C-19", "a production service and state root cannot pass containment",
      len(problems) > 0, "; ".join(problems))

F31.ssh = REAL_SSH

print("controls: %d  failed: %d" % (len(CHECKS), len(FAILURES)))
sys.exit(0 if not FAILURES else 1)
