## The socket boundary of the Ironkeeper service.
##
## The service owns exactly two listeners: an `AF_UNIX`/`SOCK_STREAM`
## control socket whose filesystem permissions are the authorisation
## boundary, and one HTTP listener bound to a loopback address. Both are
## non-blocking, and the daemon drives them from a single `poll()` loop, so
## that a storage operation running for hours in a worker process cannot
## make the dashboard unresponsive.
##
## This module owns descriptors and bytes. It knows nothing about jobs,
## devices or policy: the control plane and the HTTP surface interpret the
## bytes, and the daemon decides what they may do.

import std/[os, posix, strutils]

when defined(linux):
  const PeerCredentialsOption = cint(17)
    ## `SO_PEERCRED`: the kernel-provided identity of the peer of a Unix
    ## socket. The value is the Linux number of the option; it is written
    ## here rather than imported because the Nim standard library does not
    ## export it.

  type
    Ucred {.importc: "struct ucred", header: "<sys/socket.h>", pure,
            final.} = object
      ## The structure `SO_PEERCRED` fills in.
      pid*: Pid
      uid*: Uid
      gid*: Gid

type
  Listener* = object
    ## One listening socket.
    fd*: cint
    kind*: string
      ## `unix` or `tcp`.
    address*: string
      ## The socket path or the `address:port` that it serves.

  PeerIdentity* = object
    ## The kernel-provided identity of a connected peer.
    available*: bool
    uid*: uint32
    gid*: uint32
    pid*: int32
    reason*: string
      ## Why the identity is unavailable, when it is.

proc setNonBlocking*(fd: cint): bool =
  ## Make a descriptor non-blocking.
  let flags = fcntl(fd, F_GETFL, 0)
  if flags < 0:
    return false
  fcntl(fd, F_SETFL, flags or O_NONBLOCK) >= 0

proc setCloseOnExec*(fd: cint): bool =
  ## Keep a descriptor out of every child process.
  ##
  ## A worker is a child of the service and must not inherit the control
  ## socket or the dashboard listener: an inherited listener would serve
  ## after the service is gone, and an inherited control socket would let a
  ## worker answer RPC it never owned.
  let flags = fcntl(fd, F_GETFD, 0)
  if flags < 0:
    return false
  fcntl(fd, F_SETFD, flags or FD_CLOEXEC) >= 0

proc unixSocketAnswers(path: string): bool =
  ## Whether a process is actually answering on an existing socket file.
  ##
  ## A socket file on disk is not a listener: a service that was killed
  ## leaves the file behind. The file is therefore probed by connecting to
  ## it, and only a socket that answers is treated as occupied.
  let probe = cint(socket(AF_UNIX, SOCK_STREAM, 0))
  if probe < 0:
    return false
  discard setCloseOnExec(probe)
  var address: Sockaddr_un
  address.sun_family = TSa_Family(AF_UNIX)
  if path.len + 1 > address.sun_path.len:
    discard close(SocketHandle(probe))
    return false
  for index in 0 ..< path.len:
    address.sun_path[index] = path[index]
  result = connect(SocketHandle(probe), cast[ptr SockAddr](addr address),
                   SockLen(sizeof(Sockaddr_un))) == 0
  discard close(SocketHandle(probe))

