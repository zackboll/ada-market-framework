# SPDX-License-Identifier: Apache-2.0
"""Provisioned pairs against the unmodified Ada service, on loopback.

The response and the sealer are doubles, and this harness plays systemd: it
unseals a generation into a scratch CREDENTIALS_DIRECTORY before each start.
Needs the executables of `make build-data-access`.
"""

import contextlib
from pathlib import Path
import string
import sys
import tempfile
import unittest
from unittest import mock

from provisioning import NAMES, VALUE, ProvisioningError, Store, provision
from synthetic import ROOT, MemorySealer, leaked, main, marker, response

sys.path.insert(0, str(ROOT / "services/market_data/tests"))
import test_data_access as service  # noqa: E402


class Service(unittest.TestCase):
    @contextlib.contextmanager
    def fixture(self, **policy):
        with tempfile.TemporaryDirectory(prefix="secrets-001-") as scratch:
            certificates, root = Path(scratch, "tls"), Path(scratch, "service")
            certificates.mkdir()
            root.mkdir()
            service.certificates(certificates)
            with service.server(certificates) as tls:
                tls.certificate_dir = certificates
                yield service.Fixture(root, tls, **policy), Store(scratch, MemorySealer())

    @contextlib.contextmanager
    def started(self, fx, store, version):
        """Starts the service with the live generation and waits for its socket."""
        store.verify(store.live)
        values = [store.sealer.unseal(n, (store.live / (n + ".cred")).read_bytes()) for n in NAMES]
        self.assertTrue(values == [marker(n, version) for n in NAMES])
        fx.rotate(*values)
        # The fixture searches all output of the service and client for these two.
        with mock.patch.multiple(service, KEY=values[0], SECRET=values[1]), fx.running():
            self.assertFalse(leaked(repr(fx.env)))
            self.assertEqual(fx.cli("status")["disposition"], "ready")
            yield

    def sent(self, fx, version):
        """Requires both headers of the last request to be from this version."""
        for header, name in zip(("APCA-API-KEY-ID", "APCA-API-SECRET-KEY"), NAMES):
            self.assertTrue(f"{header}: {marker(name, version)}\r\n".encode() in fx.tls.requests[-1])

    def test_rotation_outage_and_rollback_keep_service_state(self):
        def publish(version):
            provision(lambda path, wanted: response(wanted), version, store)

        def unreachable(path, version):
            raise ConnectionRefusedError
        with self.fixture(attempts_per_minute=3) as (fx, store):
            fx.route(service.response(service.PAGE))
            publish(1)
            with self.started(fx, store, 1):
                fx.cli(*service.ARGS)
                self.sent(fx, 1)
            self.assertRaises(ProvisioningError, provision, unreachable, 2, store)
            with self.started(fx, store, 1):  # Restarts from the local copy.
                pass
            publish(2)
            with self.started(fx, store, 2):
                fx.cli(*service.ARGS)
                self.sent(fx, 2)
            store.rollback()
            with self.started(fx, store, 1):
                fx.cli(*service.ARGS)
                self.sent(fx, 1)
                # The ledger counts attempts made before both changes.
                self.assertEqual(fx.cli(*service.ARGS, status=1)["category"], "rate_limited")
            self.assertEqual((len(fx.runs()), len(fx.tls.requests)), (3, 3))
            self.assertFalse(any(leaked(path.read_bytes()) for path in fx.state.rglob("*") if path.is_file()))

    def test_value_contract_matches_the_service(self):
        alphabet = string.ascii_letters + string.digits + "-._~"
        samples = ["", "x", "x" * 255, "x" * 256, alphabet, "x\n", "\ufeffx"]
        samples += ["x" + c for c in "\0\t\r !\"#$%&'()*+,/:;<=>?@[\\]^`{|}\x7f\u00e9"]
        with self.fixture() as (fx, _):
            for sample in samples:
                for index in range(2):
                    values = ["good", "good"]
                    values[index] = sample
                    fx.rotate(*values)
                    accepted = VALUE.fullmatch(sample) is not None
                    with self.subTest(sample=ascii(sample), name=NAMES[index]):
                        if accepted:
                            with fx.running(service.SERVICE):
                                self.assertEqual(fx.cli("status")["disposition"], "ready")
                        else:
                            with fx.start(service.SERVICE) as process:
                                process.communicate(timeout=5)
                                self.assertEqual(process.returncode, 1)
                                self.assertFalse(fx.socket.exists())
            self.assertFalse(fx.tls.requests)


if __name__ == "__main__":
    main("ACTUAL Ada service on loopback (mock vault, mock sealer)")
