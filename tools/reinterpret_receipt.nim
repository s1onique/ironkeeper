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
## reinterpret_receipt <receipt.json> <output.json> [interpretation timestamp] \
##   [decoder implementation commit] [reproducibility timestamp]
## ```
##
## The digest is computed from the bytes this process read, and it is stated
## as an integrity check over the input - not as proof that the input came
## from where its own contents claim. The interpretation timestamp is the
## **actual** instant this reading is produced; when it is omitted no instant is
## invented and the document says so. The decoder implementation commit binds
## the reading to the exact source that decoded the bytes. A reproducibility
## timestamp, when supplied, is published under its own distinct name and never
## presented as the actual interpretation or acquisition instant.

import std/[json, os]

import ironkeeper/storage/reinterpret
from ironkeeper/util/sha256 import sha256

proc usage(): int =
  stderr.writeLine("usage: reinterpret_receipt <receipt.json> " &
                   "<output.json> [timestamp] [decoder-commit] " &
                   "[reproducibility-timestamp]")
  2

when isMainModule:
  let args = commandLineParams()
  if args.len < 2:
    quit(usage())
  let receiptPath = args[0]
  let outputPath = args[1]
  # An omitted interpretation timestamp is the empty string: the document then
  # states that the instant is not established rather than inventing one.
  let timestamp = if args.len >= 3: args[2] else: ""
  let decoderCommit = if args.len >= 4: args[3] else: ""
  let reproducibilityTimestamp = if args.len >= 5: args[4] else: ""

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
    interpretationTimestamp: timestamp,
    decoderImplementationCommit: decoderCommit,
    reproducibilityTimestamp: reproducibilityTimestamp)
  let document = reinterpretReceipt(receipt, provenance)
  writeFile(outputPath, document.pretty & "\n")
