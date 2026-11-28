# The corrections of this ACT

## W1 - the native filesystem ABI

`src/ironkeeper/storage/fsauth.nim` no longer names the open flags
numerically. A minimal C shim resolves `O_DIRECTORY`, `O_NOFOLLOW` and
`O_CLOEXEC` from `<fcntl.h>` of the platform that is compiled for, and
the Nim side calls them. The predecessor's hardcoded table used the
value of `O_PATH` under the name of `O_DIRECTORY`, which accepts a
regular file.

The opened object is now **verified**: the descriptor is examined with
`fstat`, and a descriptor that does not refer to a directory is closed
and refused. The close-on-exec flag is read back with `fcntl(F_GETFD)`.

The unused hardcoded `AT_FDCWD` is gone, and the resolution of a path
is now component-wise with `O_NOFOLLOW`.

## W2 - the evidence authority

  * The parent directory has an explicit trust policy: a real
    directory, owned by the effective user, not writable by the group
    or by the other users. The check is made on the descriptor.
  * Every artefact name is one safe path component, is not a reserved
    name of the bundle and is not used twice. The check precedes the
    creation of the bundle, so a refused export leaves nothing behind.
  * The manifest is published by a **link**, which the kernel creates
    only when the destination does not exist. An existing manifest is
    never overwritten.
  * The invocation directory is verified after its acquisition: the
    identity of the name inside the parent and the identity of the
    descriptor have to be the same, so a directory that was replaced
    between its creation and its acquisition is refused.

## W3 - the actual identity wire formats

The tool identity is read from the shapes that `smartctl` actually
produces: the string member `logical_unit_id` for a SCSI device and the
object `wwn` with the members `naa`, `oui` and `id` for an ATA device.
The ATA identifier is reconstructed from its components with the range
checks of the components.

## W4 - the separation of health and acquisition

Only the bits 0 to 2 of the exit status of `smartctl` concern the
acquisition. The bits 3 to 7 concern the health of the device and its
history, and they never break the coverage of the acquisition.

## W5 - the Linux namespace ABI and the numeric authority

  * The EUI-64 and the NGUID share the prefix `eui.` and are
    distinguished by their length; the composite fallback of the kernel
    names no persistent identifier and is given no authority.
  * The identifier attributes of the kernel are space separated bytes,
    and the discovery normalises them.
  * A world-wide name is judged by the representation of **its own**
    protocol, and a device of an unknown transport is never classified
    as SCSI.
  * Two observations of the same namespace identifier are compared with
    each other, and a disagreement is a contradiction.
  * The companion check of a numeric value does not depend on the
    representation of the value, and a contradictory normalised
    observation makes the acquisition incomplete.

## W6 - the bounded executor

The reaping path distinguishes the three cases of a wait, is bounded by
a monotonic deadline, and never leaves a zombie behind. The fault
injection controls of the executor and of the evidence export exist only
in a test-enabled compilation unit.
