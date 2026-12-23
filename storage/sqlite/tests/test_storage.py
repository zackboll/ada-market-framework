#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independent SQLite oracle and CLI checks. No real data or provider access."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
from tempfile import TemporaryDirectory
import time


ROOT = Path(__file__).resolve().parents[3]
BIN = ROOT / 'build/bin'
ENV = {key: value for key, value in os.environ.items()
       if key not in {'APCA_API_KEY_ID', 'APCA_API_SECRET_KEY', 'SSLKEYLOGFILE'}}
FIRST = '2024-01-02T05:00:00Z'
LAST = '2024-07-02T04:00:00Z'


def run(*args, status=0, **kwargs):
    proc = subprocess.run(args, text=True, capture_output=True, timeout=10, env=ENV, **kwargs)
    assert proc.returncode == status, (args, proc.returncode, proc.stderr)
    return proc


def cli(*args, status=0):
    proc = run(BIN / 'market-storage', *args, status=status)
    if status:
        assert not proc.stdout and proc.stderr.startswith('market-storage: ')
        assert str(ROOT) not in proc.stderr and 'SYNTH' not in proc.stderr
    return proc.stdout.strip(), proc.stderr.strip()


def sql(path):
    return sqlite3.connect(path.as_uri() + '?mode=rw', uri=True, isolation_level=None)


def digest(content):
    return hashlib.sha256(content).hexdigest()


def manifest(run_dir):
    return json.loads((run_dir / 'manifest.json').read_bytes())


def write_manifest(run_dir, data):
    (run_dir / 'manifest.json').write_text(json.dumps(data) + '\n')


def change(run_dir, relative, transform, rehash=True):
    path = run_dir / relative
    path.write_text(transform(path.read_text()))
    if rehash:
        data = manifest(run_dir)
        data['sha256'][relative] = digest(path.read_bytes())
        write_manifest(run_dir, data)


def state(db):
    return tuple(db.execute(f'SELECT * FROM {table} ORDER BY 1,2').fetchall()
                 for table in ('datasets', 'bars', 'dataset_bars'))


def check_constraint(db, statement):
    try:
        db.execute(statement)
    except sqlite3.IntegrityError:
        pass
    else:
        raise AssertionError('constraint unexpectedly accepted invalid data')


