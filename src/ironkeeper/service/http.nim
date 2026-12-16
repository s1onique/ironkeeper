## The embedded web surface of the Ironkeeper service.
##
## The service serves one page and four read-only API routes on a loopback
## listener. There is no build pipeline, no external asset and no write
## route: starting and cancelling an operation remain Unix-socket methods.
##
## Every response is bounded and explicitly typed, and a value that was not
## observed is rendered as unavailable rather than omitted.

import std/[json, os, posix, strutils, times]

from ironkeeper/service/net import Listener, acceptConnection, receiveSome,
  sendSome
from ironkeeper/service/state import ServiceState, MaxConnections,
  statusDocument, devicesDocument, jobsDocument, diagnosticDocument, findJob,
  jobView, derivedInterpretationDocument, terminalReceipt
from ironkeeper/service/dashboard import DashboardHtml
from ironkeeper/service/diagnostic_view import parsePageIndex

const
  HttpRequestLimitBytes* = 16 * 1024
    ## The largest request the dashboard surface accepts.
  HttpIdleSeconds* = 10
    ## How long an incomplete request may stay open.

type
  HttpConnection* = object
    ## One open dashboard connection.
    fd*: cint
    buffer*: string
    pending*: string
    lastActivity*: float
    closing*: bool

  HttpResponse* = object
    ## One rendered response.
    status*: int
    contentType*: string
    body*: string

proc respond(status: int, contentType, body: string): HttpResponse =
  ## One response with its own content type.
  HttpResponse(status: status, contentType: contentType, body: body)

proc statusText(status: int): string =
  ## The reason phrase of a status code.
  case status
  of 200: "OK"
  of 400: "Bad Request"
  of 404: "Not Found"
  of 405: "Method Not Allowed"
  else: "Internal Server Error"

proc route*(state: ServiceState, target: string): HttpResponse =
  ## Render one API route.
  ##
  ## The route set is closed. A path that is not one of these routes is a
  ## 404 and nothing is read from the file system on its behalf: the
  ## dashboard cannot be used to fetch an arbitrary host file.
  if target == "/" or target == "/index.html":
    return respond(200, "text/html; charset=utf-8", DashboardHtml)
  if target == "/api/v1/status":
    return respond(200, "application/json",
                   state.statusDocument.pretty(2) & "\n")
  if target == "/api/v1/devices":
    return respond(200, "application/json",
                   state.devicesDocument.pretty(2) & "\n")
  if target == "/api/v1/jobs":
    return respond(200, "application/json",
                   state.jobsDocument.pretty(2) & "\n")
  if target.startsWith("/api/v1/jobs/"):
    let jobId = target["/api/v1/jobs/".len .. ^1]
    let found = state.findJob(jobId)
    if not found.ok:
      return respond(404, "application/json",
                     "{\"error\":\"no_job\",\"job_id\":" & escapeJson(jobId) &
                     "}\n")
    return respond(200, "application/json",
                   state.jobView(found.record).pretty(2) & "\n")
  if target.startsWith("/api/v1/diagnostics/"):
    let rest = target["/api/v1/diagnostics/".len .. ^1]
    var jobId = rest
    var page = 0
    var wantsDerived = false
    var wantsReceipt = false
    if rest.endsWith("/interpretation"):
      wantsDerived = true
      jobId = rest[0 ..< rest.len - "/interpretation".len]
    elif rest.endsWith("/receipt"):
      wantsReceipt = true
      jobId = rest[0 ..< rest.len - "/receipt".len]
    else:
      let marker = rest.rfind("/events/")
      if marker > 0:
        jobId = rest[0 ..< marker]
        let pageText = rest[marker + "/events/".len .. ^1]
        # The page identity is part of the request's meaning. An index the
        # service silently normalised would make the published page differ from
        # the page the caller asked for, so a signed, empty, over-wide,
        # leading-zero or non-decimal index is refused rather than repaired.
        let parsed = parsePageIndex(pageText)
        if not parsed.ok:
          return respond(400, "application/json",
                         "{\"error\":\"malformed_page\",\"reason\":" &
                           escapeJson(parsed.reason) & "}\n")
        page = parsed.value
    if jobId.len == 0:
      return respond(404, "application/json", "{\"error\":\"no_job\"}\n")
    if wantsDerived:
      # The corrected offline interpretation of the bytes this job captured.
      # It is read from the job's own directory and served only when it binds
      # to the receipt the service holds; the original stays at /receipt.
      let derived = state.derivedInterpretationDocument(jobId)
      if not derived.ok:
        return respond(404, "application/json",
                       "{\"error\":\"" & derived.reason & "\",\"job_id\":" &
                       escapeJson(jobId) & "}\n")
      return respond(200, "application/json",
                     derived.document.pretty(2) & "\n")
    if wantsReceipt:
      # The complete original terminal receipt, byte-for-byte, so that a
      # bounded dashboard excerpt can be checked against what it summarises.
      let receipt = state.terminalReceipt(jobId)
      if not receipt.ok:
        return respond(404, "application/json",
                       "{\"error\":\"" & receipt.reason & "\",\"job_id\":" &
                       escapeJson(jobId) & "}\n")
      return respond(200, "application/json", receipt.body)
    let detail = state.diagnosticDocument(jobId, page)
    if not detail.ok:
      return respond(404, "application/json",
                     "{\"error\":\"" & detail.reason & "\",\"job_id\":" &
                     escapeJson(jobId) & "}\n")
    # An event page the roster cannot represent is refused rather than published
    # as an empty success: an absent roster and an out-of-range index are not
    # pages of anything. The authority that holds the roster states the decision,
    # so the route consumes it instead of re-deriving it.
    let pageDoc = detail.document["events"]
    if pageDoc.kind == JObject and pageDoc.hasKey("page_valid") and
       pageDoc["page_valid"].kind == JBool and
       not pageDoc["page_valid"].getBool:
      let why =
        if pageDoc.hasKey("reason") and pageDoc["reason"].kind == JString:
          pageDoc["reason"].getStr
        else: "the requested event page is not available"
      return respond(404, "application/json",
                     "{\"error\":\"page_unavailable\",\"job_id\":" &
                     escapeJson(jobId) & ",\"reason\":" & escapeJson(why) & "}\n")
    return respond(200, "application/json",
                   detail.document.pretty(2) & "\n")
  respond(404, "application/json", "{\"error\":\"not_found\"}\n")

