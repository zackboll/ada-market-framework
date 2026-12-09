# SPDX-License-Identifier: Apache-2.0
import os
from pathlib import Path
import selectors
import shutil
import sqlite3
import stat
import subprocess
from contextlib import ExitStack
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / 'build/bin'
ENV = {k: v for k, v in os.environ.items() if k not in (
    'APCA_API_KEY_ID', 'APCA_API_SECRET_KEY', 'SSLKEYLOGFILE', 'LD_PRELOAD')}


def run(*args, status=0, cwd=ROOT, env=ENV, umask=0):
    result = subprocess.run(args, cwd=cwd, env=env, umask=umask, text=True,
                            capture_output=True, timeout=30)
    assert result.returncode == status, (args, result.returncode, result.stdout, result.stderr)
    return result.stdout.strip(), result.stderr.strip()


def fs(*args, **kw):
    return run(BIN / 'test_filesystem', *args, **kw)[0]


def db(op, path, **kw):
    return run(BIN / 'market-storage', op, '--db', path, **kw)


def mode(path):
    return stat.S_IMODE(path.stat().st_mode)


def paths(root):
    assert fs('resolve', '////') == '/'
    assert fs('resolve', '././', cwd=root) == str(root)
    assert fs('mkdirs', 'new//child///', cwd=root, umask=0o777) == str(root / 'new/child')
    assert [mode(root / name) for name in ('new', 'new/child')] == [0o700, 0o700]
    fs('mkdirs', root / 'new/child')
    fs('private', root / 'new/child')
    assert fs('resolve', root / 'new/../new/./child') == str(root / 'new/child')
    alias = root / 'alias'
    alias.symlink_to(root / 'new/child')
    assert fs('resolve', alias / '..') == str(root / 'new')
    assert fs('mkdirs', alias / 'under') == str(root / 'new/child/under')

    repo, linked = root / 'repo', root / 'linked'
    git = ('git', '-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgSign=false',
           '-c', 'user.name=Synthetic', '-c', 'user.email=test@example.invalid')
    git_env = ENV | {'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': '/dev/null'}
    run(*git, 'init', '-q', '--template=', repo, env=git_env)
    run(*git, '-C', repo, 'commit', '-qm', 'synthetic', '--allow-empty', env=git_env)
    run(*git, '-C', repo, 'worktree', 'add', '-q', '--detach', linked, env=git_env)
    for checkout in (repo, linked):
        into = root / ('into-' + checkout.name)
        into.symlink_to(checkout)
        (checkout / 'out').symlink_to(root / 'new')
        for bad in (checkout / 'bad', into / 'bad', checkout / 'out/bad',
                    str(into) + '/../bad', str(checkout) + '/../bad'):
            fs('mkdirs', bad, status=2)
        for bad in (checkout, into, checkout / 'out'):
            assert db('init', bad / 'forbidden.db', status=1)[1].endswith('unsafe_database_path')
        assert not (checkout / 'bad').exists() and not (checkout / 'forbidden.db').exists()
    assert not (root / 'bad').exists() and not (root / 'new/bad').exists()
    (root / 'new/child/.git').symlink_to(root / 'missing-marker')
    fs('resolve', alias, status=2)
    (root / 'new/child/.git').unlink()
    dangling = root / 'dangling'
    dangling.symlink_to(root / 'missing-target')
    assert fs('inspect', dangling) == 'UNSAFE'
    fs('mkdirs', dangling / 'child', status=3)
    for bad in ('uncreated/../escape', 'uncreated/./escape', 'uncreated/.git/escape',
                'uncreated/' + 'b' * 256, 'uncreated/' + 'a' * 4096, ''):
        fs('mkdirs', bad, cwd=root, status=2)
    long_base = str(root / 'uncreated')
    while len(long_base) < 4060:
        long_base += '/' + 'a' * min(255, 4060 - len(long_base) - 1)
    fs('mkdirs', long_base, status=2)
    fs('nul', root / 'uncreated', status=2)
    assert not (root / 'uncreated').exists()

    public = root / 'public'
    public.mkdir(mode=0o755)
    fs('private', public, status=2)
    public.chmod(0)
    if os.geteuid() != 0:
        fs('mkdirs', public / 'no', status=3)
        fs('inspect', public / 'file', status=3)
    public.chmod(0o700)
    if os.geteuid() == 0:
        os.chown(public, 1, -1)
        try:
            fs('private', public, status=2)
            assert db('init', public / 'wrong-owner.db', status=1)[1].endswith('unsafe_database_path')
            wrong = root / 'wrong-owner-file'
            db('init', wrong)
            os.chown(wrong, 1, -1)
            assert fs('inspect', wrong) == 'UNSAFE'
            assert db('summary', wrong, status=1)[1].endswith('unsafe_database_path')
        finally:
            os.chown(public, 0, -1)
    else:
        print('Foreign ownership needs root (run this suite in an isolated root container).')


