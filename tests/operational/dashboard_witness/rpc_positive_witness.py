#!/usr/bin/env python3
"""Positive live RPC retrieval against a candidate's own control socket.

The predecessor exercised `attestation.report` only with an *unknown* job, which
establishes refusal and nothing about retrieval. This witness exercises the
read-only population and, for each valid historical job, checks that the
response is a result (not an error), names the requested job, belongs to the
expected receipt family, and conserves the receipt's own content.

Nothing here starts an operation: only read-only methods are sent.

Usage:
    rpc_positive_witness.py --socket <path> --jobs <id> [<id>...] [--originals <dir>]
"""

import argparse
import hashlib
import json
import os
import socket
import sys

passed = 0
failed = 0
CORRELATIONS = []


def witness(ident, statement, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print("%s PASS %s" % (ident, statement))
    else:
        failed += 1
        print("%s FAIL %s%s" % (ident, statement, " [%s]" % detail if detail else ""))


def call(path, payload, expect_json=True):
    """Send one newline-framed request and return the parsed response.

    The response is pretty-printed, so it contains newlines of its own and
    "the buffer ends with a newline" is not a framing test. The document is
    therefore accumulated until it parses; a partial read is never decoded.
    """
    connection = socket.socket(socket.AF_UNIX)
    connection.settimeout(30)
    connection.connect(path)
    if isinstance(payload, str):
        wire = payload.encode()
    else:
        wire = (json.dumps(payload) + "\n").encode()
    connection.sendall(wire)
    decoder = json.JSONDecoder()
    data = b""
    while True:
        chunk = connection.recv(65536)
        if not chunk:
            break
        data += chunk
        if not expect_json:
            continue
        try:
            # The FIRST complete document on the channel is the answer. The
            # control plane may write more than one document per connection
            # (a second frame follows the response), so decoding the whole
            # buffer refused every large or multi-document answer with "Extra
            # data" while the response itself was complete.
            document, _ = decoder.raw_decode(data.decode())
            connection.close()
            if isinstance(payload, dict) and isinstance(document, dict):
                wanted = payload.get("id")
                CORRELATIONS.append((str(payload.get("method")), wanted,
                                     document.get("id"),
                                     document.get("id") == wanted))
            return document
        except ValueError:
            continue
    connection.close()
    text = data.decode("utf-8", "replace")
    if not expect_json:
        return text
    return decoder.raw_decode(text)[0]


def envelope(method, params, ident):
    """One JSON-RPC 2.0 request envelope."""
    document = {"jsonrpc": "2.0", "id": ident, "method": method}
    if params is not None:
        document["params"] = params
    return document


def framing_contract(path):
    """Whether the transport matches the framing the control plane declares.

    The contract is one request per line and one response per line. The
    predecessor observed a "second document" and worked around it by decoding
    only the first, which hides a framing disagreement instead of deciding it.
    One request is therefore sent and the channel is read until one complete
    document has arrived; a further document inside the response window is a
    contract disagreement and is reported as one, not tolerated.
    """
    connection = socket.socket(socket.AF_UNIX)
    connection.settimeout(10)
    connection.connect(path)
    ident = 777
    connection.sendall((json.dumps(envelope("system.status", None, ident))
                        + "\n").encode())
    decoder = json.JSONDecoder()
    data = b""
    while True:
        chunk = connection.recv(65536)
        if not chunk:
            return False, "the channel closed before a complete response arrived"
        data += chunk
        try:
            document, _consumed = decoder.raw_decode(data.decode())
        except ValueError:
            continue
        break
    if not isinstance(document, dict) or document.get("id") != ident:
        return False, "the response does not answer the request id"
    connection.settimeout(2)
    try:
        extra = connection.recv(65536)
    except socket.timeout:
        extra = b""
    connection.close()
    if extra.strip():
        return False, "a second document followed the response: %r" % extra[:120]
    return True, "one document, correlated by id, and no second frame"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--socket", required=True)
    parser.add_argument("--jobs", nargs="+", required=True)
    parser.add_argument("--originals", default="")
    args = parser.parse_args()

    framing_ok, framing_detail = framing_contract(args.socket)
    witness("RPC00", "one request framing yields exactly one correlated "
            "response document and no second document",
            framing_ok, framing_detail)
    status = call(args.socket, envelope("system.status", None, 1))
    witness("RPC01", "system.status answers a result",
            "result" in status and status["result"].get("status") == "running")

    inventory = call(args.socket, envelope("inventory.list", {}, 2))
    witness("RPC02", "inventory.list answers a result with a devices member",
            "result" in inventory and "devices" in inventory["result"])

    jobs = call(args.socket, envelope("job.list", None, 3))
    listed = (jobs.get("result") or {}).get("jobs", [])
    witness("RPC03", "job.list answers a result and lists the valid jobs",
            "result" in jobs and all(j in [x.get("job_id") for x in listed]
                                     for j in args.jobs),
            str(len(listed)))

    family_of = {
        "job-20261213T153619Z-0001": "media_qualification",
        "job-20261214T122710Z-0001": "sas_diagnostics",
        "job-20260101T000000Z-2048": "sas_diagnostics",
    }
    def is_family(receipt, family):
        """Whether a returned document belongs to `family`.

        The two families are not identified the same way, and reading one
        member for both would misreport a perfectly valid receipt: a
        diagnostic receipt names its `operation`, while a surface receipt
        carries the `media_qualification` block and publishes no top-level
        `operation` member at all.
        """
        if family == "sas_diagnostics":
            return receipt.get("operation") == "sas_diagnostics"
        if family == "media_qualification":
            return (isinstance(receipt.get("media_qualification"), dict)
                    and receipt.get("operation") is None)
        return False

    for index, job in enumerate(args.jobs):
        one = call(args.socket, envelope("job.status", {"job_id": job}, 10 + index))
        witness("RPC04." + str(index), "job.status answers for " + job,
                "result" in one and one["result"].get("job_id") == job)

        report = call(args.socket,
                      envelope("attestation.report", {"job_id": job}, 20 + index))
        returned = "result" in report
        witness("RPC05." + str(index),
                "attestation.report RETURNS a receipt for " + job,
                returned, str((report.get("error") or {}).get("code")))
        if not returned:
            continue
        receipt = report["result"]
        stated = receipt.get("job_id") or receipt.get("service_job_id") or ""
        witness("RPC06." + str(index),
                "the returned receipt names the job that was asked for",
                stated == job, stated)
        family = family_of.get(job)
        if family:
            witness("RPC07." + str(index),
                    "the returned receipt is of the " + family + " family",
                    is_family(receipt, family),
                    "operation=%s media_qualification=%s"
                    % (receipt.get("operation"),
                       isinstance(receipt.get("media_qualification"), dict)))
        if args.originals:
            original = os.path.join(args.originals, job, "terminal.json")
            if os.path.exists(original):
                raw = open(original, "rb").read()
                witness("RPC08." + str(index),
                        "the returned receipt is semantically the original",
                        receipt == json.loads(raw),
                        hashlib.sha256(raw).hexdigest()[:12])

    unknown = call(args.socket,
                   envelope("attestation.report",
                            {"job_id": "job-19000101T000000Z-0000"}, 90))
    witness("RPC09", "an unknown job is refused with the unknown-job code",
            "error" in unknown and unknown["error"].get("code") == 1003,
            str((unknown.get("error") or {}).get("code")))

    invalid = call(args.socket, envelope("no.such.method", None, 91))
    witness("RPC10", "an unknown method is refused with method-not-found",
            "error" in invalid and invalid["error"].get("code") == -32601,
            str((invalid.get("error") or {}).get("code")))

    malformed = call(args.socket, "{not json\n")
    witness("RPC11", "malformed framing is refused with a parse error",
            "error" in malformed and malformed["error"].get("code") == -32700,
            str((malformed.get("error") or {}).get("code")))

    if not CORRELATIONS:
        witness("RPC-ID", "every response was correlated to its request id",
                False, "no correlation was recorded")
    for method, wanted, observed, agrees in CORRELATIONS:
        witness("RPC-ID", "%s answered the id it was asked for (%r)"
                % (method, wanted), agrees, "observed=%r" % (observed,))
    print("passed: %d" % passed)
    print("failed: %d" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
