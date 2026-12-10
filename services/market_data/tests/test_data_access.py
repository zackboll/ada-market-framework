# SPDX-License-Identifier: Apache-2.0
"""Drive the installed-shape Ada listener, client, worker and loopback TLS adapter."""

import contextlib
import json
import os
from pathlib import Path
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from urllib.parse import parse_qs, urlsplit

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "providers/alpaca/tests"))
from https_fixture import certificates, response, server  # noqa: E402

BIN = ROOT / "build/bin"
CLIENT = BIN / "market-data-request"
SERVICE = BIN / "market-data-service"
LOOPBACK = BIN / "market-data-service-tls-test"
KEY = "invented.data-access.key"
SECRET = "invented.data-access.secret"
REQUEST = {"v": 1, "op": "collect", "symbols": ["SYNTHA", "SYNTHB"],
           "start": "2024-01-02", "end": "2024-01-02", "asof": "2024-12-31"}
ARGS = ("collect", "--symbols", "SYNTHA,SYNTHB", "--start", "2024-01-02",
        "--end", "2024-01-02", "--asof", "2024-12-31")
PAGE = (b'{"bars":{"SYNTHA":[{"t":"2024-01-02T05:00:00Z","o":101.12345678,'
        b'"h":102.12345678,"l":100.00000001,"c":101.23456789,"v":12000,"n":2,'
        b'"vw":101.1}]},"next_page_token":null}')


def wait_for(check, seconds=4):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        value = check()
        if value:
            return value
        time.sleep(0.02)
    raise AssertionError("timed out waiting for fixture")


def frame(data):
    return struct.pack(">I", len(data)) + data


def request(sock, data):
    sock.sendall(frame(json.dumps(data).encode()))
    sock.shutdown(socket.SHUT_WR)


def receive(sock):
    with sock.makefile("rb") as reader:
        size, = struct.unpack(">I", reader.read(4))
        assert 0 < size <= 1_048_576
        body = reader.read(size)
        assert len(body) == size
        try:
            assert not reader.read(1)
        except ConnectionResetError:
            # If the request exceeded the frame bound, unread bytes can make
            # Linux reset the socket after delivering the complete rejection.
            pass
    return json.loads(body)