def publication(root):
    temp = Path(fs('temporary', root / '.incomplete-XXXXXX', umask=0o777))
    assert mode(temp) == 0o700
    (temp / 'payload').write_bytes(b'complete')
    dest = root / 'run-first'
    fs('rename', temp, dest)
    assert not temp.exists() and (dest / 'payload').read_bytes() == b'complete'
    for populated in (False, True):
        collision = root / f'run-collision-{populated}'
        collision.mkdir()
        if populated:
            (collision / 'previous').write_bytes(b'preserve')
        before = collision.stat().st_ino, tuple(collision.iterdir())
        source = Path(fs('temporary', root / '.incomplete-XXXXXX'))
        fs('rename', source, collision, status=4)
        assert source.is_dir() and before == (collision.stat().st_ino, tuple(collision.iterdir()))
        if populated:
            assert (collision / 'previous').read_bytes() == b'preserve'
    sources = [Path(fs('temporary', root / '.incomplete-XXXXXX')) for _ in range(6)]
    assert len(set(sources)) == len(sources)
    target = root / 'run-race'
    for n, source in enumerate(sources):
        (source / 'payload').write_text(str(n))
    with ExitStack() as cleanup:
        children = []
        for source in sources:
            child = subprocess.Popen((BIN / 'test_filesystem', 'race', source, target), env=ENV,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            cleanup.callback(stop, child)
            expect_line(child, b'ready')
            children.append(child)
        for child in children:
            child.stdin.write(b'go\n')
            child.stdin.flush()
        codes = [child.wait(timeout=10) for child in children]
    assert sorted(codes) == [0, 4, 4, 4, 4, 4]
    assert (target / 'payload').read_text() == str(codes.index(0))
    assert (dest / 'payload').read_bytes() == b'complete'

    collector = root / 'collector'
    collector.mkdir(mode=0o700)
    (collector / 'into-checkout').symlink_to(ROOT)
    (collector / 'resolved').mkdir(mode=0o700)
    (collector / 'outside-link').symlink_to(collector / 'resolved')
    out, _ = run(BIN / 'test_alpaca', collector, env=ENV | {'TZ': 'America/New_York'})
    archives = [Path(p) for p in out.splitlines()]
    assert len(archives) == len(set(archives)) == 10
    assert all(mode(p) == mode(p / 'raw') == 0o700 for p in archives)
    assert not list(collector.rglob('.incomplete-*'))
    assert not list((collector / 'failures').iterdir())
    assert len(list((collector / 'collision').glob('run-*'))) == 1
    assert not list(next((collector / 'collision').glob('run-*')).iterdir())
    populated = list((collector / 'populated').glob('run-*'))
    assert len(populated) == 1 and [p.name for p in populated[0].iterdir()] == ['previous']
    assert (populated[0] / 'previous').read_text() == 'previous archive\n'
    target_db = root / 'imported.db'
    db('init', target_db)
    assert 'disposition=imported' in run(BIN / 'market-storage', 'import', '--db', target_db,
                                        '--dataset', archives[0])[0]


def storage(root):
    path = root / 'sqlite.db'
    db('summary', path, status=1)
    assert not path.exists()
    db('init', path.name, cwd=root, umask=0o777)
    assert mode(path) == 0o600
    before = path.stat().st_ino, path.read_bytes(), path.stat().st_mtime_ns
    db('init', path)
    assert before == (path.stat().st_ino, path.read_bytes(), path.stat().st_mtime_ns)
    link = root / 'db-link'
    link.symlink_to(path)
    db('init', link, status=1)
    link.unlink()
    link.hardlink_to(path)
    db('init', path, status=1)
    link.unlink()
    for suffix in ('-journal', '-wal', '-shm'):
        side = Path(str(path) + suffix)
        side.symlink_to(root / 'absent')
        db('summary', path, status=1)
        assert side.is_symlink()
        side.unlink()
    foreign = root / 'foreign.db'
    with sqlite3.connect(foreign) as con:
        con.execute('CREATE TABLE foreign_table (x)')
    con.close()
    wal = root / 'wal.db'
    shutil.copyfile(path, wal)
    with sqlite3.connect(wal) as con:
        assert con.execute('PRAGMA journal_mode=WAL').fetchone() == ('wal',)
    con.close()
    for other in (foreign, wal):
        other.chmod(0o600)
        snapshot = other.read_bytes(), other.stat().st_mtime_ns, set(root.iterdir())
        db('summary', other, status=1)
        err = db('init', other, status=1)[1]
        assert err.endswith('invalid_or_unsupported_database')
        assert snapshot == (other.read_bytes(), other.stat().st_mtime_ns, set(root.iterdir()))

    faults = ENV | {'LD_PRELOAD': str(ROOT / 'build/obj/filesystem_tests/faults.so')}
    failed = root / 'failed.db'
    db('init', failed, status=1, env=faults | {'MARKET_TEST_FS_FCHMOD': '1'})
    assert not failed.exists()
    winner = root / 'winner.db'
    shutil.copyfile(path, winner)
    winner.chmod(0o600)
    inode = winner.stat().st_ino
    db('init', failed, env=faults | {'MARKET_TEST_FS_PATH': str(failed), 'MARKET_TEST_FS_WINNER': str(winner)})
    assert not winner.exists() and failed.stat().st_ino == inode and failed.read_bytes() == before[1]


def expect_line(child, expected):
    with selectors.DefaultSelector() as selector:
        selector.register(child.stdout, selectors.EVENT_READ)
        assert selector.select(timeout=10), expected
        assert child.stdout.readline().strip() == expected


def stop(child):
    if child.poll() is None:
        child.kill()
    child.communicate(timeout=10)


def locking(root):
    path = root / 'locks.db'
    unrelated = root / 'unrelated.db'
    con = sqlite3.connect(unrelated)
    try:
        con.execute('CREATE TABLE unrelated (x)')
    finally:
        con.close()
    unrelated.chmod(0o600)
    child = subprocess.Popen((BIN / 'test_storage_lock', path, unrelated), stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, env=ENV)
    try:
        for expected in (b'locked', b'opened', b'closed', b'unlocked'):
            expect_line(child, expected)
            # Python's SQLite connection lives in an independent process.
            con = sqlite3.connect(path, timeout=0)
            try:
                con.execute('BEGIN IMMEDIATE')
            except sqlite3.OperationalError as exc:
                assert exc.sqlite_errorcode == sqlite3.SQLITE_BUSY and expected != b'unlocked'
            else:
                assert expected == b'unlocked', 'same-process open/close released SQLite locks'
                con.rollback()
            finally:
                con.close()
            if expected != b'unlocked':
                child.stdin.write(b'continue\n')
                child.stdin.flush()
        assert child.wait(timeout=10) == 0 and mode(path) == 0o600
    finally:
        stop(child)


with TemporaryDirectory(prefix='market-filesystem-', dir='/tmp') as tmp:
    for test in (paths, publication, storage, locking):
        base = Path(tmp) / test.__name__
        base.mkdir(mode=0o700)
        test(base)
        print(f'Filesystem {test.__name__}: passed')