import os
import socketserver

NAME = os.environ["SERVICE_NAME"]
BODY = ('{"target": "%s", "service": "eap-demo-stand-in"}\n' % NAME).encode()
# 200 rather than 501: the dialler classifies on whether an HTTP response
# arrived at all, not on its status, and a reader who sees 501 concludes the
# service is broken when the point is that the PATH worked.
# The identifying header comes FIRST, right after the status line, so a
# caller that reads only the start of the response still learns which target
# answered. A dial that reads a fixed small buffer is the normal case.
REPLY = (
    "HTTP/1.1 200 OK\r\n"
    f"X-EAP-Target: {NAME}\r\n"
    "Content-Type: application/json\r\n"
    f"Content-Length: {len(BODY)}\r\n"
    "Connection: close\r\n\r\n"
).encode() + BODY

#: How long to wait for a request before answering anyway. Long enough for a
#: client mid-send, short enough that a caller which sends nothing - a bare
#: TCP prober - is not charged a long pause on every dial.
READ_WAIT_S = 0.5


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        # Read the request before replying. Without this a client still
        # sending headers can get the response and a closed socket in the
        # same breath and see a reset - and a reset is this demo's proof of
        # admission, so it must never come from our own impatience. The
        # content is never inspected: every caller gets the same answer, so
        # the answer cannot depend on what was asked.
        self.request.settimeout(READ_WAIT_S)
        try:
            self.request.recv(8192)
        except OSError:
            pass
        self.request.sendall(REPLY)


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


Server(("0.0.0.0", int(os.environ["SERVICE_PORT"])), Handler).serve_forever()
