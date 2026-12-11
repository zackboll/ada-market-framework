# SPDX-License-Identifier: Apache-2.0
"""Run only as root in a disposable, network-isolated Debian 13 systemd guest.

The caller copies only synthetic fixtures and the four binaries into the guest.
This test creates accounts, installs a synthetic unit, and discards all state
with the guest. It refuses to run on bare metal or without opt-in.
"""

import json
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
import tempfile
import time

from test_data_access import ARGS, BIN, KEY, PAGE, SECRET, certificates, response, server, wait_for


def cmd(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=True, timeout=15, **kwargs).stdout


def as_user(user, *args, allowed=True):
    result = subprocess.run(["setpriv", "--reuid", user, "--regid", user, "--init-groups", *args],
                            text=True, capture_output=True, timeout=10, cwd="/",
                            env={"PATH": os.defpath, "LC_ALL": "C"})
    if allowed:
        assert result.returncode == 0, result
    else:
        assert result.returncode != 0, result
    return result.stdout, result.stderr


def secure_mode(path, value):
    assert stat.S_IMODE(Path(path).stat().st_mode) == value, path


if __name__ == "__main__":
    assert os.environ.get("DISPOSABLE_MARKETDATA_GUEST") == "yes" and os.getuid() == 0
    cmd("systemd-detect-virt")
    assert set(os.listdir("/sys/class/net")) == {"lo"}
    assert Path("/proc/1/comm").read_text().strip() == "systemd"

    cmd("groupadd", "marketdata-clients")
    for user in ("marketdata", "mddev", "mdoutside"):
        cmd("useradd", "-U", "-M", "-s", "/usr/sbin/nologin", user)
    cmd("usermod", "-aG", "marketdata-clients", "mddev")
    dev_file = Path("/home/mddev/invented")
    dev_file.parent.mkdir(mode=0o755)
    dev_file.write_text("public to DAC, inaccessible inside the service sandbox")
    dev_file.chmod(0o644)

    service = Path("/usr/local/libexec/market-data-service")
    client = Path("/usr/local/bin/market-data-request")
    storage = Path("/usr/local/bin/market-storage")
    fixture = Path("/usr/local/libexec/market-data-service-tls-test")
    config = Path("/etc/marketdata/policy.json")
    config.parent.mkdir(mode=0o755)
    config.write_text('{"v":1}')
    unit = Path("/etc/systemd/system/marketdata.service")
    root = Path(__file__).resolve().parents[3]
    cmd("install", "-o", "root", "-g", "root", "-m", "0755", BIN / service.name, service)
    cmd("install", "-o", "root", "-g", "root", "-m", "0755", BIN / fixture.name, fixture)
    cmd("install", "-o", "root", "-g", "root", "-m", "0755", BIN / client.name, client)
    cmd("install", "-o", "root", "-g", "root", "-m", "0755", BIN / storage.name, storage)
    cmd("install", "-m", "0644", root / "deploy/systemd/marketdata.service", unit)
    cmd("systemd-analyze", "verify", unit)
    credentials = config.parent / "credentials"
    credentials.mkdir(mode=0o700)

    def provision(encrypted, suffix=""):
        for name, secret in (("alpaca-key", KEY), ("alpaca-secret", SECRET)):
            if encrypted:
                target = credentials / (name + ".cred")
                target.unlink(missing_ok=True)
                cmd("systemd-creds", "encrypt", "--with-key=host", "--name=" + name, "-", target,
                    input=secret + suffix)
            else:
                target = credentials / name
                target.write_text(secret + suffix)
            target.chmod(0o600)

    override = unit.parent / "marketdata.service.d"
    override.mkdir(mode=0o755)
    provision(True)
    cmd("systemctl", "daemon-reload")
    cmd("systemctl", "start", "marketdata.service")
    sock = Path("/run/marketdata/request.sock")
    wait_for(sock.exists)
    ready = json.loads(as_user("mddev", client, "status")[0])
    assert ready["ok"] and not ready["export_enabled"]
    cmd("systemctl", "stop", "marketdata.service")
    assert not sock.exists()
    print("Production composition: real LoadCredentialEncrypted startup and authorized status passed")

    with tempfile.TemporaryDirectory(dir="/opt", prefix="mda-tls-") as directory:
        directory = Path(directory)
        certificates(directory)
        directory.chmod(0o755)
        (directory / "ca.pem").chmod(0o644)
        # Do not make the disposable TLS server key accessible to the service.
        (directory / "ca.key").chmod(0o600)
        (directory / "leaf.key").chmod(0o600)
        target = (b"/v2/stocks/bars?symbols=SYNTHA%2CSYNTHB&timeframe=1Day&start=2024-01-02T00%3A00%3A00Z"
                  b"&end=2024-01-02T23%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-12-31"
                  b"&currency=USD&sort=asc&limit=3000")
        with server(directory, routes={target: response(PAGE)}) as tls:
            plain = ("LoadCredentialEncrypted=\n"
                     f"LoadCredential=alpaca-key:{credentials}/alpaca-key\n"
                     f"LoadCredential=alpaca-secret:{credentials}/alpaca-secret\n")
            provision(False, ".rotated")
            (override / "synthetic.conf").write_text(
                f"[Service]\nExecStart=\nExecStart={fixture}\n{plain}"
                f"Environment=TEST_TLS_PORT={tls.port} TEST_TLS_CA={directory}/ca.pem\n"
                # Service home is world-readable outside the namespace, so
                # this condition independently exercises ProtectHome.
                f"ExecStartPre=/usr/bin/test ! -r {dev_file}\n")
            cmd("systemctl", "daemon-reload")
            cmd("systemctl", "start", "marketdata.service")
            try:
                wait_for(sock.exists)
                pid = int(cmd("systemctl", "show", "-p", "MainPID", "--value", "marketdata.service"))
                secure_mode(sock, 0o660)
                secure_mode(sock.parent, 0o750)
                secure_mode("/var/lib/marketdata", 0o700)
                denied = as_user("mdoutside", client, "status", allowed=False)
                assert denied == ("", "market-data-request: service unavailable\n"), denied
                for path in (credentials / "alpaca-key", credentials / "alpaca-key.cred",
                             Path(f"/proc/{pid}/environ")):
                    out, err = as_user("mddev", "/usr/bin/cat", path, allowed=False)
                    assert not out and ("Permission denied" in err or "not permitted" in err), err
                # The credential mount can be invisible outside the unit's
                # namespace. Even within it DAC must deny the nonservice UID.
                copied_key = "/run/credentials/marketdata.service/alpaca-key"
                cmd("nsenter", "-t", str(pid), "-m", "--", "/usr/bin/test", "-f", copied_key)
                cmd("nsenter", "-t", str(pid), "-m", "--", "setpriv", "--reuid", "mddev",
                    "--regid", "mddev", "--init-groups", "/usr/bin/test", "!", "-r", copied_key)
                for path in (service, fixture, client, storage, config, unit, override / "synthetic.conf"):
                    assert path.stat().st_uid == 0
                    as_user("mddev", "/bin/sh", "-c", 'printf x >> "$1"', "sh", path, allowed=False)
                for property, want in (("NoNewPrivileges", "yes"), ("ProtectHome", "yes"),
                                       ("ProtectSystem", "strict"), ("MemoryMax", "268435456"), ("TasksMax", "32")):
                    assert cmd("systemctl", "show", "-p", property, "--value", "marketdata.service").strip() == want
                assert Path(dev_file).is_file()
                result = json.loads(as_user("mddev", client, *ARGS)[0])
                assert result["observations"] == 1 and result["http_attempts"] == 1
                db_dir = dev_file.parent / "private"
                cmd("install", "-d", "-o", "mddev", "-g", "mddev", "-m", "0700", db_dir)
                db = db_dir / "history.sqlite3"
                assert as_user("mddev", storage, "init", "--db", db)[0].strip() == "schema_version=1"
                import_args = (storage, "import-export", "--db", db, "--run-id", result["run_id"])
                assert as_user("mddev", *import_args, allowed=False) == ("", "market-storage: export_disabled\n")
                path = Path("/var/lib/marketdata/archives/run-" + result["run_id"])
                secure_mode(path, 0o700)
                secure_mode(path / "manifest.json", 0o600)
                as_user("mddev", "/usr/bin/cat", path / "bars.csv", allowed=False)
                assert b"APCA-API-KEY-ID: " + (KEY + ".rotated").encode() + b"\r\n" in tls.requests[0]
                assert b"APCA-API-SECRET-KEY: " + (SECRET + ".rotated").encode() + b"\r\n" in tls.requests[0]
                logs = cmd("journalctl", "-u", "marketdata.service", "--no-pager")
                for secret in (KEY, SECRET, "101.12345678"):
                    assert secret not in logs and secret not in json.dumps(result)
            finally:
                cmd("systemctl", "stop", "marketdata.service")
            assert not sock.exists() and path.is_dir()
            # Explicit authorization only in this isolated, synthetic guest.
            config.write_text('{"v":1,"export":true}')
            for expected in ("imported bars=1 new_bars=1", "already_imported bars=1 new_bars=0"):
                cmd("systemctl", "start", "marketdata.service")
                try:
                    wait_for(sock.exists)
                    assert as_user("mddev", *import_args) == (f"disposition={expected}\n", "")
                    as_user("mdoutside", *import_args, allowed=False)
                finally:
                    cmd("systemctl", "stop", "marketdata.service")
            assert len(tls.requests) == tls.accepted == 1
            with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True) as sql:
                assert sql.execute("SELECT open, high, low, close, volume FROM bars").fetchall() == [
                    (10112345678, 10212345678, 10000000001, 10123456789, 1200000000000)]
                assert sql.execute("SELECT count(*) FROM dataset_bars").fetchone() == (1,)
    print("Debian 13 systemd/DAC: role separation, private credentials/environment/state, immutable install,")
    print("ProtectHome enforcement, plaintext rotation, real loopback TLS collection, and cleanup passed")
    print("Owner-only import, exact integers, restart idempotency, and no export HTTP request passed")