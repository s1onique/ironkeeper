# The extension of the observation contract

## What was extended

The observation contract gained an **optional** `acquisition_groups`
member. It carries the scope records of the collection: one object per
scope, with the requested scope, the actual invocation, the outcome and
the exit status of the process, the state of the scope, its attribution,
its observation count, its reasons, its findings and its evidence.

The schema was extended **minimally**: one optional property, one
object type, and no change to the existing properties, the required
lists or the semantics of the existing members.

## The compatibility implication

The version 1 contract sets `additionalProperties: false` at the
document boundary. A document that carries `acquisition_groups` is
therefore **rejected** by a consumer that validates it against the
*previous* copy of the version 1 schema.

* The property is **optional**, so a document that does not carry it
  remains valid against the previous copy of the schema as well.
* The schema and the binary are versioned together in this repository.
  A consumer that validates the documents of this build must use the
  schema copy of the same build.
* The document remains a **version 1** document: `schema_version` is
  unchanged, and the existing members keep their meaning.

A new schema version directory was not created, because the extension
is additive and the observation contract of the milestone is still the
contract of the milestone. The decision is recorded in
[ADR-0014](../../../docs/adr/0014-protocol-specific-acquisition-profiles.md).

## The validation

The document is validated against the contract **before** it is
published, at the production boundary of the CLI. The embedded schema
bytes are regenerated from the repository files, and the drift gate
asserts that they are byte-for-byte identical:

```text
embed_schemas: OK (10 schemas, no drift)
gate: ok   schema-drift
```

The contract suite validates the documents of the compiled CLI against
the repository contract, and the independent cross-check of the CI
validates the same documents with `check-jsonschema`.
