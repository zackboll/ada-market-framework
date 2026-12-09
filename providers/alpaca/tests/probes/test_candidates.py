# SPDX-License-Identifier: Apache-2.0
"""Black-box qualification of the separately built Alire probes."""

import argparse
from pathlib import Path
import socket
import subprocess
import tempfile
import time

from https_fixture import BODY, DNS, KEY, SECRET, certificates, clean_env, header_block, response, server


def run(executable, *args, **env):
    start = time.monotonic()
    proc = subprocess.run([executable, *args], env=clean_env() | env, capture_output=True,
                          timeout=6, check=True)
    assert all(marker not in proc.stdout + proc.stderr for marker in (KEY, SECRET)), "credential disclosure"
    return proc.stdout, time.monotonic() - start


def sparrow(executable, directory, resolver):
    hints = b"Retry-After: 2\r\nX-RateLimit-Reset: 1700000000\r\n"
    chunked = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
    eof = b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n"
    routes = {
        b"/valid": response(BODY), b"/sized-over": response(BODY + b"!"),
        b"/chunks": chunked + b"2\r\na\x00\r\n2\r\nbc\r\n0\r\n\r\n",
        b"/chunks-over": chunked + b"5\r\na\x00bc!\r\n0\r\n\r\n",
        b"/eof": eof + BODY, b"/eof-over": eof + BODY + b"!",
        b"/malformed": chunked + b"no\r\n", b"/partial": response(BODY)[:-1],
        b"/oversized-head": header_block(65_537),
        b"/interim": header_block(40_000, interim=True) * 2 + response(BODY),
        b"/single": response(status=b"429 Too Many Requests", extra=hints),
        b"/duplicate": response(status=b"429 Too Many Requests", extra=hints +
                                b"retry-after: 5\r\nx-ratelimit-reset: 1800000000\r\n"),
        b"/interrupted": response(BODY, status=b"429 Too Many Requests", extra=hints)[:-1],
        b"/redirect": response(status=b"302 Found", extra=b"Location: /valid\r\n"),
    }
    error = b"request_error\n"
    with server(directory, routes=routes) as wire, server(directory) as proxy:
        def get(path, trust=True, host="localhost", timeout="300", port=wire.port, **env):
            return run(executable, f"https://{host}:{port}/{path}",
                       str(directory / "ca.pem") if trust else "-", timeout, "4", **env)

        for path in ("valid", "chunks", "eof", "interim"):
            assert get(path)[0] == b"status= 200\nretry=\nreset=\nbody=" + BODY + b"\n", path
        for path in ("sized-over", "chunks-over", "eof-over", "partial", "malformed", "oversized-head",
                     "interrupted"):
            assert get(path)[0] == error, path
        assert get("single")[0] == get("duplicate")[0] == (
            b"status= 429\nretry=2\nreset=1700000000\nbody=\n")
        before = len(wire.requests)
        assert get("redirect")[0].startswith(b"status= 302\n") and len(wire.requests) == before + 1
        assert get("valid", HTTPS_PROXY=f"http://127.0.0.1:{proxy.port}")[0].endswith(BODY + b"\n")
        assert proxy.accepted == 0
        assert get("valid", trust=False)[0] == error
        for cert in ("wrong", "expired"):
            with server(directory, certificate=cert) as bad:
                assert get("valid", port=bad.port)[0] == error and not bad.requests
        with socket.socket() as refused:
            refused.bind(("127.0.0.1", 0))
            assert get("valid", port=refused.getsockname()[1])[0] == error
        assert b"APCA-API-KEY-ID: " + KEY + b"\r\n" in wire.requests[0]
        assert b"APCA-API-SECRET-KEY: " + SECRET + b"\r\n" in wire.requests[0]
        keylog = directory / "keys.log"
        assert get("valid", SSLKEYLOGFILE=str(keylog))[0].endswith(BODY + b"\n") and not keylog.exists()
        out, elapsed = get("valid", host=DNS, LD_PRELOAD=resolver)
        assert out == error and elapsed >= 0.9, elapsed
        assert get("valid", host="probe-nxdomain.invalid", LD_PRELOAD=resolver)[0] == error
        print(f"Sparrow: blocking resolver took {elapsed:.3f}s for 300ms; framing, TLS and API checks passed")


def utilada(executable, directory):
    def slow(peer):
        time.sleep(0.75)
        peer.sendall(response(BODY))

    with server(directory) as untrusted:
        assert b"connection_error" in run(executable, f"https://localhost:{untrusted.port}/", "0.1")[0]
    # The high-level API does not accept a per-client trust file. Use plain
    # loopback for HTTP-layer checks without modifying the system trust store.
    with server(directory, certificate="plain",
                routes={b"/slow": slow, b"/large": response(b"x" * 131_072)}) as wire:
        def get(path):
            return run(executable, f"http://127.0.0.1:{wire.port}/{path}", "0.1")

        out, elapsed = get("slow")
        assert b"status= 200\nbytes= 4" in out and elapsed >= 0.65, elapsed
        assert b"bytes= 131072" in get("large")[0]
        print(f"UtilAda: 100ms requested timeout took {elapsed:.3f}s and returned HTTP 200; unbounded body accepted")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("candidate", choices=("sparrow", "utilada"))
    parser.add_argument("program", type=lambda value: str(Path(value).resolve()))
    parser.add_argument("--resolver", type=lambda value: str(Path(value).resolve()))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="https-candidate-") as work:
        directory = Path(work)
        certificates(directory)
        if args.candidate == "sparrow":
            if not args.resolver:
                parser.error("Sparrow probe requires --resolver")
            sparrow(args.program, directory, args.resolver)
        else:
            utilada(args.program, directory)