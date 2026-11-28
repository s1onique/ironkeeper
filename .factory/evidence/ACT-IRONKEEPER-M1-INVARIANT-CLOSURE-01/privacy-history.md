# Public-history privacy

The privacy status is **carried forward unchanged** from the predecessor
and is **not** resolved by this ACT.

* The public history of the pushed branch still carries the private
  identifiers of the predecessor's session. They are in the commits that
  are reachable from the branch, and the remediation requires an
  operator-authorised history rewrite.
* No credential reconnaissance was performed in this ACT.
* No credential rotation, no history rewriting and no remote-ref deletion
  was performed or is authorised by this ACT.
* The original hardware identifiers were **not** searched for or
  reproduced again. The fixtures of this ACT use synthetic identifiers
  only, and the fixture device `sdi` carries the synthetic serial
  `SEAGATE-ST900MM0021` and the synthetic world-wide names
  `5000c500a1b2c3d9` and `0x5000c500ffffffff`.

The public-history privacy status therefore remains an **operator
decision**: it is `UNRESOLVED` in the receipt of this ACT, exactly as it
was in the receipt of the predecessor.
