#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu

# Deliberately ignore a TMPDIR that might point inside the checkout.
tmp=$(mktemp -d /tmp/market-alpaca-tests.XXXXXX)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
unset APCA_API_KEY_ID APCA_API_SECRET_KEY SSLKEYLOGFILE
ln -s "$(pwd -P)" "$tmp/into-checkout"
mkdir "$tmp/resolved"
ln -s "$tmp/resolved" "$tmp/outside-link"
./build/bin/test_alpaca "$tmp" > "$tmp/run-paths" 2> "$tmp/diagnostics"
cat "$tmp/diagnostics"
test -z "$(find "$tmp/failures" -mindepth 1 -print -quit)"
test "$(find "$tmp/collision" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1
test -z "$(find "$tmp/collision" -mindepth 2 -print -quit)"
test "$(find "$tmp/populated" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1
test "$(find "$tmp/populated" -mindepth 2 | wc -l)" -eq 1
test "$(cat "$tmp/populated"/run-*/previous)" = "previous archive"
test -z "$(find "$tmp" -type d -name '.incomplete-*' -print -quit)"
! grep -rF 'synthetic-never-save-secret' "$tmp"

# Python is only an independent test oracle for JSON and SHA-256, not used by
# either production executable. The fixture content is invented in test_alpaca.
python3 - "$tmp" <<'PY'
from pathlib import Path
import hashlib
import json
import sys

root = Path(sys.argv[1])
paths = [Path(line) for line in (root / 'run-paths').read_text().splitlines()]
assert len(paths) == len(set(paths)) == 10
assert paths[-1].parent == root / 'qualification'
for run in paths[:-1]:
    manifest = json.loads((run / 'manifest.json').read_bytes())
    assert manifest['schema_version'] == 1
    assert manifest['parser'] and manifest['build'] and manifest['run_id'] == run.name
    assert manifest['started_at'] <= manifest['retrieved_at']
    request = manifest['configuration']['request']
    assert [request[key] for key in ('timeframe', 'feed', 'adjustment', 'currency', 'sort', 'asof')] == [
        '1Day', 'sip', 'raw', 'USD', 'asc', '2024-07-02']
    assert manifest['requested_symbols'] == ['SYNTHB', 'SYNTHA', 'SYNTHMISSING']
    assert 'SYNTHMISSING' in manifest['missing_symbols']
    assert manifest['per_symbol']['SYNTHMISSING'] == {
        'row_count': 0, 'first_timestamp': None, 'last_timestamp': None}
    assert manifest['row_count'] == (run / 'bars.csv').read_bytes().count(b'\n') - 1
    expected_paths = {'bars.csv'} | {f'raw/{p.name}' for p in (run / 'raw').iterdir()}
    assert manifest['page_count'] == len(expected_paths) - 1
    assert expected_paths == manifest['sha256'].keys()
    for name, digest in manifest['sha256'].items():
        assert hashlib.sha256((run / name).read_bytes()).hexdigest() == digest, name

first, second = paths[:2]
assert first.parent == second.parent == root / 'success'
# Captured on the PR #62 merge tree. The injected clock is fixed; only
# mkdtemp's suffix is substituted. The manifest covers both CSV and raw bytes.
for run in (first, second):
    manifest_bytes = (run / 'manifest.json').read_bytes()
    assert hashlib.sha256(manifest_bytes.replace(run.name.encode(), b'run-FIXED0')).hexdigest() == (
        '05011e342b6eb0cec0992ec6e515a44001972842a1f26d6d119c115ea1e73f99')
assert (first / 'bars.csv').read_bytes() == (second / 'bars.csv').read_bytes()
for name in ('page-000001.json', 'page-000002.json', 'page-000003.json'):
    assert (first / 'raw' / name).read_bytes() == (second / 'raw' / name).read_bytes()
assert (first / 'raw/page-000002.json').read_bytes() == b'{"bars":{},"next_page_token":"second"}\n'
assert b'"o":1.23456789e2' in (first / 'raw/page-000001.json').read_bytes()
assert b'"n":9007199254740993' in (first / 'raw/page-000001.json').read_bytes()
manifest = json.loads((first / 'manifest.json').read_bytes())
assert manifest['returned_symbols'] == ['SYNTHA', 'SYNTHB']
assert manifest['missing_symbols'] == ['SYNTHMISSING']
assert manifest['returned_currency'] == 'USD'
assert manifest['per_symbol']['SYNTHA'] == {
    'row_count': 2, 'first_timestamp': '2024-01-02T05:00:00Z', 'last_timestamp': '2024-07-02T04:00:00Z'}
