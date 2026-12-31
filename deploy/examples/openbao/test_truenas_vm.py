# SPDX-License-Identifier: Apache-2.0
"""Offline evidence about truenas-vm/: what its templates mean and what prepare.py refuses.

Nothing is installed or started, and no privilege or network is needed. The scripts run in a
scratch directory; only `openssl` is a real tool here. Each fault is put into otherwise good
files, and has to be refused for its own reason.
"""

import contextlib
import io
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

from integration_network import WORKSHEET
import integration_persistence as persistence
from synthetic import ENV, HERE, main

VM = HERE / "truenas-vm"
sys.path.insert(0, str(VM))
import prepare  # noqa: E402


def worksheet(**changes):
    """The synthetic worksheet with other values; None removes a line."""
    lines = dict(line.split("=", 1) for line in WORKSHEET.splitlines())
    lines.update(changes)
    return "".join(f"{key}={value}\n" for key, value in lines.items() if value is not None)


class Files(unittest.TestCase):
    def setUp(self):
        self.values = prepare.site(WORKSHEET)
        self.files = prepare.render(self.values)

    def refuses(self, name, good, bad, reason, count=1):
        """Puts one fault into one file."""
        self.assertEqual(self.files[name].count(good), count, good)
        found = prepare.problems({**self.files, name: self.files[name].replace(good, bad)}, self.values)
        self.assertTrue(any(reason in each for each in found), (good, bad, found))
        return found


class Worksheet(Files):
    def test_a_filled_worksheet(self):
        self.assertEqual(prepare.problems(self.files, self.values), [])
        self.assertEqual(sorted(self.files), sorted(path.name for path in prepare.FILES.iterdir()))

    def test_placeholders(self):
        with self.assertRaises(prepare.Refused) as caught:
            prepare.site((VM / "site.conf.example").read_text())
        site_specific = prepare.KEYS[:8]
        self.assertEqual(str(caught.exception).splitlines(), [key + ": not filled in" for key in site_specific])
        for key in prepare.KEYS:
            for value in (None, "", "<later>", "{{" + key + "}}"):
                with self.assertRaises(prepare.Refused) as caught:
                    prepare.site(worksheet(**{key: value}))
                self.assertEqual(str(caught.exception), key + ": not filled in")
        for name, text in self.files.items():
            found = prepare.problems({**self.files, name: text + "# {{SERVER_NAME}}\n"}, self.values)
            self.assertIn(name + ": an unresolved placeholder", found)
        with self.assertRaisesRegex(prepare.Refused, "no value for"):
            prepare.render({})

    def test_values(self):
        for key, bad in (("SERVER_IPV4", ("0.0.0.0", "127.0.0.1", "8.8.8.8", "198.51.100.0/24", "::", "2001:db8::1", "169.254.1.1", "vault", "198.51.100.20")),
                         ("API_CLIENTS", ("0.0.0.0/0", "198.51.100.0/24", "8.8.8.8", "198.51.100.20,198.51.100.20", "198.51.100.10", "198.51.100.20,", "any")),
                         ("SERVER_NAME", ("198.51.100.10", "vault", "*.openbao.test", "Vault.openbao.test", "-a.openbao.test", 'a".test')),
                         ("DEPLOYMENT_ID", ("a b", "$(id)", "x", '"')), ("SNAPSHOT_KEEP", ("0", "1", "-1", "many")),
                         ("SNAPSHOT_CALENDAR", ("daily; id", "x")), ("AUDIT_ROTATIONS", ("0",)), ("CERTIFICATE_DAYS", ("0", "400"))):
            for value in bad:
                with self.subTest(key, value=value), self.assertRaisesRegex(prepare.Refused, "^\\w+: "):
                    prepare.site(worksheet(**{key: value}))
        for text, reason in ((WORKSHEET + "TOKEN=x\n", "not a known setting"), (WORKSHEET + "NODE_ID=other\n", "given twice")):
            self.assertRaisesRegex(prepare.Refused, reason, prepare.site, text)

    def test_command(self):
        with tempfile.TemporaryDirectory(prefix="secrets-005-") as scratch:
            site, target = Path(scratch, "site.conf"), Path(scratch, "files")

            def run(*words):
                with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(output):
                    return prepare.main(list(map(str, words))), output.getvalue()
            shutil.copy(VM / "site.conf.example", site)
            self.assertEqual(run("render", site, target)[0], 1)
            self.assertFalse(target.exists())  # Nothing usable comes from an unfinished worksheet.
            site.write_text(WORKSHEET)
            self.assertEqual(run("render", site, target)[0], 0)
            self.assertEqual({stat.S_IMODE(path.stat().st_mode) for path in target.iterdir()}, {0o600})
            self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o700)
            self.assertEqual(run("check", site, target)[0], 0)
            self.assertEqual(run("render", site, target), (1, "REFUSED cannot read or write: FileExistsError\n"))
            (target / "nftables.conf").unlink()
            self.assertEqual(run("check", site, target), (1, "REFUSED nftables.conf: missing\n"))
            self.assertEqual(run("check", site, Path(scratch, "none"))[0], 1)


