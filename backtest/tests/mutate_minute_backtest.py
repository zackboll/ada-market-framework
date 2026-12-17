# SPDX-License-Identifier: Apache-2.0
"""Compiled controls in clean disposable exports; accept only the named diagnostic."""
from pathlib import Path
import subprocess
import tarfile
import tempfile

BODY = 'backtest/src/market-backtest-intraday.adb'
RUNNER = 'strategies/src/market-strategies-intraday-runner.adb'
TEST = 'backtest/tests/test_minute_backtest.adb'
CLOCK = 'M.Information (Next).Label <= Info.Available_At'
GUARD = 'Pending.Origin.Available_At >= Info.Label'
SET = 'Data.Holdings (Slot).Desired := (True, Origin, Intent.Target);'
# The fixture has a 60-second lag: the next label equals bar completion.
# Defeat the redundant chronology guard only for intentionally early fills.
FAULTS = [
    ('inclusive', 'strict', [(CLOCK, 'M.Information (Next).Label < Info.Available_At'), (GUARD, 'False')]),
    ('source', 'strict', [(CLOCK, 'Opened < Released'), ('or else Opened < Released then', 'or else False then'),
                          ('(Info, Opened);', '(Info, Positive\'Max (1, Opened));'), (GUARD, 'False')]),
    ('ignore-delay', 'strict', [(CLOCK, 'Opened <= Released + 1'), (GUARD, 'False')]),
    ('double-delay', 'strict', [(CLOCK, 'Opened <= Released + 3')]),
    # Delay only the opening tied with the second A proposal until after
    # that proposal is accepted. The fill must still use the first target.
    ('premature-replacement', 'replacement', [(CLOCK, CLOCK + ' and then not (Released = 2 and Opened = 4)'),
                                               (GUARD, 'False')]),
    ('tie-evidence', 'tie', [('(Info, Opened);', '(Info, (if Released = 2 then Opened - 1 else Opened));')]),
    ('close', 'price', [('Bars.Open_Price', 'Bars.Close_Price')]),
    ('stale-close', 'missing', [('else 0.0),\n                           Before',
        'elsif Pending.Present then 79.0 else 0.0),\n                           Before')]),
    ('discard', 'carry', [('P.Final := Pending.Target;', 'P.Final := Pending.Target; else P.Desired := (Present => False);')]),
    ('omit-flat', 'omission', [(':= [others => [others => Absent]];', ':= [others => [others => 0.0]];')]),
    ('skip-zero', 'zero', [(SET, 'if Intent.Target > 0.0 then ' + SET + ' end if;')]),
    ('redundant', 'redundant', [('constant Pending_Target := Unfulfilled (P);',
        'constant Pending_Target := (if Info.Sequence = 10 then P.Desired else Unfulfilled (P));')]),
    ('boundary', 'zero', [('Reconcile (M.Information (Next));',
        'if Opened = 6 then Data.Holdings (1).Final := 0.0; end if; Reconcile (M.Information (Next));')]),
    ('liquidate', 'eof', [("Accept_Batch'Access);", "Accept_Batch'Access); Data.Holdings (2).Final := 0.0;")]),
    ('precision', 'quantity', [('abs (Intent.Target - Row.Before)', 'abs (Intent.Target - Row.Before) + 0.00000001')]),
    ('origin', 'origin', [('(Sequence, Info.Label, Info.Available_At)', '(Sequence, Info.Available_At, Info.Available_At)')]),
    ('proposal-order', 'order', [("for Slot in Data.Holdings'Range loop\n                  declare",
        "for Slot in reverse Data.Holdings'Range loop\n                  declare")]),
    ('wire-price', 'wire-price', [("Field (Trim (Event.Price'Image));", '')]),
    ('wire-pending', 'wire-pending', [('Intent (Unfulfilled (P));', '')]),
    ('cleanup', 'cleanup', [(RUNNER, 'when others => null; --  Preserve the original failure.', 'when others => raise;')]),
]


def trial(head, fault=None, injection=None):
    with tempfile.TemporaryDirectory(prefix='minute-execution-') as directory:
        root = Path(directory)
        with subprocess.Popen(['git', 'archive', head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as archive:
                archive.extractall(root, filter='data')
            if proc.wait():
                raise RuntimeError('export failed')
        edits = fault[2] if fault else []
        if injection:
            # Exercise failures after Start in the execution and publication
            # paths without adding switches to either production package.
            edits = [(injection, 'if Released = 4 then raise Execution_Failure; end if; ' + injection),
                     (TEST, '   for Action in Bad_Start .. Caught loop', '''   if M.Totals (Input).Releases > 0 then
   declare
      Self : Rule;
   begin
      declare
         Item : constant X.Result := X.Run (Input'Access, Self, 5.0, X.Next_Eligible_Minute_Open);
      begin
         raise Program_Error with X.Replay_Digest (Item);
      end;
   exception
      when Market.Backtest.Execution_Failure =>
         Check (Self.Starts = 1 and Self.Finishes = 1 and Self.Outcome = S.Failed and Self.Calls = 4, "injected");
         Ada.Text_IO.Put_Line ("injection passed");
         return;
   end;
   end if;
   for Action in Bad_Start .. Caught loop''')]
        for edit in edits:
            path = root / (edit[0] if len(edit) == 3 else BODY)
            before, after = edit[-2:]
            text = path.read_text()
            if text.count(before) != 1:
                raise RuntimeError((fault, before))
            path.write_text(text.replace(before, after))
        subprocess.run(['gprbuild', '-p', '-j8', '-P', 'backtest/tests/execution_tests.gpr'], cwd=root,
                       check=True, timeout=150, stdout=subprocess.DEVNULL)
        p = subprocess.run(['build/bin/test_minute_backtest'], cwd=root, capture_output=True, text=True, timeout=15)
        if fault:
            if p.returncode != 1 or p.stderr.strip() != 'raised PROGRAM_ERROR : check:' + fault[1]:
                raise RuntimeError((fault, p.returncode, p.stdout, p.stderr))
            print('compiled; detected', fault[0], fault[1], flush=True)
        else:
            p.check_returncode()
            assert ('injection passed' if injection else 'concurrency passed') in p.stdout
            print('control', injection or 'clean', p.stdout.strip(), flush=True)


if __name__ == '__main__':
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    print('mutation export', head, flush=True)
    trial(head)
    for hook in ['Reconcile (M.Information (Next));', 'Data.Decisions (Released, Slot) := Intent.Target;']:
        trial(head, injection=hook)
    for fault in FAULTS:
        trial(head, fault)
    trial(head)
