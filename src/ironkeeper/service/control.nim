## The Unix control socket of the Ironkeeper service.
##
## The socket carries newline-delimited JSON-RPC 2.0. The connection state
## machine here owns framing, bounds and deadlines; the method vocabulary
## lives in `rpc`, and the operations live in `operations`.
##
## Every connection is bounded: the service refuses to hold more than a
## fixed number of them, refuses a request larger than a fixed size, and
## closes a connection that has been idle past its deadline. A client that
## disappears is noticed at the next readable event and its buffers are
## released.

import std/[json, os, posix, strutils, times]

from ironkeeper/service/net import Listener, acceptConnection, peerIdentity,
  receiveSome, sendSome, PeerIdentity
from ironkeeper/service/rpc import handleRequest, RpcOutcome, errorResponse,
  InvalidRequestCode
from ironkeeper/service/state import ServiceState, MaxConnections,
  MaxRequestBytes, DefaultRequestDeadlineSeconds
from ironkeeper/service/atomic import utcNow

type
  ControlConnection* = object
    ## One open control connection.
    fd*: cint
    peer*: PeerIdentity
    buffer*: string
      ## The bytes received but not yet framed into a request.
    pending*: string
      ## The response bytes the socket has not accepted yet.
    lastActivity*: float
    closing*: bool

proc acceptConnections*(state: ServiceState, listener: Listener,
                        connections: var seq[ControlConnection]) =
  ## Accept every pending connection within the configured bound.
  ##
  ## A connection beyond the bound is refused by closing it immediately: an
  ## unbounded accept loop is a denial of service against the service
  ## itself.
  if listener.fd < 0:
    return
  while connections.len < MaxConnections:
    let fd = acceptConnection(listener)
    if fd < 0:
      return
    connections.add ControlConnection(fd: fd, peer: peerIdentity(fd),
                                      buffer: "", pending: "",
                                      lastActivity: epochTime(),
                                      closing: false)
  discard state

proc dropConnection(connections: var seq[ControlConnection], index: int) =
  ## Close one connection and release its buffers.
  if connections[index].fd >= 0:
    discard close(SocketHandle(connections[index].fd))
  connections[index].fd = -1

proc pump*(state: var ServiceState,
           connections: var seq[ControlConnection]) =
  ## Serve every readable control connection.
  block:
    var index = 0
    while index < connections.len:
      var connection = connections[index]
      var keep = true
      if connection.fd >= 0 and connection.closing:
        # The peer was told it is unauthorised: the response is flushed once
        # and the connection is then closed.
        var written = 0
        discard sendSome(connection.fd, connection.pending, written)
        connection.pending = ""
        dropConnection(connections, index)
        keep = false
      elif connection.fd >= 0:
        let read = receiveSome(connection.fd, connection.buffer,
                               MaxRequestBytes)
        if not read.ok:
          let outcome = handleRequest(state, connection.buffer,
                                      connection.peer)
          connection.pending.add outcome.body & "\n"
          connection.buffer = ""
          connection.closing = true
        elif read.closed:
          keep = false
          dropConnection(connections, index)
        else:
          connection.lastActivity = epochTime()
          while true:
            let newline = connection.buffer.find('\n')
            if newline < 0:
              break
            let line = connection.buffer[0 ..< newline]
            connection.buffer = connection.buffer[newline + 1 .. ^1]
            let outcome = handleRequest(state, line, connection.peer)
            connection.pending.add outcome.body & "\n"
            if outcome.closeAfter:
              connection.closing = true
        if connection.fd >= 0 and connection.pending.len > 0:
          var written = 0
          let sent = sendSome(connection.fd, connection.pending, written)
          if not sent:
            keep = false
            dropConnection(connections, index)
          else:
            if written > 0:
              connection.pending = connection.pending[written .. ^1]
            if connection.closing and connection.pending.len == 0:
              keep = false
              dropConnection(connections, index)
        # The request deadline: a connection that has been idle for longer
        # than the bound is answered with an explicit error and closed.
        if connection.fd >= 0 and
           epochTime() - connection.lastActivity >
             float(DefaultRequestDeadlineSeconds):
          var written = 0
          discard sendSome(connection.fd,
            errorResponse(newJNull(), InvalidRequestCode,
              "the request deadline expired") & "\n", written)
          keep = false
          dropConnection(connections, index)
      else:
        keep = false
      if keep:
        connections[index] = connection
        inc index
      else:
        connections.delete(index)

proc closeAll*(connections: var seq[ControlConnection]) =
  ## Close every control connection at shutdown.
  for index in 0 ..< connections.len:
    if connections[index].fd >= 0:
      discard close(SocketHandle(connections[index].fd))
      connections[index].fd = -1
  connections.setLen(0)
