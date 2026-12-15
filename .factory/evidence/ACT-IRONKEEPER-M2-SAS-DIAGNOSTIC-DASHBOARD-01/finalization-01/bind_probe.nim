## An invocation-local probe that asks the **production** binder whether one
## corrected interpretation may be served beside one receipt.
##
## It calls `bindDerived` from `ironkeeper/service/derivedevidence` unchanged:
## the same procedure the diagnostic interpretation route calls. The probe adds
## no rule of its own, so its verdict is the service's verdict.
##
## Usage: bind_probe <artifact.json> <receipt-digest> <job-id> <embedded-commit>

import std/[json, os]

import ironkeeper/service/derivedevidence

let artifact = parseJson(readFile(paramStr(1)))
let binding = bindDerived(artifact, paramStr(2), paramStr(3), paramStr(4))
echo "ok=", binding.ok
echo "reason=", binding.reason
echo "source_digest=", binding.sourceReceiptDigest
echo "implementation_commit=", binding.implementationCommit
echo "caller_asserted=", binding.callerAssertedCommit
echo "assertion_agrees=", binding.assertionAgrees
quit(if binding.ok: 0 else: 1)