proc openUnixListener*(path: string, mode: int):
                       tuple[ok: bool, listener: Listener, reason: string] =
  ## Listen on an `AF_UNIX`/`SOCK_STREAM` socket at `path`.
  ##
  ## The socket file is created by the bind and its permissions are set
  ## before any connection can be accepted, so the filesystem mode is the
  ## authorisation boundary from the first moment. A socket file left
  ## behind by a service that is no longer running is removed; the control
  ## plane is the only writer of this path.
  if path.len == 0 or not path.startsWith("/"):
    return (false, Listener(), "the control socket path is not absolute")
  let directory = parentDir(path)
  if directory.len > 0:
    try:
      createDir(directory)
    except CatchableError, OSError:
      return (false, Listener(),
        "the control socket directory could not be created: " & directory)
  if unixSocketAnswers(path):
    return (false, Listener(),
      "another service is already answering on " & path)
  # A socket file left behind by a service that no longer runs is not a
  # regular file, so it is removed by an explicit unlink rather than by a
  # regular-file check, which would never see it.
  try:
    removeFile(path)
  except CatchableError, OSError:
    discard
  let fd = cint(socket(AF_UNIX, SOCK_STREAM, 0))
  if fd < 0:
    return (false, Listener(), "the control socket could not be created")
  discard setCloseOnExec(fd)
  var address: Sockaddr_un
  address.sun_family = TSa_Family(AF_UNIX)
  if path.len + 1 > address.sun_path.len:
    discard close(SocketHandle(fd))
    return (false, Listener(), "the control socket path is too long")
  for index in 0 ..< path.len:
    address.sun_path[index] = path[index]
  if bindSocket(SocketHandle(fd), cast[ptr SockAddr](addr address),
          SockLen(sizeof(Sockaddr_un))) < 0:
    discard close(SocketHandle(fd))
    return (false, Listener(),
      "the control socket could not be bound to " & path)
  # The mode is the authorisation boundary and it is set before the socket
  # can be connected to.
  if chmod(path, Mode(mode)) != 0:
    discard close(SocketHandle(fd))
    try:
      removeFile(path)
    except CatchableError, OSError:
      discard
    return (false, Listener(),
      "the permissions of the control socket could not be set")
  if listen(SocketHandle(fd), 16) < 0:
    discard close(SocketHandle(fd))
    return (false, Listener(), "the control socket could not listen")
  discard setNonBlocking(fd)
  (true, Listener(fd: fd, kind: "unix", address: path), "")

proc openTcpListener*(address: string, port: int):
                      tuple[ok: bool, listener: Listener, reason: string] =
  ## Listen on a TCP socket.
  ##
  ## The dashboard is bound to a loopback address; the caller decides the
  ## address and the service never widens it. A port that is already in
  ## use is reported as unavailable rather than retried silently.
  var host: InAddr
  var text = address
  if text == "localhost":
    text = "127.0.0.1"
  if inet_pton(AF_INET, text.cstring, addr host) != 1:
    return (false, Listener(),
      "the dashboard address " & address & " is not an IPv4 address")
  let fd = cint(socket(AF_INET, SOCK_STREAM, 0))
  if fd < 0:
    return (false, Listener(), "the dashboard socket could not be created")
  discard setCloseOnExec(fd)
  var reuse: cint = 1
  discard setsockopt(SocketHandle(fd), SOL_SOCKET, SO_REUSEADDR, addr reuse,
                     SockLen(sizeof(reuse)))
  var socketAddress: Sockaddr_in
  socketAddress.sin_family = TSa_Family(AF_INET)
  socketAddress.sin_port = htons(uint16(port))
  socketAddress.sin_addr = host
  if bindSocket(SocketHandle(fd), cast[ptr SockAddr](addr socketAddress),
          SockLen(sizeof(Sockaddr_in))) < 0:
    discard close(SocketHandle(fd))
    return (false, Listener(), "the dashboard address " & address & ":" &
      $port & " is not available")
  if listen(SocketHandle(fd), 32) < 0:
    discard close(SocketHandle(fd))
    return (false, Listener(), "the dashboard socket could not listen")
  discard setNonBlocking(fd)
  (true, Listener(fd: fd, kind: "tcp", address: address & ":" & $port), "")

proc closeListener*(listener: var Listener) =
  ## Close a listener and remove its socket file when it has one.
  if listener.fd >= 0:
    discard close(SocketHandle(listener.fd))
    listener.fd = -1
  if listener.kind == "unix" and listener.address.len > 0:
    try:
      if fileExists(listener.address):
        removeFile(listener.address)
    except CatchableError, OSError:
      discard