class Server(Files):
    def test_listener(self):
        own = 'address         = "198.51.100.10:8200"'
        for address in ("0.0.0.0:8200", "[::]:8200", ":8200", "127.0.0.1:8200", "198.51.100.11:8200", "198.51.100.10:8300"):
            self.refuses("server.hcl", own, f'address         = "{address}"', "listener: the address is not")
        self.refuses("server.hcl", own + "\n", "", "listener: the address is not")
        for good, bad in (('cluster_address = "127.0.0.1:8201"', 'cluster_address = "198.51.100.10:8201"'),
                          ('cluster_address = "127.0.0.1:8201"', 'cluster_address = "0.0.0.0:8201"'),
                          ('cluster_addr = "https://127.0.0.1:8201"', 'cluster_addr = "https://198.51.100.10:8201"')):
            self.refuses("server.hcl", good, bad, "cluster port is not on loopback")
        second = '\nlistener "tcp" {\n  address = "0.0.0.0:80"\n  tls_disable = true\n}\n'
        self.assertIn("listener: exactly one tcp listener is needed",
                      prepare.problems({**self.files, "server.hcl": self.files["server.hcl"] + second}, self.values))

    def test_tls(self):
        minimum = '  tls_min_version = "tls13"\n'
        for bad in ("", '  tls_min_version = "tls12"\n', '  tls_min_version = "tls99"\n', minimum + "  tls_disable = true\n",
                    minimum + '  tls_disable = "1"\n'):
            self.refuses("server.hcl", minimum, bad, "tls: TLS 1.3 is not required")
        for line in ('  tls_cert_file   = "/etc/openbao/tls/server.crt"\n', '  tls_key_file    = "/etc/openbao/tls/server.key"\n'):
            self.refuses("server.hcl", line, "", "tls: the certificate or key is missing")
        self.refuses("server.hcl", "https://vault.openbao.test:8200", "https://198.51.100.10:8200", "api_addr is not the name")

    def test_audit(self):
        text = self.files["server.hcl"]
        file = text[text.index('audit "file"'):text.index('audit "syslog"')]
        journal = text[text.index('audit "syslog"'):]
        for gone in (file, journal):
            self.refuses("server.hcl", gone, "", "are not both declared")
        # Two files on one disk are not two destinations.
        self.refuses("server.hcl", journal, file.replace('"file" "file"', '"file" "second"').replace("audit.log", "second.log"), "are not both declared")
        self.refuses("server.hcl", 'facility = "AUTH"', 'facility = "AUTH"\n    log_raw = "true"', "other options")
        self.refuses("server.hcl", "ui           = false", "ui = false\nunsafe_allow_api_audit_creation = true", "the API may create audit devices")

    def test_unreviewed_settings(self):
        for good, bad, reason in (("ui           = false", "ui = true", "not been reviewed"), ("ui           = false", "ui = false\nraw_storage_endpoint = true", "raw_storage"),
                                  ('  tls_min_version', '  unauthenticated_x = true\n  tls_min_version', "unauthenticated_x"),
                                  ('path                   = "/var/lib/openbao/raft"', 'path = "/tmp/raft"', "storage: "),
                                  ('storage "raft"', 'storage "inmem"', "storage: "), ('storage "raft" {', 'storage "raft"', "cannot read")):
            self.refuses("server.hcl", good, bad, reason)
        for text in ("a = 1 }", "a {", "a = 1\na = 2", "a = [1]", "a = 1\na { }"):
            self.assertRaises(prepare.Refused, prepare.hcl, text)