# ---- connection handling ---------------------------------------------------

proc render(connection: HttpConnection, response: HttpResponse): string =
  ## Render a response as an HTTP/1.1 message.
  ##
  ## The connection is closed after every response, so a slow or absent
  ## client cannot hold a descriptor against a bounded connection budget.
  discard connection
  "HTTP/1.1 " & $response.status & " " & statusText(response.status) &
    "\r\nContent-Type: " & response.contentType &
    "\r\nContent-Length: " & $response.body.len &
    "\r\nCache-Control: no-store" &
    "\r\nX-Content-Type-Options: nosniff" &
    "\r\nReferrer-Policy: no-referrer" &
    "\r\nConnection: close\r\n\r\n" & response.body

proc acceptConnections*(listener: Listener,
                        connections: var seq[HttpConnection]) =
  ## Accept every pending dashboard connection within the bound.
  if listener.fd < 0:
    return
  while connections.len < MaxConnections:
    let fd = acceptConnection(listener)
    if fd < 0:
      return
    connections.add HttpConnection(fd: fd, buffer: "", pending: "",
                                   lastActivity: epochTime(), closing: false)

proc pump*(state: var ServiceState, connections: var seq[HttpConnection]) =
  ## Serve every readable dashboard connection.
  var index = 0
  while index < connections.len:
    var connection = connections[index]
    var keep = true
    if connection.pending.len > 0 and connection.closing:
      var written = 0
      discard sendSome(connection.fd, connection.pending, written)
      keep = false
    else:
      let read = receiveSome(connection.fd, connection.buffer,
                             HttpRequestLimitBytes)
      if not read.ok:
        connection.pending = render(connection, respond(400,
          "application/json", "{\"error\":\"request_too_large\"}\n"))
        connection.closing = true
      elif read.closed:
        keep = false
      else:
        connection.lastActivity = epochTime()
        let headerEnd = connection.buffer.find("\r\n")
        if headerEnd > 0:
          let parts = connection.buffer[0 ..< headerEnd].split(' ')
          if parts.len < 2:
            connection.pending = render(connection, respond(400,
              "application/json", "{\"error\":\"malformed_request\"}\n"))
          elif parts[0] != "GET":
            connection.pending = render(connection, respond(405,
              "application/json", "{\"error\":\"method_not_allowed\"}\n"))
          else:
            var target = parts[1]
            let query = target.find('?')
            if query >= 0:
              target = target[0 ..< query]
            connection.pending = render(connection, state.route(target))
          connection.closing = true
      if connection.fd >= 0 and connection.pending.len > 0:
        var written = 0
        let sent = sendSome(connection.fd, connection.pending, written)
        if not sent:
          keep = false
        elif written > 0:
          connection.pending = connection.pending[written .. ^1]
      if connection.fd >= 0 and
         epochTime() - connection.lastActivity > float(HttpIdleSeconds):
        keep = false
    if keep:
      connections[index] = connection
      inc index
    else:
      if connection.fd >= 0:
        discard close(SocketHandle(connection.fd))
      connections.delete(index)

proc closeAll*(connections: var seq[HttpConnection]) =
  ## Close every dashboard connection at shutdown.
  for index in 0 ..< connections.len:
    if connections[index].fd >= 0:
      discard close(SocketHandle(connections[index].fd))
      connections[index].fd = -1
  connections.setLen(0)
