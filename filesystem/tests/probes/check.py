# SPDX-License-Identifier: Apache-2.0
import os
from pathlib import Path
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory

candidate, executable = sys.argv[1:]
assert os.geteuid() != 0, 'EACCES controls require an unprivileged user'

with TemporaryDirectory(prefix='market-fs-probe-', dir='/tmp') as scratch:
    root = Path(scratch)
    (root / 'private').mkdir(mode=0o700)
    (root / 'alias').symlink_to('private')
    (root / 'dangling').symlink_to('missing')
    (root / 'blocked').mkdir(mode=0o700)
    (root / 'blocked/hidden').touch()
    (root / 'blocked').chmod(0)
    (root / 'original').touch(mode=0o600)
    (root / 'original').chmod(0o600)
    (root / 'hardlink').hardlink_to(root / 'original')
    (root / 'source').mkdir()
    (root / 'source/payload').touch()
    (root / 'target').mkdir()
    (root / 'cleanup').mkdir()
    (root / 'cleanup/entry').touch()
    try:
        result = subprocess.run([str(Path(executable).resolve())], cwd=root, check=True,
                                capture_output=True, text=True, umask=0)
        mode = lambda path: stat.S_IMODE((root / path).stat().st_mode)
        if candidate == 'standard':
            assert mode('ada-dir') == 0o777 and mode('gnat-exclusive') == 0o666
            assert (root / 'binary').read_bytes() == b'\0\n\xff'
            assert (root / 'private').is_dir() and not (root / 'cleanup').exists()
        else:
            assert int(result.stdout.split('owner=')[1].splitlines()[0]) == os.geteuid()
            assert mode(candidate + '-exclusive') == 0o600
            if candidate != 'utilada':
                assert mode(candidate + '-private') == 0o700
        if candidate == 'gnatcoll':
            assert mode('gnatcoll-dir') == 0o766
        else:
            assert (root / 'target/payload').is_file() and not (root / 'source').exists()
        print(candidate + ': qualification passed')
    except subprocess.CalledProcessError as exc:
        print(exc.stdout, exc.stderr, file=sys.stderr)
        raise
    finally:
        (root / 'blocked').chmod(0o700)