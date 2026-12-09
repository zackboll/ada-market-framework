# SPDX-License-Identifier: Apache-2.0
"""Independent loopback wire server and ephemeral CA for offline HTTPS tests."""

import contextlib
import os
from pathlib import Path
import socketserver
import ssl
import subprocess
import threading

KEY = b"invented-key.for_https~tests"
SECRET = b"invented-secret.for_https~tests"
DNS = "probe-dns.invalid"
BODY = b"a\x00bc"


def clean_env():
    return {"PATH": os.defpath, "LC_ALL": "C"}


def certificates(directory):
    def openssl(*args):
        subprocess.run(["openssl", *args], cwd=directory, env=clean_env(),
                       check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    openssl("req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
            "-subj", "/CN=Offline HTTPS Test CA", "-keyout", "ca.key", "-out", "ca.pem",
            "-addext", "basicConstraints=critical,CA:TRUE")
    (directory / "index").touch()
    (directory / "index.attr").write_text("unique_subject = no\n")
    (directory / "serial").write_text("1000\n")
    (directory / "ca.cnf").write_text("""
[ ca ]
default_ca = test_ca
[ test_ca ]
database = index
serial = serial
new_certs_dir = .
certificate = ca.pem
private_key = ca.key
default_md = sha256
default_days = 2
policy = common
[ common ]
commonName = supplied
[ leaf ]
basicConstraints = critical,CA:FALSE
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,DNS:probe-dns.invalid
[ wrong ]
basicConstraints = critical,CA:FALSE
extendedKeyUsage = serverAuth
subjectAltName = DNS:not-localhost.invalid
""")
    openssl("req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Offline Test Leaf",
            "-keyout", "leaf.key", "-out", "leaf.csr")
    for name, ext, dates in (
        ("valid", "leaf", ()), ("wrong", "wrong", ()),
        ("expired", "leaf", ("-startdate", "20000101000000Z", "-enddate", "20000102000000Z")),
    ):
        openssl("ca", "-batch", "-notext", "-config", "ca.cnf", "-extensions", ext,
                "-in", "leaf.csr", "-out", name + ".pem", *dates)


def response(body=b"", status=b"200 OK", extra=b""):
    return (b"HTTP/1.1 " + status + b"\r\nContent-Length: " + str(len(body)).encode()
            + b"\r\nConnection: close\r\n" + extra + b"\r\n" + body)


def header_block(size, interim=False):
    start = b"HTTP/1.1 103 Early Hints\r\n" if interim else b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n"
    return start + b"X-Budget: " + b"x" * (size - len(start) - 14) + b"\r\n\r\n"


class WireServer(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def __init__(self, directory, certificate, routes):
        self.routes = routes
        self.requests = []
        self.accepted = 0
        self.lock = threading.Lock()
        self.context = None
        if certificate not in (None, "plain"):
            self.context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            self.context.load_cert_chain(directory / (certificate + ".pem"), directory / "leaf.key")
        self.plain = certificate == "plain"
        super().__init__(("127.0.0.1", 0), Handler)

    @property
    def port(self):
        return self.server_address[1]

    def get_request(self):
        sock, address = super().get_request()
        with self.lock:
            self.accepted += 1
        return sock, address


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(4)
        try:
            if self.server.context is None and not self.server.plain:  # A stalled TLS handshake.
                self.request.recv(4096)
                self.request.recv(1)
                return
            with (contextlib.nullcontext(self.request) if self.server.plain else
                  self.server.context.wrap_socket(self.request, server_side=True)) as peer:
                request = b""
                while b"\r\n\r\n" not in request and len(request) < 4096:
                    data = peer.recv(4096)
                    if not data:
                        return
                    request += data
                with self.server.lock:
                    self.server.requests.append(request)
                target = request.split(b"\r\n", 1)[0].split(b" ")[1]
                route = self.server.routes.get(target, response(status=b"404 Not Found"))
                if callable(route):
                    route(peer)
                else:
                    peer.sendall(route)
                # Send TLS close_notify (needed for a well-formed EOF response).
                if not self.server.plain:
                    peer.unwrap().close()
        except (OSError, IndexError):
            # Negative controls intentionally abandon the connection.
            return


@contextlib.contextmanager
def server(directory: Path, certificate="valid", routes=None):
    with WireServer(directory, certificate, routes or {}) as wire:
        worker = threading.Thread(target=wire.serve_forever, kwargs={"poll_interval": 0.03})
        worker.start()
        try:
            yield wire
        finally:
            wire.shutdown()
            worker.join()