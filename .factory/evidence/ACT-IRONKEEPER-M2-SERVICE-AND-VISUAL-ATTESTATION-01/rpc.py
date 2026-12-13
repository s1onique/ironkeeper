#!/usr/bin/env python3
"""The operator's Unix-socket client for the Ironkeeper control plane.

usage: rpc.py <method> [json-params]

The client sends one newline-delimited JSON-RPC 2.0 request and prints the
whole response. It is a *client*: it authorises nothing and decides nothing.
"""
import json
import os
import socket
import sys

# The default control socket. IRONKEEPER_SOCKET lets the same client drive a
# second instance (for example a fixture instance on its own socket); it
# changes nothing about authority -- the kernel still decides who may connect.
SOCKET_PATH = os.environ.get("IRONKEEPER_SOCKET", "/run/ironkeeper/control.sock")


def call(method, params=None, request_id=1):
    socket_ = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    socket_.settimeout(30)
    socket_.connect(SOCKET_PATH)
    payload = json.dumps({"jsonrpc": "2.0", "id": request_id,
                          "method": method, "params": params or {}})
    socket_.sendall((payload + "\n").encode())
    data = b""
    while not data.endswith(b"\n"):
        chunk = socket_.recv(65536)
        if not chunk:
            break
        data += chunk
    socket_.close()
    return json.loads(data.decode())


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rpc.py <method> [json-params]", file=sys.stderr)
        sys.exit(2)
    arguments = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
    print(json.dumps(call(sys.argv[1], arguments), indent=2))
