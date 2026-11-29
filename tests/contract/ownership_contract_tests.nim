## Contract tests of the ownership and preflight contracts.
##
## The tests validate **documents** against the **published** contracts:
## they check that a valid ownership document and a valid preflight
## document satisfy their schemas, that an unknown authoritative property
## is rejected, and that the three preflight decisions all validate.

import std/[json]

import testkit

import ironkeeper/contracts/schemaregistry
import ironkeeper/contracts/validator

const
  ValidOwnership = """{
  "schema_version": 1,
  "generated_at": "2026-01-01T00:00:00Z",
  "subject": "8:16",
  "kernel_name": "sdb",
  "identity_confidence": "authoritative",
  "complete": true,
  "evidence": [
    {
      "evidence_id": "consumer:252:0",
      "subject": "8:16",
      "registration": "42",
      "source": "sysfs",
      "scope": "block_graph",
      "collected_at": "2026-01-01T00:00:00Z",
      "category": "lvm_lv",
      "status": "present",
      "claim": "the logical volume dm-0 is transitively backed by sdb",
      "relationships": ["252:0"]
    }
  ],
  "coverage": [
    {
      "name": "block_graph",
      "status": "complete"
    }
  ],
  "blockers": [
    "the logical volume dm-0 is transitively backed by sdb"
  ]
}"""

  ValidPreflight = """{
  "schema_version": 1,
  "generated_at": "2026-01-01T00:00:00Z",
  "target": "8:16",
  "operation": "surface_read",
  "policy_version": "irk-ownership-policy-1",
  "decision": "denied",
  "reasons": [
    "the logical volume dm-0 is transitively backed by sdb"
  ],
  "blockers": [
    "the logical volume dm-0 is transitively backed by sdb"
  ],
  "coverage": [
    {
      "name": "block_graph",
      "status": "complete"
    }
  ],
  "execution_authority": "not_granted",
  "authority_note": "this report is advisory: it does not reserve the device and it cannot authorise a later operation",
  "intent_present": true
}"""

proc validate(schemaName: string, text: string): bool =
  ## Validate a document against an embedded contract.
  let validator = newValidator()
  let schema = parseJson(schemaText(schemaName))
  validateAgainst(validator, parseJson(text), schema).ok

proc withField(text: string, field: string, value: string): string =
  ## Insert one property into the top level of a JSON document.
  var node = parseJson(text)
  node[field] = newJString(value)
  node.pretty(2)

proc runSuite*(): int =
  var t = newTestSuite("ownership-contract")

  t.check("a valid ownership document validates",
          validate("ownership", ValidOwnership))
  t.check("a valid preflight document validates",
          validate("preflight", ValidPreflight))

  t.check("an unknown ownership property is rejected",
          not validate("ownership", withField(ValidOwnership, "unknown_member",
                                              "value")))
  t.check("an unknown preflight property is rejected",
          not validate("preflight", withField(ValidPreflight, "unknown_member",
                                              "value")))

  for decision in ["eligible", "denied", "indeterminate"]:
    let text = withField(ValidPreflight, "decision", decision)
    t.check("the " & decision & " preflight validates", validate("preflight", text))

  # A preflight that claims execution authority is rejected: the contract
  # makes the value a constant.
  var authority = parseJson(ValidPreflight)
  authority["execution_authority"] = newJString("granted")
  let validator = newValidator()
  let outcome = validateAgainst(validator, authority,
                                 parseJson(schemaText("preflight")))
  t.check("a preflight that claims execution authority is rejected",
          not outcome.ok)

  t.finish()
