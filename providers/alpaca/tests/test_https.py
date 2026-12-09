# SPDX-License-Identifier: Apache-2.0
"""Exercise the actual Ada/libcurl adapter against independent loopback peers."""

import json
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import unittest

from https_fixture import BODY, KEY, SECRET, certificates, clean_env, header_block, response, server

ROOT = Path(__file__).resolve().parents[3]
CLIENT = ROOT / "build/bin/test_https"
RESOLVER = ROOT / "build/obj/https_tests/resolver.so"
CHUNKED = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
EOF = b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n"
HINTS = b"rEtRy-AfTeR:\t3 \r\nX-RateLimit-Reset: 1704171604\r\n"


class HTTPSTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Collector output must be outside a worktree, irrespective of TMPDIR.
        workspace = tempfile.TemporaryDirectory(prefix="alpaca-https-", dir="/tmp")
        cls.addClassCleanup(workspace.cleanup)
        cls.directory = Path(workspace.name)
        certificates(cls.directory)

    def client(self, port, case="ok", *, trust=True, timeout="1.5", cap=4, host="local",
               changes=None, mode="get", args=None):
        env = clean_env() | {"APCA_API_KEY_ID": KEY.decode(), "APCA_API_SECRET_KEY": SECRET.decode()}
        for name, value in (changes or {}).items():
            if value is None:
                env.pop(name, None)
            else:
                env[name] = value
        start = time.monotonic()
        proc = subprocess.run([CLIENT, str(port), host, str(self.directory / "ca.pem") if trust else "-",
                               timeout, str(cap), mode, *(args if args is not None else ["case=" + case])],
                              env=env, cwd=self.directory, capture_output=True, timeout=12)
        elapsed = time.monotonic() - start
        for marker in (KEY, SECRET, b"rotated-not-the-snapshot", b"rotated-secret-not-the-snapshot"):
            self.assertTrue(marker not in proc.stdout + proc.stderr, "synthetic credential escaped")
        self.assertEqual(proc.stderr, b"")
        self.assertEqual(proc.returncode, 0)
        return proc.stdout.decode("ascii"), elapsed

    def check(self, port, case="ok", *, outcome="RECEIVED", status=200, length=0,
              retry="", reset="", binary=False, **options):
        output, elapsed = self.client(port, case, **options)
        self.assertEqual(output, f"result={outcome} status={status} bytes={length}\n"
                         f"retry={retry}\nreset={reset}\nbinary={str(binary).upper()}\n")
        return elapsed

    def test_tls_headers_and_redirect_proxy_rejection(self):
        with server(self.directory, routes={
                b"/v2/stocks/bars?case=ok": response(BODY),
                b"/v2/stocks/bars?case=redirect": response(status=b"302 Found", extra=b"Location: /redirected\r\n"),
        }) as wire, server(self.directory, certificate="plain") as proxy:
            proxy_url = f"http://127.0.0.1:{proxy.port}"
            self.check(wire.port, length=4, binary=True, changes={
                "HTTPS_PROXY": proxy_url, "https_proxy": proxy_url, "ALL_PROXY": proxy_url, "NO_PROXY": "",
            })
            self.check(wire.port, "redirect", status=302)
            self.check(wire.port, trust=False, outcome="PERMANENT", status=0)
            self.assertEqual(proxy.accepted, 0)
            self.assertEqual(len(wire.requests), 2)
            request = wire.requests[0]
            self.assertEqual(request.split(b"\r\n", 1)[0], b"GET /v2/stocks/bars?case=ok HTTP/1.1")
            for header, value in ((b"APCA-API-KEY-ID", KEY), (b"APCA-API-SECRET-KEY", SECRET)):
                self.assertTrue(request.count(value) == 1 and header + b": " + value + b"\r\n" in request)
            self.assertIn(b"Accept-Encoding: identity\r\n", request)
        for cert in ("wrong", "expired"):
            with self.subTest(cert=cert), server(self.directory, certificate=cert) as bad:
                self.check(bad.port, outcome="PERMANENT", status=0)
                self.assertEqual(len(bad.requests), 0)

    def test_deadlines_and_refusal(self):
        with socket.socket() as refused:
            refused.bind(("127.0.0.1", 0))
            self.check(refused.getsockname()[1], outcome="TRANSIENT", status=0)

        gate = threading.Event()

        def stall(peer):
            gate.wait(3)

        with server(self.directory, certificate=None) as handshake, server(
                self.directory, routes={b"/v2/stocks/bars?case=ok": stall}) as response_wait:
            try:
                for wire in (handshake, response_wait):
                    elapsed = self.check(wire.port, timeout="0.180", outcome="TRANSIENT", status=0)
                    self.assertTrue(0.10 < elapsed < 0.85, elapsed)
                    self.assertEqual(wire.accepted, 1)
                self.assertEqual(len(response_wait.requests), 1)
                self.check(response_wait.port, timeout="0.0009", outcome="TRANSIENT", status=0)
                self.assertEqual(response_wait.accepted, 1)
            finally:
                gate.set()

        with server(self.directory, routes={b"/v2/stocks/bars?case=ok": response(BODY)}) as wire:
            # This binary must use libcurl's threaded getaddrinfo backend for
            # this injection. A DNS backend bypassing our shim cannot pass.
            for host in ("dns", "nxdomain"):
                elapsed = self.check(wire.port, host=host, timeout="0.180", outcome="TRANSIENT", status=0,
                                     changes={"LD_PRELOAD": str(RESOLVER),
                                              "MARKET_TEST_RESOLVER_DIR": str(self.directory)})
                self.assertTrue((self.directory / (host + ".seen")).exists())
                if host == "dns":
                    self.assertTrue(0.10 < elapsed < 0.85, elapsed)
            self.assertEqual(wire.accepted, 0)

    def test_body_limits_and_framing(self):
        completed = threading.Event()

        def oversized_without_eof(peer):
            # No EOF and no terminal chunk yet; the cap must abort now, not
            # after completion or the 1.5 s deadline.
            peer.sendall(CHUNKED + b"5\r\nabcde\r\n")
            completed.wait(3)

        routes = {
            "ok": response(BODY), "sized-over": response(BODY + b"!"),
            "chunks": CHUNKED + b"2\r\na\x00\r\n2\r\nbc\r\n0\r\n\r\n",
            "stream": oversized_without_eof, "eof": EOF + BODY, "eof-over": EOF + BODY + b"!",
            "partial": response(BODY)[:-1], "malformed": CHUNKED + b"NO\r\n",
            "no-decode": response(BODY, extra=b"Content-Encoding: gzip\r\n"),
        }
        with server(self.directory, routes=route_cases(routes)) as wire:
            try:
                for case in ("ok", "chunks", "eof", "no-decode"):
                    self.check(wire.port, case, length=4, binary=True)
                for case in ("sized-over", "eof-over", "stream"):
                    elapsed = self.check(wire.port, case, outcome="TOO_LARGE", status=0)
                    self.assertLess(elapsed, 1.0)
                self.check(wire.port, "partial", outcome="TRANSIENT", status=0)
                self.check(wire.port, "malformed", outcome="TRANSIENT", status=0)
                self.assertEqual(len(wire.requests), 9)
            finally:
                completed.set()

    def test_headers_status_and_interruption(self):
        error429 = b"429 Too Many Requests"
        routes = {
            "exact": header_block(65_536), "over": header_block(65_537),
            "aggregate": header_block(34_000, True) * 2 + response(),
            "interim": b"HTTP/1.1 103 Early Hints\r\nRetry-After: 600\r\n\r\n" +
                       response(status=error429, extra=HINTS),
            "duplicate": response(status=error429, extra=HINTS + b"retry-after: 4\r\nx-ratelimit-reset: 5\r\n"),
            "one-duplicate": response(status=error429, extra=HINTS + b"retry-after: 4\r\n"),
            "huge": response(status=error429, extra=b"Retry-After: " + b"9" * 511 +
                             b"\r\nX-RateLimit-Reset: " + b"0" * 511 + b"8\r\n"),
            "hint-echo": response(status=error429, extra=b"Retry-After: " + SECRET + b"\r\n"),
            "error-over": response(b"12345", status=error429, extra=HINTS),
        }
        for status in (401, 403, 429, 503):
            wire_status = str(status).encode() + b" Synthetic"
            routes[str(status)] = response(BODY, status=wire_status, extra=HINTS)
            routes["partial-" + str(status)] = routes[str(status)][:-1]
        with server(self.directory, routes=route_cases(routes)) as wire:
            self.check(wire.port, "exact")
            for case in ("over", "aggregate", "error-over"):
                self.check(wire.port, case, outcome="TOO_LARGE", status=0)
            self.check(wire.port, "interim", status=429, retry="3", reset="1704171604")
            self.check(wire.port, "duplicate", status=429)
            self.check(wire.port, "one-duplicate", status=429, reset="1704171604")
            self.check(wire.port, "huge", status=429, retry="9" * 20, reset="8")
            self.check(wire.port, "hint-echo", status=429)
            for status in (401, 403, 429, 503):
                for case in (str(status), "partial-" + str(status)):
                    self.check(wire.port, case, status=status, retry="3", reset="1704171604")
            self.assertEqual(len(wire.requests), len(routes))

    def test_credentials_and_snapshot(self):
        with server(self.directory, routes=route_cases({"ok": response(BODY),
                     "echo": response(b"abc\x00" + SECRET + b"\x00")})) as wire:
            def preflight(provenance="synthetic", path=".", **changes):
                return self.client(wire.port, mode="preflight", args=[provenance, path], changes=changes)[0]

            rejected = "preflight=REJECTED\n"
            self.assertEqual(preflight(), "preflight=OK\n")
            for invalid in (None, "", "-" * 256, "bad\r\nvalue", "bad/value", "é", "bad\tvalue"):
                self.assertEqual(preflight(APCA_API_KEY_ID=invalid), rejected)
                self.check(wire.port, changes={"APCA_API_SECRET_KEY": invalid}, outcome="PERMANENT", status=0)
            self.assertEqual(preflight(APCA_API_KEY_ID="-" * 255), "preflight=OK\n")
            self.assertEqual(preflight(provenance=KEY.decode()), rejected)
            self.assertEqual(preflight(path=SECRET.decode()), rejected)
            real = self.directory / SECRET.decode()
            real.mkdir()
            (self.directory / "alias").symlink_to(real)
            self.assertEqual(preflight(path="alias/new"), rejected)
            keylog = self.directory / "keylog"
            for value in ("", str(keylog)):
                self.assertEqual(preflight(SSLKEYLOGFILE=value), rejected)
                self.check(wire.port, changes={"SSLKEYLOGFILE": value}, outcome="PERMANENT", status=0)
            self.assertFalse(keylog.exists())
            for query in (KEY.decode(), "%69" + SECRET[1:].decode(), "bad%2", "bad\x1fcontrol", "bad#fragment"):
                self.check(wire.port, args=["token=" + query], outcome="UNSAFE_RESPONSE", status=0)
            self.assertEqual(wire.accepted, 0)
            out, _ = self.client(wire.port, mode="snapshot", cap=128)
            self.assertEqual([line for line in out.splitlines() if line.startswith("result=")], [
                "result=RECEIVED status=200 bytes=4", "result=UNSAFE_RESPONSE status=0 bytes=0",
                "result=PERMANENT status=0 bytes=0",
            ])
            self.assertEqual(len(wire.requests), 2)
            self.assertTrue(all(KEY in req and SECRET in req for req in wire.requests))
            self.assertFalse((self.directory / "should-not-be-created").exists())

    def test_independent_clients_and_cleanup(self):
        barrier = threading.Barrier(4, timeout=2.0)

        def parallel(peer):
            barrier.wait()  # A serialized transport cannot pass this gate.
            peer.sendall(response(BODY))

        with server(self.directory, routes=route_cases({"partial": response(BODY)[:-1],
                     "parallel": parallel})) as wire:
            out, _ = self.client(wire.port, mode="concurrent", timeout="3", cap=128)
            self.assertEqual(out, "concurrent=OK\n")
            self.assertEqual(wire.accepted, 32)
            self.assertEqual(len(wire.requests), 32)

    def test_collector_retry_pagination_and_archive(self):
        config = json.loads((ROOT / "examples/alpaca-request.json").read_text())
        config["request"].update(symbols=["SYNTHA"], limit=1)
        request_file = self.directory / "request.json"
        request_file.write_text(json.dumps(config))
        archive = self.directory / "archive"
        query = (b"/v2/stocks/bars?symbols=SYNTHA&timeframe=1Day&start=2024-01-02T05%3A00%3A00Z"
                 b"&end=2024-01-06T04%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-01-05"
                 b"&currency=USD&sort=asc&limit=1")
        bar = {"t": "2024-01-02T05:00:00Z", "o": 10, "h": 11, "l": 9, "c": 10, "v": 50, "n": 3, "vw": 10}
        first_page = json.dumps({"bars": {"SYNTHA": [bar]}, "next_page_token": "p+/?="}).encode()
        bar["t"] = "2024-01-03T05:00:00Z"
        second_page = json.dumps({"bars": {"SYNTHA": [bar]}, "next_page_token": None}).encode()
        first_request = threading.Event()

        def first(peer):
            if first_request.is_set():
                peer.sendall(response(first_page))
            else:
                first_request.set()
                # End the TLS connection cleanly but interrupt the HTTP body.
                peer.sendall(response(b"error", status=b"429 Too Many Requests", extra=b"Retry-After: 1\r\n")[:-1])

        second_query = query + b"&page_token=p%2B%2F%3F%3D"
        with server(self.directory, routes={query: first, second_query: response(second_page)}) as wire:
            out, _ = self.client(wire.port, mode="collect", args=[str(request_file), str(archive)])
            self.assertEqual(out, "bars=2\n")
            self.assertEqual([req.split(b" ")[1] for req in wire.requests], [query, query, second_query])
            self.assertTrue(all(KEY in req and SECRET in req for req in wire.requests))
        run, = archive.iterdir()
        self.assertTrue(run.name.startswith("run-"))
        for number, body in enumerate((first_page, second_page), 1):
            self.assertEqual((run / "raw" / f"page-{number:06}.json").read_bytes(), body)
        for path in run.rglob("*"):
            if path.is_file():
                content = path.read_bytes()
                self.assertTrue(KEY not in content and SECRET not in content, "credential in archive")


def route_cases(routes):
    return {b"/v2/stocks/bars?case=" + case.encode(): value for case, value in routes.items()}


if __name__ == "__main__":
    unittest.main(verbosity=2)