class Rules(Files):
    def test_firewall(self):
        api, drop = "ip saddr @api_clients tcp dport 8200 accept", 'tcp dport 8200 counter name "denied_api" drop'
        for good, bad, reason in (
                (api, "tcp dport 8200 accept", "the API is open to"), (api, "ip saddr @admin_clients accept", "another port is open"),
                (api, "tcp dport 22 accept", "the API is closed to 198.51.100.20"), ("elements = { 198.51.100.20 }\n\t}\n\n\tset admin", "elements = { 198.51.100.21 }\n\t}\n\n\tset admin", "closed to 198.51.100.20"),
                ('meta nfproto ipv6 counter name "denied_ipv6" drop', "meta nfproto ipv6 accept", "IPv6 is open (input"),
                ('meta nfproto ipv6 counter name "denied_ipv6" drop', "tcp dport 22 accept", "IPv6 is open (input, port 22)"),
                ('tcp dport 8201 counter name "denied_cluster" drop', "tcp dport 8201 accept", "cluster port is open"),
                (drop, "tcp dport 8200 accept", "the API is open to"), ("ip daddr @ntp_servers udp dport 123 accept", "udp dport 123 accept", "outgoing port 123"),
                ('counter name "denied_output" drop', "accept", "outgoing connections are not restricted"),
                ("hook forward priority filter; policy drop", "hook forward priority filter; policy accept", "packets are forwarded"),
                (api, "ip saddr 198.51.100.0/24 tcp dport 8200 accept", "not a single IPv4 address"), (api, "jump elsewhere", "has not been reviewed"),
                (api, "ip saddr != @api_clients tcp dport 8200 accept", "not a single IPv4 address"), (api, "ip saddr @nobody tcp dport 8200 accept", "unknown set"),
                ("table inet openbao", "table ip openbao", "exactly the one table"), ("chain forward", "chain other", "another hook")):
            with self.subTest(bad):
                self.refuses("nftables.conf", good, bad, reason)
        # A last rule or the policy alone is enough, so losing only one of them opens nothing.
        text = self.files["nftables.conf"].replace("input priority filter; policy drop", "input priority filter; policy accept")
        self.assertEqual(list(prepare.firewall(text, self.values)), [])
        self.assertTrue(list(prepare.firewall(text.replace('counter name "denied_other" drop', ""), self.values)))

    def test_decisions(self):
        rules = prepare.Firewall(self.files["nftables.conf"])
        for packet, wanted in (({"saddr": "198.51.100.20", "protocol": "tcp", "dport": 8200}, ("accept", None)),
                               ({"saddr": "198.51.100.30", "protocol": "tcp", "dport": 8200}, ("drop", "denied_api")),
                               ({"saddr": "198.51.100.20", "protocol": "tcp", "dport": 8201}, ("drop", "denied_cluster")),
                               ({"nfproto": "ipv6", "protocol": "tcp", "dport": 8200}, ("drop", "denied_ipv6")),
                               ({"iifname": "lo", "protocol": "tcp", "dport": 8201}, ("accept", None)),
                               ({"saddr": "198.51.100.30", "protocol": "udp", "dport": 8200}, ("drop", "denied_other"))):
            self.assertEqual(rules.decide("input", **packet), wanted)


class System(Files):
    def test_units_and_mounts(self):
        for line, reason in (("RequiresMountsFor=/var/lib/openbao /var/log/openbao\n", "RequiresMountsFor"), ("AssertPathIsMountPoint=/var/log/openbao\n", "AssertPathIsMountPoint"),
                             ("Requires=nftables.service\n", "Requires"), ("User=openbao\n", "User"), ("ExecStartPre=/usr/local/libexec/openbao-preflight\n", "ExecStartPre"),
                             ("NoNewPrivileges=yes\n", "NoNewPrivileges"), ("ProtectSystem=strict\n", "ProtectSystem")):
            self.refuses("openbao.service", line, "", reason)
        self.refuses("openbao.service", "User=openbao\n", "User=root\n", "User is not 'openbao'")
        self.refuses("openbao-snapshot.service", "AssertPathIsMountPoint=/srv/openbao-snapshots\n", "", "AssertPathIsMountPoint")
        self.refuses("fstab.openbao", "LABEL=openbao-audit /var/log/openbao", "# LABEL=openbao-audit /var/log/openbao", "not all mounted")
        self.refuses("fstab.openbao", "LABEL=openbao-audit", "/dev/vdc", "not a labelled file system")
        self.refuses("fstab.openbao", "nodev,nosuid,noexec", "nobarrier", "other options", 3)
        self.refuses("openbao-preflight", "set -eu", "set -u", "differs from the reviewed template")

    def test_permissions(self):
        wanted = {**prepare.DIRECTORIES, **prepare.OTHERS, **{place[0]: place[1:] for place in prepare.INVENTORY.values() if place}}
        with tempfile.TemporaryDirectory(prefix="secrets-005-") as scratch:
            root, owners = Path(scratch), {}
            for path, (user, group, mode) in sorted(wanted.items()):
                target = root / path[1:]
                target.parent.mkdir(parents=True, exist_ok=True)
                target.mkdir(exist_ok=True) if path in prepare.DIRECTORIES else target.touch()
                target.chmod(mode | (0o300 if target.is_dir() else 0))
                owners[target.stat().st_ino] = user, group
            for path in prepare.DIRECTORIES:
                (root / path[1:]).chmod(prepare.DIRECTORIES[path][2])

            def owner(status):
                return owners[status.st_ino]
            self.assertEqual(prepare.installed(root, owner), [])
            for path, mode in (("/etc/openbao/tls/server.key", 0o444), ("/var/lib/openbao", 0o755), ("/etc/openbao/server.hcl", 0o666),
                               ("/usr/local/libexec/openbao-preflight", 0o775)):
                target = root / path[1:]
                target.chmod(mode)
                self.assertRegex(prepare.installed(root, owner)[0], f"^{path}: not ")
                target.chmod(wanted[path][-1])
            key = root / "etc/openbao/tls/server.key"
            owners[key.stat().st_ino] = "openbao", "openbao"  # The server could replace its own key.
            self.assertEqual(prepare.installed(root, owner), ["/etc/openbao/tls/server.key: not root:openbao 0440"])
            key.unlink()
            self.assertEqual(prepare.installed(root, owner), ["/etc/openbao/tls/server.key: missing"])
            key.symlink_to(root / "etc/openbao/server.hcl")
            self.assertEqual(prepare.installed(root, owner), ["/etc/openbao/tls/server.key: not the expected kind of file"])