def test_imports(tmp, original, db_path):
    expect = ' bars=3 pages=3 new_bars=3 missing_symbols=1'
    assert cli('import', '--db', db_path, '--dataset', original)[0] == 'disposition=imported' + expect
    before = db_path.read_bytes()
    assert 'already_imported' in cli('import', '--db', db_path, '--dataset', original)[0]
    assert db_path.read_bytes() == before
    db = sql(db_path)
    db.execute('PRAGMA foreign_keys=ON')
    old = state(db)
    mbytes = (original / 'manifest.json').read_bytes()
    assert db.execute('SELECT digest,manifest,run_id FROM datasets').fetchone() == (
        digest(mbytes), mbytes, original.name)
    assert json.loads(old[0][0][-1])['missing_symbols'] == ['SYNTHMISSING']
    assert db.execute('SELECT open,high,low,close,volume,typeof(open),typeof(volume) FROM bars').fetchall() == [
        (12345678900, 12400000000, 12300000000, 12350000000, 123456789000000000, 'integer', 'integer')] * 3

    def clone(label):
        return shutil.copytree(original, tmp / label / original.name)

    # Reuse two bars, add one. The third original observation is removed
    # from this dataset, but remains in the database through original provenance.
    extra = clone('overlap')
    new_stamp = '2024-01-03T05:00:00Z'
    change(extra, 'raw/page-000001.json', lambda s: s.replace('2024-01-02', '2024-01-03'))
    change(extra, 'bars.csv', lambda s: s.replace('SYNTHB,' + FIRST, 'SYNTHB,' + new_stamp))
    data = manifest(extra)
    data['per_symbol']['SYNTHB'].update(first_timestamp=new_stamp, last_timestamp=new_stamp)
    write_manifest(extra, data)
    assert 'new_bars=1 ' in cli('import', '--db', db_path, '--dataset', extra)[0]

    raw_only = clone('raw-only')
    change(raw_only, 'raw/page-000001.json', lambda s: s.replace('9007199254740993', '9007199254740994'))
    assert 'new_bars=0 ' in cli('import', '--db', db_path, '--dataset', raw_only)[0]
    assert cli('summary', '--db', db_path)[0] == 'datasets=3 bars=4 series=2 symbols=2'
    assert db.execute('SELECT count(DISTINCT run_id),count(*) FROM datasets').fetchone() == (1, 3)
    assert db.execute('SELECT count(*) FROM dataset_bars').fetchone() == (9,)
    assert db.execute('PRAGMA foreign_key_check').fetchall() == []
    assert db.execute('SELECT name FROM pragma_table_list WHERE strict=1 ORDER BY name').fetchall() == [
        ('bars',), ('dataset_bars',), ('datasets',)]
    before_conflict = state(db)

    # Insert a new bar earlier in import order, reuse another, then conflict
    # on SYNTHB. Verify rollback of the dataset, bars and all associations.
    bad = clone('late-conflict')
    relative = 'raw/page-000003.json'
    bad_stamp = '2024-01-03T05:00:00Z'
    change(bad, relative, lambda s: s.replace('2024-01-02', '2024-01-03'))
    change(bad, 'raw/page-000001.json', lambda s: s.replace('1234567890', '1234567891'))
    change(bad, 'bars.csv', lambda s: ''.join(
        line.replace('1234567890.00000000', '1234567891.00000000') if line.startswith('SYNTHB,')
        else line.replace('SYNTHA,' + FIRST, 'SYNTHA,' + bad_stamp) for line in s.splitlines(keepends=True)))
    data = manifest(bad)
    data['per_symbol']['SYNTHA']['first_timestamp'] = bad_stamp
    write_manifest(bad, data)
    assert cli('import', '--db', db_path, '--dataset', bad, status=3)[1].endswith('conflicting_observation')
    assert state(db) == before_conflict

    for label, relative, transform, rehash, expected in [
        ('raw-hash', 'raw/page-000001.json', lambda s: s + ' ', False, 'sha256_mismatch'),
        ('csv-hash', 'bars.csv', lambda s: s + '\n', False, 'sha256_mismatch'),
        ('manifest-json', 'manifest.json', lambda _: '{', False, 'invalid_dataset_content'),
        ('manifest-dup', 'manifest.json', lambda s: '{"row_count":3,' + s[1:], False, 'invalid_dataset_content'),
        ('wrong-csv', 'bars.csv', lambda s: s.replace('123.50000000', '123.60000000', 1), True, 'raw_csv_mismatch'),
        ('overflow', 'bars.csv', lambda s: s.replace('123.45678900', '92233720368.54775808', 1),
         True, 'invalid_dataset_content'),
        ('bad-page', 'raw/page-000003.json', lambda _: '[]', True, 'invalid_dataset_content'),
        ('unterminated', 'raw/page-000003.json', lambda s: s.replace('null', '"more"'), True, 'unterminated_pagination'),
        ('repeat-token', 'raw/page-000002.json', lambda s: s.replace('second', 'a&+/%?='), True, 'invalid_continuation_sequence'),
        ('wrong-feed', 'manifest.json', lambda s: s.replace('"sip"', '"iex"'), False, 'invalid_dataset_content'),
    ]:
        broken = clone(label)
        change(broken, relative, transform, rehash)
        assert cli('import', '--db', db_path, '--dataset', broken, status=1)[1].endswith(expected)
    broken = clone('extra-file')
    (broken / 'raw/extra.json').touch()
    assert cli('import', '--db', db_path, '--dataset', broken, status=1)[1].endswith('unexpected_run_entry')
    broken = clone('missing-symbols')
    data = manifest(broken)
    data['missing_symbols'] = []
    write_manifest(broken, data)
    assert cli('import', '--db', db_path, '--dataset', broken, status=1)[1].endswith('invalid_symbol_inventory')
    broken = clone('symlink')
    (broken / 'bars.csv').unlink()
    (broken / 'bars.csv').symlink_to(original / 'bars.csv')
    assert cli('import', '--db', db_path, '--dataset', broken, status=1)[1].endswith('invalid_run_file')
    assert state(db) == before_conflict

    check_constraint(db, 'INSERT INTO dataset_bars VALUES((SELECT digest FROM datasets LIMIT 1),-1)')
    check_constraint(db, 'INSERT INTO dataset_bars SELECT * FROM dataset_bars LIMIT 1')
    check_constraint(db, 'UPDATE bars SET open=9223372036854775807')
    check_constraint(db, 'UPDATE bars SET volume=0.25')
    check_constraint(db, 'INSERT INTO bars SELECT id+1000,provider,symbol,feed,adjustment,timeframe,currency,'
                         'asof,timestamp,open,high,low,close,volume FROM bars LIMIT 1')

    args = ('query', '--db', db_path, '--provider', 'alpaca', '--symbol', 'SYNTHA', '--feed', 'sip',
            '--adjustment', 'raw', '--timeframe', '1Day', '--currency', 'USD', '--asof', '2024-07-02')
    before = db_path.read_bytes(), db_path.stat().st_mtime_ns
    listing = cli('series', '--db', db_path)[0].splitlines()
    assert listing[1:] == ['alpaca,SYNTHA,sip,raw,1Day,USD,2024-07-02', 'alpaca,SYNTHB,sip,raw,1Day,USD,2024-07-02']
    result = cli(*args, '--start', FIRST, '--end', LAST)[0]
    assert result == f'bars=2\nfirst_timestamp={FIRST}\nlast_timestamp={LAST}'
    result = cli(*args, '--start', FIRST, '--end', LAST, '--csv')[0]
    assert [s.split(',')[1] for s in result.splitlines()[1:]] == [FIRST, LAST]
    export = tmp / 'invented-export.csv'
    export.write_text(result + '\n')
    assert run(BIN / 'market', 'inspect', export).stdout.startswith('bars=2\n')
    assert cli(*args, '--start', FIRST, '--end', FIRST)[0].startswith('bars=1\n')
    assert cli(*args, '--start', bad_stamp, '--end', bad_stamp)[0] == 'bars=0'
    cli(*args, '--start', LAST, '--end', FIRST, status=2)
    assert (db_path.read_bytes(), db_path.stat().st_mtime_ns) == before

    db.execute('BEGIN IMMEDIATE')
    started = time.monotonic()
    assert cli('import', '--db', db_path, '--dataset', original, status=4)[1].endswith('database_busy')
    assert 0.2 <= time.monotonic() - started < 3
    db.execute('ROLLBACK')
    db.execute('BEGIN')
    db.execute('SELECT count(*) FROM bars').fetchone()
    pending = clone('busy-commit')
    change(pending, 'raw/page-000001.json', lambda s: s + '\n')
    cli('import', '--db', db_path, '--dataset', pending, status=4)
    db.execute('ROLLBACK')
    assert state(db) == before_conflict
    assert 'new_bars=0 ' in cli('import', '--db', db_path, '--dataset', pending)[0]
    db.close()


