# W1 — non-vacuity of the containment witness

ACT-IRONKEEPER-M2-DURABLE-WORKER-SUPERVISION-01
Subject: commit `0a965f3dba6612dba68cca03cbe5b872a0e7265b`
Host: developer workstation (nim 2.2.4, ORC), `-d:ironkeeperTestSeams`

`tests/unit/service_units_tests.nim` asserts that a worker unit declares no
dependency on the control plane. A witness that cannot fail proves nothing,
so the check was **reversed** and the suite rerun:

```
injected    "--property=PartOf=ironkeeper.service" into fixedProperties()
observed    FAIL service-units (1 of 52 checks failed)
              - T: expected the unit declares no `PartOf=`
restored    cp /tmp/units.nim.orig src/ironkeeper/service/units.nim
            git status --short  ->  (empty)
            grep -c 'PartOf=ironkeeper.service' src/ironkeeper/service/units.nim
              -> 0
```

The same witness fails if `Restart=no`, `KillMode=mixed`,
`RuntimeMaxSec=3600s`, `NoNewPrivileges=yes`, `ProtectSystem=strict` or the
`ReadWritePaths` entry is removed, because each is asserted as a member of
the property list rather than as a substring of the whole vector.

The restored implementation passes 52 of 52 checks:

```
ok   service-units (52 checks, 0 ms)
ok   unit-suites
```

The control plane's own containment is unchanged by this work:

```
deploy/ironkeeper.service:35: KillMode=mixed
```

No deliberately broken implementation is committed: the reversal existed
only for the duration of the witness above.