proc acceptConnection*(listener: Listener): cint =
  ## Accept one pending connection, or return -1.
  result = cint(accept(SocketHandle(listener.fd), nil, nil))
  if result >= 0:
    discard setCloseOnExec(result)
    discard setNonBlocking(result)

proc peerIdentity*(fd: cint): PeerIdentity =
  ## The kernel-provided identity of the peer of a Unix socket.
  ##
  ## The identity is asked of the kernel through `SO_PEERCRED`; it is never
  ## read from anything the peer said about itself. A platform that cannot
  ## answer yields an **unavailable** identity, and the control plane then
  ## refuses the request: an unverified caller is not authorised.
  result = PeerIdentity(available: false,
    reason: "the platform does not provide peer credentials")
  when defined(linux):
    var credentials: Ucred
    var length = SockLen(sizeof(Ucred))
    if getsockopt(SocketHandle(fd), SOL_SOCKET, PeerCredentialsOption,
                  addr credentials, addr length) == 0:
      result = PeerIdentity(available: true, uid: credentials.uid,
                            gid: credentials.gid, pid: credentials.pid,
                            reason: "")
    else:
      result.reason = "the peer credentials could not be read"

proc waitReadable*(descriptors: openArray[cint], timeoutMs: int): seq[bool] =
  ## Wait until one of the descriptors is readable.
  ##
  ## A hangup or an error counts as readable, so that a peer that
  ## disappeared is noticed and its buffers are released instead of leaking
  ## a descriptor per disconnect.
  result = newSeq[bool](descriptors.len)
  if descriptors.len == 0:
    discard poll(nil, Tnfds(0), cint(timeoutMs))
    return
  var watched = newSeq[TPollfd](descriptors.len)
  for index, descriptor in descriptors:
    watched[index] = TPollfd(fd: descriptor, events: POLLIN, revents: 0)
  let ready = poll(addr watched[0], Tnfds(watched.len), cint(timeoutMs))
  if ready <= 0:
    return
  for index in 0 ..< descriptors.len:
    let events = watched[index].revents
    result[index] = (events and (POLLIN or POLLHUP or POLLERR)) != 0

proc sendSome*(fd: cint, text: string, written: var int): bool =
  ## Write as much of `text` as the socket accepts.
  ##
  ## `written` is advanced by the bytes actually accepted, so the caller
  ## keeps the unsent remainder and retries when the socket becomes
  ## writable. A blocking retry loop here would stall the dashboard while a
  ## scan is running.
  written = 0
  while written < text.len:
    let sent = send(SocketHandle(fd), unsafeAddr text[written],
                    text.len - written, cint(MSG_NOSIGNAL))
    if sent > 0:
      written += sent
      continue
    if sent < 0:
      let code = errno
      if code == EINTR:
        continue
      if code == EAGAIN or code == EWOULDBLOCK:
        return true
    return false
  true

proc receiveSome*(fd: cint, buffer: var string, limit: int):
                  tuple[ok: bool, closed: bool, reason: string] =
  ## Read what is available, appending to `buffer`.
  ##
  ## The buffer never grows beyond `limit`: a request larger than the bound
  ## is refused instead of growing the buffer until the host runs out of
  ## memory.
  var chunk = newString(4096)
  let count = recv(SocketHandle(fd), addr chunk[0], chunk.len, 0)
  if count > 0:
    if buffer.len + count > limit:
      return (false, false,
        "the request exceeds the bound of " & $limit & " bytes")
    buffer.add chunk[0 ..< count]
    return (true, false, "")
  if count == 0:
    return (true, true, "")
  let code = errno
  if code == EINTR or code == EAGAIN or code == EWOULDBLOCK:
    return (true, false, "")
  (false, false, "the connection failed with errno " & $code)