def test_large_manifest(tmp):
    # Real writer, fake transport: no hand-built positive manifest.
    run_dir = Path(run(BIN / 'test_alpaca', tmp, '--large-manifest').stdout.strip())
    payload = (run_dir / 'manifest.json').read_bytes()
    cap = 48 * 1024  # v1 format contract, independent of the Ada implementation
    assert 32_768 < len(payload) <= cap
    text = payload.decode('ascii')
    offset = text.index('"configuration":') + len('"configuration":')
    request, end = json.JSONDecoder().raw_decode(text, offset)
    assert end - offset == 16_384
    symbols = request['request']['symbols']
    assert len(symbols) == len(set(symbols)) == 100 and all(len(s) == 32 for s in symbols)
    data = json.loads(payload)
    assert data['page_count'] == 20 and data['row_count'] == 200 and len(data['sha256']) == 21

    db_path = tmp / 'large.sqlite'
    cli('init', '--db', db_path)
    assert cli('import', '--db', db_path, '--dataset', run_dir)[0] == (
        'disposition=imported bars=200 pages=20 new_bars=200 missing_symbols=0')
    assert cli('summary', '--db', db_path)[0] == 'datasets=1 bars=200 series=100 symbols=100'
    symbol = symbols[-1]
    csv = cli('query', '--db', db_path, '--provider', 'alpaca', '--symbol', symbol, '--feed', 'sip',
              '--adjustment', 'raw', '--timeframe', '1Day', '--currency', 'USD', '--asof', '2024-07-02',
              '--start', FIRST, '--end', LAST, '--csv')[0].splitlines()
    assert csv[1:] == [f'{symbol},{stamp},123.45678900,124.00000000,123.00000000,123.50000000,'
                       '1234567890.00000000,alpaca,sip,raw' for stamp in (FIRST, LAST)]
    run(BIN / 'test_storage', db_path, symbol, digest(payload))

    db = sql(db_path)
    assert db.execute('SELECT digest, manifest FROM datasets').fetchone() == (digest(payload), payload)
    assert db.execute('SELECT count(*) FROM dataset_bars').fetchone() == (200,)
    before = state(db), db_path.read_bytes(), db_path.stat().st_mtime_ns
    page_hash = data['sha256']['raw/page-000020.json'].encode('ascii')
    wrong_hash = (b'0' if page_hash.startswith(b'1') else b'1') + page_hash[1:]
    for label, content, expected in (
        ('oversized', payload.ljust(cap + 1, b' '), 'invalid_dataset_file_size'),
        ('truncated', payload[:-2], 'invalid_dataset_content'),
        ('bad-hash', payload.replace(page_hash, wrong_hash), 'sha256_mismatch'),
    ):
        broken = shutil.copytree(run_dir, tmp / label / run_dir.name)
        (broken / 'manifest.json').write_bytes(content)
        assert cli('import', '--db', db_path, '--dataset', broken, status=1)[1].endswith(expected)
        assert (state(db), db_path.read_bytes(), db_path.stat().st_mtime_ns) == before
    assert (run_dir / 'manifest.json').read_bytes() == payload
    db.close()


