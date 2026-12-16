#!/usr/bin/env python3
"""Extract the real embedded dashboard asset from `dashboard.nim`.

The witness population must execute the production script, not a copy of it,
so the script is taken from the only place it exists: the `DashboardTemplate`
string literal. The badge table is generated at compile time from
`TransportBadges`, and is reproduced here by *reading that table* rather than
by restating a mapping: if the table changes, the extraction changes with it.
"""

import json
import os
import pathlib
import re
import sys

MARKER = "const DashboardTemplate = \"\"\""

# The source under test. A non-vacuity reversal points this at a **disposable
# copy** of the document, so an accepted tree is never modified to manufacture a
# red witness.
SOURCE_ENV = "IRK_DASHBOARD_SOURCE"


def source_path(root: pathlib.Path) -> pathlib.Path:
    configured = os.environ.get(SOURCE_ENV)
    if configured:
        return pathlib.Path(configured)
    return root / "src/ironkeeper/service/dashboard.nim"


def extract(root: pathlib.Path) -> str:
    source = source_path(root).read_text(encoding="utf-8")
    start = source.index(MARKER) + len(MARKER)
    end = source.index('"""', start)
    document = source[start:end]

    badge_source = source[: source.index("const TransportBadgeUnknown")]
    known = re.findall(r'\("([a-z0-9]+)", "(t-[a-z0-9]+)",\s*"--', badge_source)
    unknown = re.search(
        r'const TransportBadgeUnknown: TransportBadge =\s*\n\s*\("([a-z0-9]+)", "(t-[a-z0-9]+)"',
        source)
    if not known or unknown is None:
        sys.exit("the transport badge table could not be read from the source")
    table = {transport: cls for transport, cls in known}
    table[unknown.group(1)] = unknown.group(2)

    document = document.replace(
        "{{TRANSPORT_BADGE_CLASSES}}",
        json.dumps(table, sort_keys=True, separators=(",", ":")))

    # The surface-operation vocabulary the document admits a receipt by. It is
    # read from the module that owns it rather than restated here, so the
    # witness population judges family membership with the same closed
    # vocabulary the served document carries.
    state_source = (root / "src/ironkeeper/service/state.nim").read_text(
        encoding="utf-8")
    vocabulary = re.search(
        r"SurfaceOperationNames\* = \[([^\]]*)\]", state_source)
    if vocabulary is None:
        sys.exit("the surface operation vocabulary could not be read from state.nim")
    names = re.findall(r'"([^"]+)"', vocabulary.group(1))
    if not names:
        sys.exit("the surface operation vocabulary is empty")
    document = document.replace(
        "{{SURFACE_OPERATION_NAMES}}",
        json.dumps(names, separators=(",", ":")))

    script = re.search(r"<script>(.*)</script>", document, re.S)
    if script is None:
        sys.exit("the embedded document carries no script block")
    return script.group(1) + "\n"


if __name__ == "__main__":
    repository = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    sys.stdout.write(extract(repository))
