# SPDX-License-Identifier: Apache-2.0
"""One disposable TLS service and embedded terminal for browser qualification."""
from contextlib import ExitStack, closing
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "services/market_collection/tests"))
from test_collection import Fixture, Terminal, PAGE, certificates, response, server, values


def main():
    with tempfile.TemporaryDirectory(prefix="mcb-", dir="/tmp") as tmp, ExitStack() as stack:
        root = Path(tmp)
        certificates(root)
        tls = stack.enter_context(server(root))
        tls.certificate_dir = root
        service_dir = root / "fixture"
        service_dir.mkdir(mode=0o700)
        fx = Fixture(service_dir, tls)
        release = threading.Event()

        def delayed(peer):
            release.wait(7)
            # Add a new symbol as well as an observation to the selected identity.
            row = PAGE.split(b'[{', 1)[1].split(b'}]', 1)[0]
            peer.sendall(response(PAGE.replace(b'}]},', b'}],"SYNTHB":[{' + row + b'}]},')))

        fx.route(delayed)
        service = ExitStack()
        stack.callback(service.close)
        service.enter_context(fx.running())
        term = stack.enter_context(Terminal(root, fx.socket).running())
        stack.callback(release.set)
        print(json.dumps({"origin": "http://" + term.authority}), flush=True)
        holder = None
        try:
            for line in sys.stdin:
                action = line.strip()
                result = None
                if action == "release":
                    release.set()
                elif action == "stop-service":
                    service.close()
                elif action == "authorize-export":
                    service.close()
                    fx.policy["export"] = True
                    service.enter_context(fx.running())
                elif action == "hold-db":
                    holder = sqlite3.connect(term.db)
                    holder.execute("BEGIN IMMEDIATE")
                elif action == "release-db":
                    holder.close()
                    holder = None
                elif action == "attempts":
                    result = len(tls.requests)
                elif action == "values":
                    result = values(term.db)
                    with closing(sqlite3.connect(term.db)) as db:
                        assert db.execute("SELECT count(*) FROM dataset_bars").fetchone() == (2,)
                else:
                    raise ValueError("unknown invented fixture action")
                print(json.dumps({"result": result}), flush=True)
        finally:
            if holder is not None:
                holder.close()


if __name__ == "__main__":
    main()