def test_paths(tmp, db):
    missing = tmp / 'missing.sqlite'
    cli('summary', '--db', missing, status=1)
    assert not missing.exists()
    for name in ('ordinary', 'linked'):
        repo = tmp / name
        repo.mkdir(mode=0o700)
        marker = repo / '.git'
        if name == 'ordinary':
            marker.mkdir()
        else:
            marker.write_text('gitdir: some-other-directory\n')
        link = tmp / (name + '-link')
        link.symlink_to(repo, target_is_directory=True)
        (repo / 'outside').symlink_to(tmp, target_is_directory=True)
        for path in (repo, link, repo / 'outside'):
            assert cli('init', '--db', path / 'bad.sqlite', status=1)[1].endswith('unsafe_database_path')
        assert not (repo / 'bad.sqlite').exists()
    alias = tmp / 'alias.sqlite'
    alias.symlink_to(db)
    cli('summary', '--db', alias, status=1)
    alias.unlink()
    alias.hardlink_to(db)
    cli('summary', '--db', db, status=1)
    alias.unlink()
    public = tmp / 'public'
    public.mkdir()
    public.chmod(0o755)
    cli('init', '--db', public / 'bad.sqlite', status=1)

    for case in ('foreign', 'version', 'fake', 'wal', 'not-sqlite', 'empty'):
        wrong = tmp / (case + '.sqlite')
        if case == 'not-sqlite':
            wrong.write_bytes(b'not sqlite' * 500)
        elif case == 'empty':
            wrong.touch()
        elif case in ('version', 'wal'):
            shutil.copyfile(db, wrong)
            con = sqlite3.connect(wrong)
            con.execute('PRAGMA user_version=2' if case == 'version' else 'PRAGMA journal_mode=WAL').fetchone()
            con.close()
        else:
            con = sqlite3.connect(wrong)
            con.execute('CREATE TABLE unrelated(v TEXT)')
            if case == 'fake':
                con.executescript('PRAGMA application_id=1296782419; PRAGMA user_version=1;')
            con.close()
        wrong.chmod(0o600)
        before = wrong.read_bytes(), wrong.stat().st_mtime_ns, set(tmp.iterdir())
        for command in ('init', 'summary'):
            cli(command, '--db', wrong, status=1)
        assert (wrong.read_bytes(), wrong.stat().st_mtime_ns, set(tmp.iterdir())) == before, case

    con = sql(db)
    con.execute('BEGIN IMMEDIATE')
    con.execute('UPDATE bars SET close=close')
    con.execute('UPDATE bars SET close=open WHERE id=(SELECT min(id) FROM bars)')
    journal = Path(str(db) + '-journal')
    assert journal.stat().st_mode & 0o077 == 0
    con.execute('ROLLBACK')
    con.close()
    journal.symlink_to(db)
    cli('summary', '--db', db, status=1)
    journal.unlink()


