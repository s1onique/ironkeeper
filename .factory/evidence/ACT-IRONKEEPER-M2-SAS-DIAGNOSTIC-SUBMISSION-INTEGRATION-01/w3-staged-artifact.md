# Staged artefact of ACT-IRONKEEPER-M2-SAS-DIAGNOSTIC-SUBMISSION-INTEGRATION-01

Read back from the artefact on `root@192.168.50.201`, not from the build flags.

```
subject=79562ffc613369905d4d861c785bcf0e53b49f95
digest_sha256=f93564dbe1b7216ee10ecdaca3f0d061fd0e8cbd06a7b6c1d8a6425537757e78
size_bytes=3682856
platform=ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), dynamically
         linked, interpreter /lib64/ld-linux-x86-64.so.2,
         BuildID[sha1]=189d62e0df3c93a3d85ddbbd30a78e48978bd274,
         for GNU/Linux 3.2.0, not stripped
source_stamp=@79562ffc613369905d4d861c785bcf0e53b49f95 (embedded string)
build_variant=production (ironkeeper version --json)
blkid=linked against /lib/x86_64-linux-gnu/libblkid.so.1; 15 undefined blkid
      symbols, none of them a metadata-writing interface
test_seams=0 (strings: ironkeeperTestSeams | IRONKEEPER_TEST_TOOL_DIR |
               IRONKEEPER_FIXTURE_AUTHORITY | ironkeeperTesting)
aggregate=42 suites ok, AGG_EXIT=0 (native Linux amd64, -d:ironkeeperTestSeams
          -d:ironkeeperBlkid), including service-diagnostic-submission (27
          checks) and scsi_protocol_witnesses (313 checks)
staged_at=/root/irk-staging/79562ffc613369905d4d861c785bcf0e53b49f95/ironkeeper
deployed=no
```

Recipe (the established native libblkid recipe, one artefact, source commit
stamped):

```
nim c --mm:orc --hints:off --path:src --path:.deps/jschema --passC:-Isrc \
  -d:release --opt:speed -d:ironkeeperBlkid --passC:-D_GNU_SOURCE \
  --passC:-pthread --passL:-pthread --passL:-lblkid \
  -d:ironkeeperSourceCommit=79562ffc613369905d4d861c785bcf0e53b49f95 \
  -o:build/ironkeeper src/ironkeeper.nim
```

The deployed incumbent (`da0d60ae…`, sha256 `107a3dad…`) was **not** replaced:
the artefact is staged only. No physical submission was made, and no diagnostic
command of any kind reached a physical device.

The disposition of this ACT is `SAS_DIAGNOSTIC_SUBMISSION_INTEGRATION_INCOMPLETE`:
the artefact and the native aggregate are established, but the complete
submission-to-receipt path is **not** qualified, because the diagnostic worker
segfaults while composing the terminal receipt (see
`w2-worker-journal-segv.log`).
