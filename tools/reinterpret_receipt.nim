##!-- Export the offline reinterpretation of a captured diagnostic receipt.
##
## This tool owns two external effects and nothing else: it reads the receipt
## file named on the command line and it writes the reinterpretation document.
## It opens no device, issues no command and touches no job registry, so a
## reinterpretation can never be mistaken for a physical operation.
##
## Usage:
##
## ```
## reinterpret_receipt <receipt.json> <output.json> [interpretation timestamp]
## ```
##
## The digest is computed from the bytes this process read, and it is stated
## as an integrity check over the input - not as proof that the input came
## from where its own contents claim.

import std/[json, os]

import ironkeeper/storage/reinterpret
from ironkeeper/util/sha256 import sha256

proc usage(): int =
  stderr.writeLine("usage: reinterpret_receipt <receipt.json> " &
                   "<output.json> [timestamp]")
  2

when isMainModule:
  let args = commandLineParams()
  if args.len < 2:
    quit(usage())
  let receiptPath = args[0]
  let outputPath = args[1]
  let timestamp = if args.len >= 3: args[2]
                  else: "interpretation-time-not-supplied"

  let bytes = readFile(receiptPath)
  var receipt: JsonNode
  try:
    receipt = parseJson(bytes)
  except JsonParsingError:
    stderr.writeLine("reinterpret_receipt: the receipt is not valid JSON")
    quit(3)

  let provenance = ReinterpretationProvenance(
    receiptPath: receiptPath,
    receiptDigest: sha256(bytes.toOpenArrayByte(0, bytes.len - 1)),
    interpretationTimestamp: timestamp)
  let document = reinterpretReceipt(receipt, provenance)
  writeFile(outputPath, document.pretty & "\n")
