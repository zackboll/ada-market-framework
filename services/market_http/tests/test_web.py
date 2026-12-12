# SPDX-License-Identifier: Apache-2.0
"""Black-box qualification of the compiled Ada server, on Linux loopback only."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
import http.client
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest
from urllib.parse import urlencode


BIN = Path(__file__).resolve().parents[3] / "build/bin"
HEALTH = "/api/v1/health"
BARS = "/api/v1/demo/bars"
T1, T2, T3, T4 = [f"2024-01-0{i}T05:00:00Z" for i in range(2, 6)]
SECRET = "synthetic-never-disclose-WEB-001"
TIMEOUT = 6


def query(start=T1, end=T3, symbol="SYNTHA"):
    return BARS + "?" + urlencode(dict(symbol=symbol, start=start, end=end))


def authority(port):
    return f"127.0.0.1:{port}"


def reserve():
    sock = socket.socket()
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("127.0.0.1", 0))
    sock.listen(1)
    sock.settimeout(TIMEOUT)
    return sock


def listening_endpoints(pid):
    inodes = {os.readlink(fd) for fd in Path(f"/proc/{pid}/fd").iterdir()}
    listeners = set()
    for name in ("tcp", "tcp6"):
        # IPv6 can be unavailable in a network namespace.
        table = Path(f"/proc/{pid}/net/{name}")
        if not table.exists():
            continue
        for line in table.read_text().splitlines()[1:]:
            fields = line.split()
            if fields[3] == "0A" and f"socket:[{fields[9]}]" in inodes:
                listeners.add((name, fields[1]))
    return listeners


def connect(port):
    return socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT)


def raw(port, wire, method="GET"):
    with connect(port) as sock:
        sock.sendall(wire)
        with http.client.HTTPResponse(sock, method=method) as response:
            response.begin()
            return response.status, response.headers, response.read(4097)


def request(port, path, method="GET", headers=None, read_limit=4097):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=TIMEOUT)
    try:
        connection.request(method, path, headers=headers or {})
        with connection.getresponse() as response:
            return response.status, response.headers, response.read(read_limit)
    finally:
        connection.close()


def head(port, path=HEALTH):
    return f"GET {path} HTTP/1.1\r\nHost: {authority(port)}\r\n".encode()


@contextmanager
def server(name="market-server", stop_signal=signal.SIGTERM, sentinel=False):
    probe = name == "sparrow_probe"
    with TemporaryDirectory(prefix="market-web-") as cwd:
        env = {"LANG": "C", "TZ": "UTC", "HOME": cwd}
        if sentinel:
            env.update(APCA_API_KEY_ID=SECRET, APCA_API_SECRET_KEY=SECRET,
                       HOST="0.0.0.0", PORT="1", ACCESS_LOG="true")
            for file in (".env", "README.md", "settings.json", "example.sqlite3",
                         "runs/raw/page-000001.json", ".git/config"):
                path = Path(cwd, file)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(SECRET)
        # Reserved until just before Start. Retry only a genuine bind race.
        process = None
        try:
            for _ in range(3):
                with reserve() as reservation:
                    port = reservation.getsockname()[1]
                args = [str(port)] if probe else ["--port", str(port)]
                process = subprocess.Popen([BIN / name, *args], cwd=cwd, env=env,
                                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                end = time.monotonic() + TIMEOUT
                while time.monotonic() < end and process.poll() is None:
                    try:
                        status, _, _ = request(port, "/" if probe else HEALTH)
                        if status == 200:
                            break
                    except ConnectionRefusedError:
                        pass
                    time.sleep(0.025)
                else:
                    if process.poll() is not None:
                        out, err = process.communicate(timeout=TIMEOUT)
                        if not probe and b"port unavailable" in err:
                            continue
                        raise AssertionError((name, process.returncode, out, err))
                    raise AssertionError(f"{name} did not become ready")
                break
            else:
                raise AssertionError("could not allocate server port")

            assert listening_endpoints(process.pid) == {("tcp", f"0100007F:{port:04X}")}
            yield port
            process.send_signal(stop_signal)
            out, err = process.communicate(timeout=TIMEOUT)
            assert process.returncode == 0, (name, process.returncode, out, err)
            if not probe:
                assert f"starting http://{authority(port)}/".encode() in out, out
                assert b"market-server: ready\n" in out and b"market-server: stopped\n" in out, out
                assert err == b"", err
            assert SECRET.encode() not in out + err and b"synthetic-fault-marker" not in out + err
            with socket.socket() as again:
                again.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                again.bind(("127.0.0.1", port))
                again.listen(1)
        finally:
            if process is not None:
                if process.poll() is None:
                    process.kill()
                process.communicate(timeout=TIMEOUT)


class WebTests(unittest.TestCase):
    def check_headers(self, headers, content_type):
        self.assertEqual(headers.get("Content-Type"), content_type)
        self.assertEqual(headers.get("X-Content-Type-Options"), "nosniff")
        self.assertEqual(headers.get("X-Frame-Options"), "DENY")
        self.assertIn("default-src 'none'", headers["Content-Security-Policy"])
        self.assertIn("frame-ancestors 'none'", headers["Content-Security-Policy"])
        self.assertIn("connect-src 'self'", headers["Content-Security-Policy"])
        self.assertEqual(headers.get("Cache-Control"), "no-store")
        self.assertEqual(headers.get("Connection"), "close")
        self.assertFalse(any(key.lower().startswith("access-control-") for key in headers))

    def check_json(self, response, status):
        actual, headers, body = response
        self.assertEqual(actual, status, body)
        self.check_headers(headers, "application/json")
        self.assertEqual(int(headers["Content-Length"]), len(body))
        self.assertLessEqual(len(body), 4096)
        self.assertNotIn(SECRET.encode(), body)
        return json.loads(body)

    def error(self, response, status, code):
        obj = self.check_json(response, status)
        self.assertEqual(set(obj), {"error"})
        self.assertEqual(set(obj["error"]), {"code", "message"})
        self.assertEqual(obj["error"]["code"], code)
        self.assertIsInstance(obj["error"]["message"], str)

    def test_standalone_dependency(self):
        for stop_signal in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(stop_signal=stop_signal), server("sparrow_probe", stop_signal) as port:
                status, headers, body = request(port, "/")
                self.assertEqual((status, headers["Content-Type"], body),
                                 (200, "text/html; charset=utf-8", b"<!doctype html><title>Probe</title>"))
                origin = "http://" + authority(port)
                with ThreadPoolExecutor(3) as pool:
                    for status, headers, body in pool.map(
                            lambda _: request(port, "/probe?q=A%3AB", headers={"Origin": origin}), range(12)):
                        self.assertEqual((status, headers["Content-Type"]), (200, "application/json"))
                        self.assertEqual(json.loads(body), {"host": authority(port), "origin": origin, "q": "A:B"})
                self.assertEqual(request(port, "/missing")[0], 404)
                status, headers, body = request(port, "/probe-asset-bound", read_limit=393_217)
                self.assertEqual(status, 200)
                self.assertEqual(int(headers["Content-Length"]), 393_216)
                self.assertEqual(body, b"x" * 393_215 + b"!")
                prefix = head(port, "/probe")
                self.assertEqual(raw(port, prefix + b"X: " + b"x" * 4096 + b"\r\n\r\n")[0], 431)
                self.assertEqual(raw(port, prefix + b"host: invalid\r\n\r\n")[0], 400)
                # Document the first-value-only public API; production must reject this.
                response = raw(port, prefix + b"Origin: expected\r\nOrigin: foreign\r\n\r\n")
                self.assertEqual(json.loads(response[2])["origin"], "expected")
                with connect(port) as early:
                    early.sendall(prefix)
                with connect(port) as idle:
                    self.assertEqual(idle.recv(1), b"")
                self.assertEqual(request(port, "/probe")[0], 200)

    def test_pinned_buffered_post_dispatch(self):
        with server("sparrow_probe") as port:
            for method, fields, body, status in (
                ("POST", "Content-Length: 2", "{}", 200),
                ("POST", "Content-Length: 2049", "", 413),
                ("POST", "Content-Length: 2\r\nContent-Length: 3", "{}", 400),
                ("POST", "Content-Length: 2\r\nContent-Length: 2", "{}", 200),
                ("POST", "Transfer-Encoding: chunked", "2\r\n{}\r\n0\r\n\r\n", 200),
                ("GET", "", "", 405), ("HEAD", "", "", 405),
            ):
                wire = (f"{method} /probe-body HTTP/1.1\r\nHost: {authority(port)}\r\nConnection: close\r\n"
                        + (fields + "\r\n" if fields else "") + "\r\n" + body)
                actual, _, content = raw(port, wire.encode(), method)
                self.assertEqual(actual, status)
                if status == 200:
                    self.assertEqual(content, b"{}")
                if method == "HEAD":
                    self.assertEqual(content, b"")

    def test_cli_and_collision(self):
        def run(*args):
            return subprocess.run([BIN / "market-server", *args], capture_output=True, timeout=TIMEOUT)

        help_result, version = run("--help"), run("--version")
        self.assertEqual(help_result.returncode, 0)
        self.assertIn(b"default port 8080", help_result.stdout)
        self.assertEqual(version.returncode, 0)
        self.assertIn(b"API v1", version.stdout)
        for args in [("--port",), ("--port", "0"), ("--port", "65536"), ("--port", "+1"),
                     ("--port", "8_080"), ("--port", " 80"), ("--port", "0x50"),
                     ("--host", SECRET), ("--version", "extra"), ("--port", "80", "extra")]:
            with self.subTest(args=args):
                result = run(*args)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertNotIn(SECRET.encode(), result.stderr)

        with reserve() as reservation:
            port = reservation.getsockname()[1]
            collision = run("--port", str(port))
            self.assertEqual(collision.returncode, 1)
            self.assertIn(b"port unavailable", collision.stderr)
            self.assertNotIn(b"ready", collision.stdout)
            with connect(port), reservation.accept()[0]:
                pass  # The original listener was not replaced or joined.
        with socket.socket() as released:
            released.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            released.bind(("127.0.0.1", port))
            released.listen(1)

    def test_api(self):
        with server() as port:
            self.error(request(port, "/charts"), 404, "not_found")
            self.error(request(port, query() + "&limit=3"), 400, "invalid_query")
            health = self.check_json(request(port, HEALTH), 200)
            self.assertEqual(health, dict(status="ok", service="ada-market-framework", api_version=1))
            full = self.check_json(request(port, query()), 200)
            self.assertEqual(set(full), {"schema_version", "series", "bars"})
            self.assertEqual(full["schema_version"], 1)
            self.assertEqual(full["series"], dict(provider="synthetic", symbol="SYNTHA", feed="synthetic",
                                                  adjustment="raw", timeframe="1Day", currency="USD"))
            self.assertEqual(full["bars"], [
                dict(timestamp=T1, open="125.50000000", high="127.00000000", low="124.75000000",
                     close="126.25000000", volume="1234567.00000000"),
                dict(timestamp=T2, open="126.12345678", high="129.00000000", low="125.01000000",
                     close="127.50000000", volume="0.00000001"),
                dict(timestamp=T3, open="127.50000000", high="130.00000000", low="127.00000000",
                     close="128.50000000", volume="9999999999.99999999"),
            ])
            self.assertEqual(self.check_json(request(port, query(T2, T3)), 200)["bars"], full["bars"][1:])
            self.assertEqual(self.check_json(request(port, query(T2, T2)), 200)["bars"], full["bars"][1:2])
            self.assertEqual(self.check_json(request(port, query(T4, T4)), 200)["bars"][0]["volume"], "0.00000000")
            empty = self.check_json(request(port, query("2025-01-01T00:00:00Z", "2025-01-02T00:00:00Z")), 200)
            self.assertEqual(empty, full | {"bars": []})
            self.error(request(port, query(T1, T4)), 400, "result_limit")
            self.assertEqual(self.check_json(request(port, query()), 200), full)
            for path in (BARS, BARS + "?", query(symbol="synthA"), query(symbol="SYNTHB"),
                         query(symbol="A B"), query(symbol=""), query(start="2024-02-30T05:00:00Z"),
                         query(end="2024-01-03T05:00:60Z"), query(T3, T1), query(start=T1[:-1]),
                         query() + "&symbol=SYNTHA", query() + "&start=" + T1, query() + "&foo=1",
                         query() + "&", query() + "&&extra=1", query().replace("symbol=", "s%79mbol="),
                         query().replace("SYNTHA", "%G0"), query().replace("SYNTHA", "SYNTHA%00"),
                         query().replace("symbol=", "symbol=="), HEALTH + "?foo=bar", HEALTH + "?"):
                with self.subTest(path=path):
                    self.error(request(port, path), 400, "invalid_query")
            for method in ("POST", "PUT", "PATCH", "DELETE", "OPTIONS", "TRACE", "HEAD"):
                with self.subTest(method=method):
                    response = request(port, HEALTH, method=method)
                    self.assertEqual(response[1].get("Allow"), "GET")
                    if method == "HEAD":
                        self.assertEqual((response[0], response[2]), (405, b""))
                        self.check_headers(response[1], "application/json")
                    else:
                        self.error(response, 405, "method_not_allowed")

    def test_static_authority_and_privacy(self):
        with server(sentinel=True) as port:
            for path, media, marker in (
                ("/", "text/html", b"Ada Market Framework"),
                ("/assets/demo.css", "text/css", b"border-collapse"),
                ("/assets/demo.js", "text/javascript", BARS.encode()),
            ):
                status, headers, body = request(port, path)
                self.assertEqual(status, 200)
                self.check_headers(headers, media + "; charset=utf-8")
                self.assertIn(marker, body)
                self.assertNotIn(SECRET.encode(), body)
                self.assertNotRegex(body, rb"https?://|\bsrc=['\"]//|\bhref=['\"]//")
            for path in ("/missing", "/api/v2/health", "/api/v1/bars", "/api/v1/history/availability", "/assets", "/assets/",
                         "/README.md", "/.env", "/alire.toml", "/settings.json", "/.git/config",
                         "/example.sqlite3", "/runs/raw/page-000001.json", "/assets/../.env",
                         "/assets/%2e%2e/.env", "/assets/%252e%252e/.env", "/assets/%2e%2e%2f.env",
                         "/assets/../assets/demo.js", "/assets%2fdemo.js", "/assets/%64emo.js",
                         "/assets/demo.js/", "/assets/demo.js%00", "//assets/demo.js"):
                with self.subTest(path=path):
                    self.error(request(port, path), 404, "not_found")

            local = "http://" + authority(port)
            self.check_json(request(port, HEALTH, headers={"Origin": local}), 200)
            for host in ("localhost", "127.0.0.1", "127.0.0.1:1", f"{authority(port)},bad", "[::1]", ""):
                self.error(request(port, HEALTH, headers={"Host": host}), 400, "invalid_authority")
            for origin in ("https://example.invalid", "null", "", local + "/", local + " https://foreign.invalid"):
                self.error(request(port, HEALTH, headers={"Origin": origin}), 400, "invalid_authority")
            prefix = head(port)
            for origins in ((local, "https://foreign.invalid"), ("https://foreign.invalid", local), (local, local)):
                wire = f"Origin: {origins[0]}\r\noRiGiN: {origins[1]}\r\n\r\n".encode()
                self.error(raw(port, prefix + wire), 400, "invalid_authority")
            self.assertEqual(raw(port, prefix + b"hOsT: foreign.invalid\r\n\r\n")[0], 400)
            self.assertEqual(raw(port, b"GET / HTTP/1.1\r\n\r\n")[0], 400)
            self.error(raw(port, b"GET / HTTP/1.0\r\n\r\n"), 400, "invalid_authority")

    def test_request_bounds_and_recovery(self):
        with server() as port:
            self.error(request(port, "/" + "x" * 511), 404, "not_found")
            self.error(request(port, "/" + "x" * 512), 414, "target_too_long")
            prefix = head(port)
            fill = b"X: " + b"x" * (4096 - len(prefix) - 7)
            self.assertEqual(raw(port, prefix + fill + b"\r\n\r\n")[0], 200)
            self.assertEqual(raw(port, prefix + fill + b"x\r\n\r\n")[0], 431)
            self.assertEqual(raw(port, prefix + b"X: y\r\n" * 63 + b"\r\n")[0], 200)
            self.assertEqual(raw(port, prefix + b"X: y\r\n" * 64 + b"\r\n")[0], 431)
            self.assertEqual(raw(port, prefix + b"Content-Length: 1\r\n\r\n")[0], 413)
            self.assertEqual(raw(port, prefix + b"Transfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n")[0], 413)
            for extra in (b"Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
                          b"Content-Length: 0\r\nContent-Length: 0\r\n\r\n",
                          b"Expect: 100-continue\r\n\r\n"):
                self.error(raw(port, prefix + extra), 400, "unexpected_body")
            for malformed in (b"NOT HTTP\r\n\r\n", prefix + b"Bad Header: x\r\n\r\n",
                              prefix + b"X: a\x00b\r\n\r\n", prefix + b"Content-Length: a\r\n\r\n"):
                self.assertEqual(raw(port, malformed)[0], 400)
            with connect(port) as incomplete:
                incomplete.sendall(prefix)
            self.check_json(request(port, HEALTH), 200)

    def test_concurrent_connections_and_shutdown(self):
        with server(stop_signal=signal.SIGINT) as port:
            with ThreadPoolExecutor(8) as pool:
                for result in pool.map(lambda _: request(port, HEALTH), range(32)):
                    self.assertEqual(self.check_json(result, 200)["status"], "ok")
            with ExitStack() as stack:
                clients = [stack.enter_context(connect(port)) for _ in range(16)]
                for client in clients:
                    client.sendall(b"GET /api/v1/health HTTP/1.1\r\n")
                extra = stack.enter_context(connect(port))
                start = time.monotonic()
                self.assertEqual(extra.recv(1), b"")
                self.assertLess(time.monotonic() - start, 2)
                for client in (clients[0], clients[-1]):
                    self.assertEqual(client.recv(1), b"")
            self.check_json(request(port, HEALTH), 200)
        # A different invocation can shut down with idle/incomplete sockets active.
        with ExitStack() as stack:
            # LIFO: run server's shutdown checks before closing the client.
            clients = ExitStack()
            stack.enter_context(clients)
            port = stack.enter_context(server(stop_signal=signal.SIGTERM))
            pending = clients.enter_context(connect(port))
            pending.sendall(head(port))

    def test_sanitized_failure(self):
        with server("market-server-fault-test") as port:
            response = request(port, query())
            self.error(response, 500, "internal_error")
            self.assertEqual(json.loads(response[2]), {"error": {"code": "internal_error", "message": "Internal service error."}})
            self.check_json(request(port, HEALTH), 200)


if __name__ == "__main__":
    unittest.main(verbosity=2)