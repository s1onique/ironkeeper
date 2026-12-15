# Corrections and reversals (C2 continuation 02)

Subject under correction: ee87831746c9fe2ea585090cfbeadb5606891e65
Correction commit:      6fc80c2891b5aa5854591728ba3aaa43182c6cfd
tree:                   64e0a76b140270fce017605c69a833efd2768e9a
parent:                 ee87831746c9fe2ea585090cfbeadb5606891e65
subtree src:            085646f290acd108f68da41bf17a89acd9f3ab5b
subtree tests:          9cddc0fd0a83be98ab298867684f03ffd0104e45
subtree tools:          92924c829c34e8dab514b1cf0140b709fb0dac3b

All results observed on root@192.168.50.201, Nim 2.4.2, ORC,
IRK_DEPS_PATH=/opt/nimdeps/jschema/src, --passC:-I<root>/src.

| finding | verdict | baseline | reversal result | restored digest |
|---|---|---|---|---|
| F02 | REPRODUCED_CORRECTED | 123 checks pass | 7/123 fail: BR17, BR18, BR20 (fokPresent where fokUnobservable required) | 2c659bc68164f659269509a13ddcc8c4eb80e902023123e89cc7b6a62cc89771 |
| F03 | REPRODUCED_CORRECTED | 180 checks pass | 1/180 fail: SY02; separately 1/180 fail: SY04 | 5c387df327dec59ac93893b55f894fe83d0a243548d14742572f44ceb6452e8b |
| F04 | REPRODUCED_CORRECTED | 172 checks pass | 4/172 fail: RV07 x3, RV03 (derived_absent where refusal required) | 6ba81a19d77f1f160550b72506761348aef721b6067201ecda3958c884c239f4 |
| F08 | REPRODUCED_CORRECTED | 137 checks pass | 8/137 fail: BR23, BR24, BR26, BR27; BR25 correctly still passes | cab8a427f131a7dde604c7441ffffe1abaeef57711e9884cdbf2876c6404a557 |
| F09 | REPRODUCED_CORRECTED | 156 checks pass | 1/156 fail: F09-05 (served 61 where the path named 60) | 8348ee4b8af4c2b7015b62d73e82a596c3cdee1b9766e8fe4224a3b4f4209a65 |
| F06 | REPRODUCED_CORRECTED | 11/11 cache checks pass | 3/11 fail: LRU eviction, LRU survivor, negative-original retention | n/a (served script text) |
| F07 | REPRODUCED_CORRECTED | as above | as above | n/a (served script text) |

Every reversal was applied to a disposable copy, observed to fail for the
intended reason and nothing else, then reverted from a saved original. Each
restored digest above equals the pre-reversal digest of that file and each file
showed zero reversal residue.

Final module result: tests/unit/service_bounded_evidence_tests.nim, 185 checks,
exit 0, including the pre-existing BR01-BR15, CA01-CA15 and SB01-SB14 witnesses.
SY08: tests/unit/service_durability_tests.nim, 300 checks, exit 0.