assert (first / 'bars.csv').read_bytes() == (
    b'symbol,timestamp,open,high,low,close,volume,source,feed,adjustment\n'
    b'SYNTHA,2024-01-02T05:00:00Z,123.45678900,124.00000000,123.00000000,123.50000000,1234567890.00000000,alpaca,sip,raw\n'
    b'SYNTHA,2024-07-02T04:00:00Z,123.45678900,124.00000000,123.00000000,123.50000000,1234567890.00000000,alpaca,sip,raw\n'
    b'SYNTHB,2024-01-02T05:00:00Z,123.45678900,124.00000000,123.00000000,123.50000000,1234567890.00000000,alpaca,sip,raw\n')
assert b',9999999999.99999999,9999999999.99999999,' in (paths[2] / 'bars.csv').read_bytes()
PY

while IFS= read -r run; do
    ./build/bin/market inspect "$run/bars.csv" > "$tmp/summary"
    grep -qx 'source=alpaca' "$tmp/summary"
    grep -qx 'feed=sip' "$tmp/summary"
done < "$tmp/run-paths"

python3 providers/alpaca/tests/test_qualification.py "$(tail -n 1 "$tmp/run-paths")"

./build/bin/market-alpaca --help > "$tmp/help"
grep -q 'market-alpaca collect' "$tmp/help"
status=0
./build/bin/market-alpaca unknown > "$tmp/stdout" 2> "$tmp/stderr" || status=$?
test "$status" -eq 2
status=0
./build/bin/market-alpaca collect --request examples/alpaca-request.json --output-dir "$tmp/no-creds" \
    > "$tmp/stdout" 2> "$tmp/stderr" || status=$?
test "$status" -eq 1
test ! -s "$tmp/stdout"
test ! -e "$tmp/no-creds"
grep -q 'configure valid APCA_API_KEY_ID and APCA_API_SECRET_KEY' "$tmp/stderr"
status=0
sed 's/"sip"/"iex"/' examples/alpaca-request.json > "$tmp/unsupported.json"
./build/bin/market-alpaca collect --request "$tmp/unsupported.json" --output-dir "$tmp/no-feed-fallback" \
    > "$tmp/stdout" 2> "$tmp/stderr" || status=$?
test "$status" -eq 1
test ! -e "$tmp/no-feed-fallback"
grep -q 'only raw/SIP/USD/ascending is supported' "$tmp/stderr"
status=0
APCA_API_KEY_ID=synthetic-no-network-key APCA_API_SECRET_KEY=synthetic-never-save-secret \
    SSLKEYLOGFILE="$tmp/tls-keys" ./build/bin/market-alpaca collect --request examples/alpaca-request.json \
    --output-dir "$tmp/no-tls-logging" > "$tmp/stdout" 2> "$tmp/stderr" || status=$?
test "$status" -eq 1
test ! -e "$tmp/no-tls-logging" && test ! -e "$tmp/tls-keys"
grep -q 'unset SSLKEYLOGFILE' "$tmp/stderr"
status=0
sed 's/"AAPL"/"SYNTHETICSECRET"/' examples/alpaca-request.json > "$tmp/unsafe-provenance.json"
APCA_API_KEY_ID=synthetic-no-network-key APCA_API_SECRET_KEY=SYNTHETICSECRET \
    ./build/bin/market-alpaca collect --request "$tmp/unsafe-provenance.json" \
    --output-dir "$tmp/no-credential-persistence" > "$tmp/stdout" 2> "$tmp/stderr" || status=$?
test "$status" -eq 1
test ! -e "$tmp/no-credential-persistence"
grep -q 'credential material in request or output path' "$tmp/stderr"
! grep -F 'SYNTHETICSECRET' "$tmp/stdout" "$tmp/stderr"
printf '%s\n' 'Alpaca dataset, inspector, and CLI checks passed'