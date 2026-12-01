import ironkeeper/storage/ownership/collect
import ironkeeper/storage/types

# Authority-bearing root injection: a caller names its own observation roots.
var request = CollectionRequest(
  subjectKey: "8:16",
  roots: OwnershipRoots(
    sysfsRoot: "/fixture/sys",
    procRoot: "/fixture/proc",
    devRoot: "/fixture/dev",
    udevDataRoot: "/fixture/udev/data",
  ),
)
discard collectSubjectOwnership(request)
