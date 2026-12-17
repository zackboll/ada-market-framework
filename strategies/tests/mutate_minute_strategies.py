# SPDX-License-Identifier: Apache-2.0
"""Run only isolated, compiled mutants of committed HEAD, never the checkout."""
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path


# Each tuple names one runtime assertion, not just a nonzero exit status.
RUN = 'market-strategies-intraday-runner.adb'
SET = 'market-strategies-intraday.adb'
HOOK = 'On_Release (Self, Batch, Decisions);'
FAULTS = [
    (RUN, HOOK, 'if (for some I in 1 .. Replay.Intraday.Series_Count (Batch) => '
     'Replay.Intraday.Available (Batch, I)) then ' + HOOK + ' end if;', 'callback'),
    (RUN, 'Consume (Published);', 'if Index > 0 then Consume (Published); end if;', 'empty'),
    (SET, 'Info.Stage = Replay.Warm_Up', 'False', 'WARM'),
    (SET, 'not Replay.Intraday.Available (Batch, Slot)', 'False', 'MISSING'),
    (SET, 'Key /= Replay.Intraday.Key_At (Batch, Slot)', 'False', 'WRONG_SOURCE'),
    (SET, 'Decisions.Fault := Duplicate_Target;', 'Decisions.Items (Slot) := (True, Target);', 'DUPLICATE'),
    (SET, 'Target > Decisions.Ceiling', 'False', 'EXCESS'),
    (RUN, 'Check (Decisions);', 'Decisions.Fault := None;', 'CAUGHT'),
    # Record actual insertion order in the mutant (not a reversal of slot order).
    (RUN, 'for Slot in 1 .. Replay.Intraday.Series_Count (Batch) loop',
     'for P in 1 .. Decisions.Count loop declare Slot : constant Positive := Decisions.Order (P); begin', 'order'),
    (RUN, 'Field (Batch.Info.Label);', '', 'label'),
    (RUN, 'Field (Batch.Info.Available_At);', '', 'availability'),
    (RUN, 'when others => null; --  Preserve the original failure.', 'when others => raise;', 'DOUBLE_ERROR'),
    (RUN, HOOK, 'if not Evaluating and Info.Stage = Replay.Evaluation then Start (Self); '
     'Evaluating := True; end if; ' + HOOK, 'reset'),
    (RUN, 'Replay.Intraday.Current (Session).Occurred', 'False', 'stale'),
]


def replace(path, before, after):
    text = path.read_text()
    if text.count(before) != 1:
        raise RuntimeError((path, before))
    path.write_text(text.replace(before, after))


def trial(root, fault=None):
    # No external dependencies, and no shared ALIs, archives or executables.
    if (root / 'build').exists():
        shutil.rmtree(root / 'build')
    src = root / 'strategies/src'
    originals = {p: p.read_bytes() for p in src.glob('*.ad?')}
    try:
        if fault:
            name, before, after, check = fault
            replace(src / name, before, after)
            if check == 'reset':
                replace(src / RUN, 'Batch : aliased Replay.Intraday.Batch;',
                        'Batch : aliased Replay.Intraday.Batch; Evaluating : Boolean := False;')
            if check == 'order':
                spec = src / 'market-strategies-intraday.ads'
                replace(spec, '   type Decision_Set (Input',
                        '   type Slot_Order is array (1 .. Max_Intentions) of Positive;\n   type Decision_Set (Input')
                replace(spec, 'Items   : Proposals;', 'Items : Proposals; Order : Slot_Order;')
                replace(src / SET, 'Decisions.Count + 1;',
                        'Decisions.Count + 1; Decisions.Order (Decisions.Count) := Slot;')
                replace(src / RUN, 'end loop;\n                        Consume', 'end; end loop;\n                        Consume')
        subprocess.run(['gprbuild', '-p', '-j8', '-P', 'strategies/tests/minute_tests.gpr'],
                       cwd=root, check=True, stdout=subprocess.DEVNULL, timeout=120)
        p = subprocess.run(['build/bin/test_minute_strategies'], cwd=root, capture_output=True,
                           text=True, timeout=15)
        if fault:
            if p.returncode != 1 or p.stderr.strip() != 'raised PROGRAM_ERROR : minute:' + check:
                raise RuntimeError((check, p.returncode, p.stdout, p.stderr))
            print('compiled; detected', check, flush=True)
        else:
            p.check_returncode()
            print('clean control:', p.stdout.strip(), flush=True)
    finally:
        for path, data in originals.items():
            path.write_bytes(data)


if __name__ == '__main__':
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    print('mutation export', head, flush=True)
    with tempfile.TemporaryDirectory(prefix='minute-strategy-') as directory:
        root = Path(directory)
        with subprocess.Popen(['git', 'archive', head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as archive:
                archive.extractall(root, filter='data')
            if proc.wait():
                raise RuntimeError('export failed')
        trial(root)
        for fault in FAULTS:
            trial(root, fault)
        trial(root)
