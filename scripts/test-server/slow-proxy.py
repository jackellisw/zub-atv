#!/usr/bin/env python3
"""A proxy in front of a test server that holds every image request for DELAY_MS before
forwarding it, like a server resizing artwork it has never resized before. Everything
else passes straight through. Logs one JSON line per image request to LOG:
{"t": unix seconds, "event": "start" | "done" | "abort", "path": ...}; "abort" means the
client closed the connection while the request was held.

  slow-proxy.py LISTEN_PORT UPSTREAM_URL DELAY_MS LOG
"""
import http.client
import json
import select
import socket
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, UPSTREAM, DELAY, LOG = int(sys.argv[1]), urllib.parse.urlsplit(sys.argv[2]), int(sys.argv[3]) / 1000, sys.argv[4]
lock = threading.Lock()
log = open(LOG, "a", buffering=1)


def record(event, path):
    with lock:
        log.write(json.dumps({"t": time.time(), "event": event, "path": path}) + "\n")


def closed_within(conn, seconds):
    """Waits up to `seconds`; True as soon as the client hangs up."""
    deadline = time.monotonic() + seconds
    while (left := deadline - time.monotonic()) > 0:
        readable, _, _ = select.select([conn], [], [], left)
        if readable:
            try:
                if conn.recv(1, socket.MSG_PEEK) == b"":
                    return True
            except OSError:
                return True
            time.sleep(min(left, 0.01))
    return False


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def forward(self):
        image = "/Images/" in self.path
        if image:
            record("start", self.path)
            if closed_within(self.connection, DELAY):
                record("abort", self.path)
                self.close_connection = True
                return
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "connection", "accept-encoding")}
        upstream = http.client.HTTPConnection(UPSTREAM.hostname, UPSTREAM.port, timeout=60)
        try:
            upstream.request(self.command, self.path, body=body, headers=headers)
            response = upstream.getresponse()
            data = response.read()
        finally:
            upstream.close()
        try:
            self.send_response(response.status)
            for key, value in response.getheaders():
                if key.lower() not in ("transfer-encoding", "connection", "content-length"):
                    self.send_header(key, value)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)
        except OSError:
            if image:
                record("abort", self.path)
            return
        if image:
            record("done", self.path)

    do_GET = do_POST = do_HEAD = do_DELETE = forward


ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