class Scripts(Files):
    """The three shell scripts, with their paths moved into a scratch directory."""

    def setUp(self):
        super().setUp()
        scratch = tempfile.TemporaryDirectory(prefix="secrets-005-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        for path in ("etc/openbao/tls", "var/lib/openbao/raft/raft", "var/log/openbao", "srv/openbao-snapshots", "usr/local/libexec", "usr/local/bin"):
            (self.root / path).mkdir(parents=True)
        for name in ("openbao-preflight", "openbao-check-certificate", "openbao-snapshot"):
            text = re.sub(r"(?<![\w$\"}])/(etc|var|srv|usr/local)/", lambda match: f"{self.root}/{match[1]}/", self.files[name])
            path = self.root / "usr/local/libexec" / name
            path.write_text(text)
            path.chmod(0o755)
        for path in ("var/lib/openbao", "var/log/openbao", "srv/openbao-snapshots"):
            (self.root / path / "deployment-id").write_text("synthetic-2026\n")
        self.tls = self.root / "etc/openbao/tls"

    def run_script(self, name, *words):
        result = subprocess.run([self.root / "usr/local/libexec" / name, *map(str, words)], env=ENV, capture_output=True, text=True, timeout=60)
        return result.returncode, result.stderr.strip()

    def certificates(self):
        if not shutil.which("openssl", path=ENV["PATH"]):
            self.skipTest("openssl is missing")
        authority = persistence.Authority(self.root / "ca")
        self.present(authority, *authority.issue("server", -3600, 60 * 86400))
        return authority

    def present(self, authority, certificate, key):
        for source, name in ((certificate, "server.crt"), (key, "server.key"), (authority.certificate, "ca.crt")):
            (self.tls / name).unlink(missing_ok=True)
            shutil.copyfile(source, self.tls / name)
        (self.tls / "server.key").chmod(0o440)

    def test_certificate(self):
        authority = self.certificates()
        check = "openbao-check-certificate"
        self.assertEqual(self.run_script(check, 30), (0, ""))
        self.assertIn("certificate lifetime", self.run_script(check, 90)[1])
        self.present(authority, *authority.issue("expired", -7200, -3600))
        self.assertIn("certificate lifetime", self.run_script(check, 0)[1])
        self.present(authority, authority.issue("one", -3600, 86400)[0], authority.issue("two", -3600, 86400)[1])
        self.assertIn("certificate key", self.run_script(check, 0)[1])
        settings = authority.directory / "ca.cnf"
        text = settings.read_text()
        for name in ("DNS:other.openbao.test", "DNS:vault.openbao.test.other", "IP:198.51.100.10"):  # The common name stays right.
            settings.write_text(text.replace("DNS:" + persistence.HOST, name))
            self.present(authority, *authority.issue("other", -3600, 86400))
            self.assertIn("certificate identity", self.run_script(check, 0)[1])
        settings.write_text(text)
        other = persistence.Authority(self.root / "other")
        self.present(authority, *other.issue("server", -3600, 86400))
        self.assertIn("certificate authority", self.run_script(check, 0)[1])
        (self.tls / "server.crt").unlink()
        self.assertIn("no readable certificate", self.run_script(check, 0)[1])

    def test_preflight(self):
        self.certificates()
        config = self.root / "etc/openbao/server.hcl"
        config.write_text(self.files["server.hcl"])

        def refused(reason):
            status, said = self.run_script("openbao-preflight")
            self.assertEqual(status, 1)
            self.assertIn("openbao-preflight: REFUSED, " + reason, said)
        self.assertEqual(self.run_script("openbao-preflight"), (0, ""))
        config.write_text(self.files["server.hcl"] + "# {{NODE_ID}}\n")
        refused("the configuration has an unresolved placeholder")
        config.unlink()
        refused("the configuration cannot be read")
        config.write_text(self.files["server.hcl"])
        for path in ("var/lib/openbao", "var/log/openbao"):
            identity = self.root / path / "deployment-id"
            for text in ("", "another-2026\n"):
                identity.write_text(text)
                refused(f"{self.root}/{path} is not a disk of this deployment")
            identity.unlink()
            refused(f"{self.root}/{path} is not a disk of this deployment")
            identity.write_text("synthetic-2026\n")
        (self.root / "etc/openbao/initialized").touch()
        refused("this vault was initialized, but its storage is empty")
        for name in ("vault.db", "raft/raft.db"):
            (self.root / "var/lib/openbao/raft" / name).write_text("x")
        self.assertEqual(self.run_script("openbao-preflight")[0], 0)
        for mode in (0o444, 0o644, 0o660, 0o666):
            (self.tls / "server.key").chmod(mode)
            refused("the TLS key has unsafe permissions")
        (self.tls / "server.key").chmod(0o440)
        (self.tls / "server.crt").unlink()
        refused("the certificate cannot be used")

    def test_snapshot(self):
        """A stand-in for `bao` saves an archive, a damaged one, or nothing."""
        place, bao = self.root / "srv/openbao-snapshots", self.root / "usr/local/bin/bao"
        script = '#!/bin/sh\nset -e\n[ "$1" = token ] && exit {token}\ncd "$(mktemp -d {root}/XXXX)"\nprintf state >state.bin\n' \
                 'sha256sum state.bin >SHA256SUMS\n{damage}\ntar -czf "$5" state.bin SHA256SUMS\nexit {save}\n'

        def attempt(token=0, damage=":", save=0):
            bao.write_text(script.format(root=self.root, token=token, damage=damage, save=save))
            bao.chmod(0o755)
            return self.run_script("openbao-snapshot")

        def names():
            return sorted(path.name for path in place.iterdir() if path.name != "deployment-id")
        for number in (1, 2, 3):
            (place / f"openbao-2026010{number}T000000Z.snap").write_text("old")
        (place / "other.snap").write_text("not from here")
        before = names()
        for options, reason in (({"token": 2}, "not renewed"), ({"save": 2}, "no snapshot was saved"), ({"damage": "printf x >>state.bin"}, "is damaged")):
            status, said = attempt(**options)
            self.assertEqual((status, reason in said, names()), (1, True, before))  # The old ones stay.
        self.assertEqual(attempt()[0], 0)
        after = names()
        self.assertEqual((len(after), after[0], after[-1]), (3, "openbao-20260103T000000Z.snap", "other.snap"))
        (place / "deployment-id").unlink()
        self.assertIn("not the snapshot disk", attempt()[1])


class Documents(unittest.TestCase):
    def test_only_documentation_addresses(self):
        """No real address, and no secret, is in the published directory."""
        allowed = [prepare.ipaddress.ip_network(net) for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "127.0.0.0/8")]
        for path in sorted(VM.rglob("*")):
            if path.is_file() and "__pycache__" not in path.parts:
                text = path.read_text()
                for found in re.findall(r"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.])", text):
                    self.assertTrue(found == "0.0.0.0" or any(prepare.ipaddress.ip_address(found) in net for net in allowed), (path.name, found))
                self.assertNotRegex(text, r"PRIVATE KEY|\b(?:hv)?s\.[A-Za-z0-9]{24,}")

    def test_nothing_deploys(self):
        """prepare.py opens no connection and starts no program."""
        text = (VM / "prepare.py").read_text()
        self.assertNotRegex(text, r"(?m)^\s*(?:import|from) (?:subprocess|socket|urllib|http|ssl|shutil)")
        with mock.patch.object(os, "system", side_effect=AssertionError), self.assertRaises(SystemExit):
            prepare.main(["install"])


if __name__ == "__main__":
    main("TRUENAS VM MATERIALS (rendered and checked offline, nothing installed)")
