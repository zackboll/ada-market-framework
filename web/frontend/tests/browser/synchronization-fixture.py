# SPDX-License-Identifier: Apache-2.0
"""Scripted, disposable Unix peer and embedded Ada terminal."""
from pathlib import Path
import json
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'services/market_collection/tests'))
from test_synchronization import DAYS, Peer, SyncTerminal, calendar
from test_collection import mock_peer, private_file


with tempfile.TemporaryDirectory(prefix='mcs-browser-', dir='/tmp') as tmp:
    root = Path(tmp)
    private_file(root / 'calendar.json', json.dumps(calendar(DAYS)))
    peer = Peer()
    peer.collection_gate = threading.Event()
    term = SyncTerminal(root, root / 'peer.sock')
    with mock_peer(term.sock, peer) as calls, term.running():
        print(json.dumps({'origin': 'http://' + term.authority}), flush=True)
        try:
            for line in sys.stdin:
                action = line.strip()
                result = None
                if action == 'calls': result = [c['op'] for c in calls]
                elif action == 'state': result = term.sync()['plan']['state']
                elif action == 'allow': peer.export = True
                elif action == 'deny': peer.export = False
                elif action == 'release': peer.collection_gate.set()
                elif action == 'hold': peer.collection_gate = threading.Event()
                else: raise ValueError('unknown invented fixture action')
                print(json.dumps({'result': result}), flush=True)
        finally:
            peer.collection_gate.set()