def main():
    with TemporaryDirectory(prefix='market-storage-test-', dir='/tmp') as directory:
        tmp = Path(directory)
        db = tmp / 'market.sqlite'
        run(BIN / 'test_sqlite_dependency', tmp / 'binding.sqlite')
        api = tmp / 'api.sqlite'
        run(BIN / 'test_storage', api)
        api_db = sql(api)
        assert api_db.execute('SELECT DISTINCT open,high,low,close FROM bars').fetchall() == [
            (1, 999999999999999999, 1, 12345678912)]
        assert api_db.execute('SELECT DISTINCT volume FROM bars ORDER BY volume').fetchall() == [
            (0,), (1234567891,), (999999999999999999,)]
        for stamp in ('2024-01-02T07:00:30Z', '2024-01-02T25:00:00Z'):
            api_db.execute("INSERT INTO bars(provider,symbol,feed,adjustment,timeframe,currency,asof,timestamp,open,high,low,close,volume)"
                           " VALUES('alpaca','SYNTHA','sip','raw','1Day','USD','2024-01-03',?,1,1,1,1,0)", (stamp,))
        api_db.close()
        run(BIN / 'test_storage', api, 'interior-label')
        assert cli('--help')[0].startswith('Usage:')
        cli('init', '--db', db, '--db', db, status=2)
        assert cli('init', '--db', db)[0] == 'schema_version=1'
        assert db.stat().st_mode & 0o777 == 0o600
        assert cli('init', '--db', db)[0] == 'schema_version=1'
        assert cli('summary', '--db', db)[0] == 'datasets=0 bars=0 series=0 symbols=0'
        dataset_root = tmp / 'collector'
        dataset_root.mkdir(mode=0o700)
        (dataset_root / 'into-checkout').symlink_to(ROOT, target_is_directory=True)
        (dataset_root / 'resolved').mkdir(mode=0o700)
        (dataset_root / 'outside-link').symlink_to(dataset_root / 'resolved', target_is_directory=True)
        paths = run(BIN / 'test_alpaca', dataset_root).stdout.splitlines()
        original = Path(paths[0])
        snapshot = {p.relative_to(original): (p.read_bytes(), p.stat().st_mtime_ns)
                    for p in original.rglob('*') if p.is_file()}
        test_imports(tmp, original, db)
        test_paths(tmp, db)
        test_large_manifest(tmp)
        assert {p.relative_to(original): (p.read_bytes(), p.stat().st_mtime_ns)
                for p in original.rglob('*') if p.is_file()} == snapshot
    print('SQLite dependency, Ada API, and offline storage integration checks passed')


if __name__ == '__main__':
    main()