class Fixture:
    def __init__(self, root, tls, **policy):
        self.root = root
        self.socket = root / "request.sock"
        self.config = root / "policy.json"
        self.state = root / "state"
        self.credentials = root / "credentials"
        self.state.mkdir(mode=0o700)
        self.credentials.mkdir(mode=0o700)
        self.rotate(KEY, SECRET)
        self.policy = {"v": 1, "socket": str(self.socket), "state": str(self.state), **policy}
        self.env = {"PATH": os.defpath, "LC_ALL": "C", "CREDENTIALS_DIRECTORY": str(self.credentials),
                    "TEST_TLS_PORT": str(tls.port), "TEST_TLS_CA": str(tls.certificate_dir / "ca.pem")}
        self.tls = tls

    def rotate(self, key, secret):
        for name, value in (("alpaca-key", key), ("alpaca-secret", secret)):
            path = self.credentials / name
            temp = path.with_suffix(".new")
            temp.write_text(value)
            temp.chmod(0o400)
            temp.replace(path)

    def start(self, executable=LOOPBACK):
        self.config.write_text(json.dumps(self.policy))
        return subprocess.Popen([executable, "--config", self.config], env=self.env,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    @contextlib.contextmanager
    def running(self, executable=LOOPBACK):
        with self.start(executable) as process:
            try:
                def ready():
                    assert process.poll() is None, process.stderr.read()
                    return self.socket.exists()
                wait_for(ready)
                yield process
            finally:
                if process.poll() is None:
                    process.terminate()
                stdout, stderr = process.communicate(timeout=7)
                assert process.returncode == 0, (stdout, stderr)
                assert not self.socket.exists()
                for value in (KEY, SECRET, str(self.root), "synthetic-token"):
                    assert value.encode() not in stdout + stderr

    def connect(self):
        sock = socket.socket(socket.AF_UNIX)
        sock.settimeout(5)
        sock.connect(str(self.socket))
        return sock

    def raw(self, value):
        with self.connect() as sock:
            request(sock, value)
            return receive(sock)

    def cli(self, *args, status=0):
        result = subprocess.run([CLIENT, "--socket", self.socket, *args], timeout=10, capture_output=True,
                                env={"PATH": os.defpath, "LC_ALL": "C"})
        assert result.returncode == status, result
        for value in (KEY, SECRET, str(self.root), "synthetic-token"):
            assert value.encode() not in result.stdout + result.stderr
        return json.loads(result.stdout)

    def runs(self):
        return list((self.state / "archives").glob("run-*"))

    def route(self, body, token=None):
        suffix = "" if token is None else "&page_token=" + token
        target = ("/v2/stocks/bars?symbols=SYNTHA%2CSYNTHB&timeframe=1Day&start=2024-01-02T00%3A00%3A00Z"
                  "&end=2024-01-02T23%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-12-31"
                  f"&currency=USD&sort=asc&limit={self.policy.get('max_bars', 3000)}{suffix}")
        self.tls.routes[target.encode()] = body


class DataAccess(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.certdir = tempfile.TemporaryDirectory(prefix="mdtls-", dir="/tmp")
        cls.addClassCleanup(cls.certdir.cleanup)
        certificates(Path(cls.certdir.name))

    @contextlib.contextmanager
    def fixture(self, **policy):
        with tempfile.TemporaryDirectory(prefix="mda-", dir="/tmp") as scratch:
            with server(Path(self.certdir.name)) as tls:
                tls.certificate_dir = Path(self.certdir.name)
                yield Fixture(Path(scratch), tls, **policy)

    def test_production_binary_protocol_and_credentials(self):
        with self.fixture() as fx:
            with fx.running(SERVICE):
                self.assertFalse(fx.cli("status")["export_enabled"])
                self.assertEqual(fx.cli("export", "abc123", status=1)["category"], "export_disabled")
                for item in (dict(REQUEST, url="https://example.invalid/v2/orders"), dict(REQUEST, op="trade"),
                             dict(REQUEST, symbols=["BAD&KEY"]), dict(REQUEST, symbols=["SYNTHA"] * 2),
                             dict(REQUEST, symbols=["A" * 33]), dict(REQUEST, symbols=["A"] * 11),
                             dict(REQUEST, end="2024-02-30"), dict(REQUEST, start="2025-01-01"),
                             dict(REQUEST, end="2025-01-02"), dict(REQUEST, asof="1900-01-01"),
                             dict(REQUEST, headers={}), dict(REQUEST, output="/tmp"), dict(REQUEST, v=2)):
                    self.assertEqual(fx.raw(item)["category"], "invalid_request", item)
                for data in (b"{", b'{"v":1,"op":"status","op":"status"}',
                             b'{"v":1,"op":"status","\\u006f\\u0070":"status"}', b"[1]", b" " * 2049):
                    with fx.connect() as sock:
                        sock.sendall(frame(data))
                        sock.shutdown(socket.SHUT_WR)
                        self.assertEqual(receive(sock)["category"], "invalid_request")
                with fx.connect() as sock:
                    sock.sendall(frame(b'{"v":1,"op":"status"}') + b"extra")
                    sock.shutdown(socket.SHUT_WR)
                    self.assertEqual(receive(sock)["category"], "invalid_request")
                self.assertFalse(fx.tls.requests)
            for invalid in ("", "no\nnewlines", "x" * 256, None):
                path = fx.credentials / "alpaca-secret"
                path.chmod(0o600)
                if invalid is None:
                    path.unlink()
                else:
                    path.write_text(invalid)
                with fx.start(SERVICE) as process:
                    out, err = process.communicate(timeout=5)
                    self.assertEqual(process.returncode, 1)
                    self.assertFalse(fx.socket.exists())
                    self.assertNotIn(SECRET.encode(), out + err)
                    self.assertNotIn(str(fx.root).encode(), out + err)

    def test_deadline_disconnect_and_busy(self):
        with self.fixture() as fx:
            def slow(peer):
                time.sleep(1.7)
                peer.sendall(response(PAGE))
            fx.route(slow)
            with fx.running():
                start = time.monotonic()
                with fx.connect() as sock:
                    sock.sendall(b"\x00\x00")
                    time.sleep(0.65)
                    sock.sendall(b"\x00")
                    self.assertEqual(receive(sock)["category"], "request_timeout")
                self.assertLess(time.monotonic() - start, 1.6)
                with fx.connect() as sock:
                    sock.sendall(b"\x00")
                with fx.connect() as owner:
                    request(owner, REQUEST)
                    wait_for(lambda: fx.tls.requests)
                    self.assertTrue(fx.cli("status")["busy"])
                    self.assertEqual(fx.cli(*ARGS, status=1)["category"], "busy")
                    self.assertTrue(receive(owner)["ok"])
                with fx.connect() as abandoned:
                    request(abandoned, REQUEST)
                wait_for(lambda: len(fx.runs()) == 2)
                self.assertFalse(fx.cli("status")["busy"])

    def test_success_export_and_rotation(self):
        with self.fixture(export=True) as fx:
            fx.route(response(PAGE))
            with fx.running():
                summary = fx.cli(*ARGS)
                self.assertEqual([summary[k] for k in ("requested_symbols", "received_symbols", "missing_symbols",
                                                       "observations", "http_attempts")], [2, 1, 1, 1, 1])
                run = summary["run_id"]
                self.assertRegex(run, r"^[A-Za-z0-9]{6}$")
                self.assertEqual(fx.cli("export", "abc123", status=1)["category"], "run_unavailable")
                self.assertEqual(fx.raw({"v": 1, "op": "export", "run_id": "../xyz"})["category"], "invalid_request")
                export = fx.cli("export", run)
                self.assertEqual(export["asof"], "2024-12-31")
                self.assertEqual(export["observations"], 1)
                self.assertEqual(export["csv"], (fx.runs()[0] / "bars.csv").read_text())
                self.assertIn("101.12345678,102.12345678,100.00000001,101.23456789,12000", export["csv"])
                self.assertNotIn("manifest", export)
            fx.rotate(KEY + ".rotated", SECRET + ".rotated")
            with fx.running():
                self.assertEqual(fx.cli("export", run), dict(export, request_id=1))
                self.assertNotEqual(fx.cli(*ARGS)["run_id"], run)
                manifest = fx.state / "archives" / ("run-" + run) / "manifest.json"
                manifest.write_text("{}")
                self.assertEqual(fx.cli("export", run, status=1)["category"], "run_unavailable")
            self.assertEqual(len(fx.runs()), 2)
            for index, raw in enumerate(fx.tls.requests):
                line = raw.split(b"\r\n", 1)[0].decode()
                method, url, version = line.split()
                self.assertEqual((method, urlsplit(url).path, version), ("GET", "/v2/stocks/bars", "HTTP/1.1"))
                self.assertEqual(parse_qs(urlsplit(url).query)["feed"], ["sip"])
                suffix = "" if index == 0 else ".rotated"
                self.assertIn(f"APCA-API-KEY-ID: {KEY}{suffix}\r\n".encode(), raw)
                self.assertIn(f"APCA-API-SECRET-KEY: {SECRET}{suffix}\r\n".encode(), raw)

    def test_pagination_retry_and_byte_limits(self):
        continuation = PAGE.replace(b'"next_page_token":null', b'"next_page_token":"synthetic-token"')
        second = PAGE.replace(b"SYNTHA", b"SYNTHB")
        with self.fixture(max_attempts=3) as fx:
            fx.route(response(continuation))
            def retry(peer):
                peer.sendall(response(status=b"503 Unavailable") if len(fx.tls.requests) == 2 else response(second))
            fx.route(retry, "synthetic-token")
            with fx.running():
                result = fx.cli(*ARGS)
                self.assertEqual((result["http_attempts"], result["observations"]), (3, 2))
        with self.fixture(max_attempts=2) as fx:
            fx.route(response(continuation))
            fx.route(response(status=b"503 Unavailable"), "synthetic-token")
            with fx.running():
                result = fx.cli(*ARGS, status=1)
                self.assertEqual((result["category"], result["http_attempts"]), ("work_limit", 2))
                self.assertFalse(fx.runs())
        with self.fixture(max_page_bytes=100) as fx:
            fx.route(response(PAGE))
            with fx.running():
                self.assertEqual(fx.cli(*ARGS, status=1)["http_attempts"], 1)
                self.assertFalse(fx.runs())

    def test_global_rate_after_restart_and_archive_budget(self):
        with self.fixture(attempts_per_minute=2) as fx:
            fx.route(response(PAGE))
            with fx.running():
                fx.cli(*ARGS)
                fx.cli(*ARGS)
                self.assertEqual(fx.cli(*ARGS, status=1)["category"], "rate_limited")
            with fx.running():
                self.assertEqual(fx.cli(*ARGS, status=1)["category"], "rate_limited")
                self.assertEqual(len(fx.tls.requests), 2)
                self.assertEqual(len(fx.runs()), 2)
        with self.fixture(archive_bytes=12 * 1024 * 1024) as fx:
            fx.route(response(PAGE))
            with fx.running():
                fx.cli(*ARGS)
                fx.policy["archive_bytes"] = 200_000
            with fx.running():
                self.assertEqual(fx.cli(*ARGS, status=1)["category"], "archive_capacity")
                self.assertEqual(len(fx.runs()), 1)

    def test_worker_lifecycle(self):
        with self.fixture(collection_seconds=2, attempts_per_minute=3) as fx:
            fx.route(response(PAGE))
            with fx.running() as process:
                fx.cli(*ARGS)
                fx.route(lambda peer: time.sleep(3))
                with fx.connect() as sock:
                    request(sock, REQUEST)
                    wait_for(lambda: len(fx.tls.requests) == 2)
                    child_file = Path(f"/proc/{process.pid}/task/{process.pid}/children")
                    child = int(wait_for(lambda: child_file.read_text().strip()))
                    os.kill(child, signal.SIGKILL)
                    self.assertEqual(receive(sock)["category"], "worker_failed")
                    self.assertFalse(Path(f"/proc/{child}").exists())
                with fx.connect() as sock:
                    request(sock, REQUEST)
                    self.assertEqual(receive(sock)["category"], "deadline")
                self.assertEqual(len(fx.runs()), 1)
            with fx.running():
                self.assertEqual(fx.cli(*ARGS, status=1)["category"], "rate_limited")
        with self.fixture() as fx:
            fx.route(lambda peer: time.sleep(2))
            with fx.running() as process:
                with fx.connect() as sock:
                    request(sock, REQUEST)
                    wait_for(lambda: fx.tls.requests)
                    process.terminate()
                    process.wait(timeout=5)
            self.assertFalse(fx.runs())
            self.assertFalse((fx.state / "archives/.work").exists())

    def test_dependency_and_listener_collision(self):
        self.assertNotRegex(subprocess.check_output(["ldd", CLIENT], text=True), r"lib(curl|ssl|sqlite)")
        self.assertNotRegex(subprocess.check_output(["nm", CLIENT], text=True), r"alpaca__|curl_easy")
        for executable in (CLIENT, SERVICE, LOOPBACK):
            dynamic = subprocess.check_output(["readelf", "-d", executable], text=True)
            paths = [line.split("[")[-1].split("]")[0] for line in dynamic.splitlines()
                     if "RPATH" in line or "RUNPATH" in line]
            self.assertEqual(paths, ["/usr/lib"], executable)
        with self.fixture() as fx:
            denied = subprocess.run([CLIENT, "--socket", fx.socket, "status"], capture_output=True, timeout=5)
            self.assertEqual((denied.returncode, denied.stdout, denied.stderr),
                             (3, b"", b"market-data-request: service unavailable\n"))
            with fx.running():
                with fx.start() as collision:
                    collision.communicate(timeout=5)
                    self.assertEqual(collision.returncode, 1)
                self.assertTrue(fx.cli("status")["ok"])


if __name__ == "__main__":
    unittest.main(verbosity=2)