# SPDX-License-Identifier: Apache-2.0
"""Compiled native minute mutants. A timeout, crash or compiler error fails the campaign."""
from pathlib import Path
import shutil
import subprocess
import tempfile

MAIN = 'test_optimization_minute_parallel'
ACCOUNT = 'test_sweep_allocation'
CASES = [
    ('capacity', 'Execution.Capacity / Cost', 'Max_Workers', 'worker count'),
    ('effective workers', 'Run_Parallel (Item, Item.Wall.Effective_Workers);',
     'Run_Parallel (Item, Item.Wall.Effective_Workers + 1);', 'worker count'),
    # Repeat row 1 once on one task, not a concurrent write to the same completion.
    ('duplicate', 'Dispatch.Claim (Ordinal);', '''Dispatch.Claim (Ordinal);
  if Workers = 1 and Ordinal = 3 then
     declare Copy : constant Candidate := Item.Data.Element (1); Extra : Outcome; T : Timings;
     begin Execute_Row (Copy, Item.Replay_Hash, Extra, T); end;
  end if;''', 'execution ordinal=3 cause=ADA.ASSERTIONS.ASSERTION_ERROR'),
    ('skipped', 'Next > Ready', 'Next >= Ready', 'execution ordinal=6 cause=TASKING_ERROR'),
    ('excluded', 'Ordinal := Work (Next);', 'Ordinal := Next;', 'execution ordinal=2 cause=ADA.ASSERTIONS.ASSERTION_ERROR'),
    ('early factory', '                  if Admitted then', '''if Admitted and Ordinal = 3 then
       declare
          Early : constant P.Result := Run_One (Item.Data.Element (1).Settings, Settings);
       begin null; end; end if; if Admitted then''', 'early factory'),
    ('funding', 'Run_One (Row.Settings, Settings)', '''Run_One (Row.Settings, (Settings with delta Starting_Capital =>
     (if Execution.Workers > 0 and Row.Ordinal > 1 then 10_500_000_000 else Settings.Starting_Capital)))''', 'ordered assembly'),
    ('account', 'return P.Run_With_Account (Input, Self, Finance);',
     'return P.Run (Input, Self, Finance);', 'ACCOUNT_FEEDBACK_REQUIRED'),
    ('propagation', 'if Cause /= Null_Id then', 'if False then', 'propagation'),
    ('lowest', 'Ordinal < First_Failed', 'First_Cause = Null_Id', 'lowest failure'),
    ('close claims', 'First_Cause /= Null_Id or else Next', 'Next', 'dispatch closed'),
    ('capture', 'Item.Evidence (Ordinal).Move (Done.Curve);', 'null;', 'capture'),
    ('policy', 'Frame (Definition, Finance);', "Frame (Definition, Finance); Frame (Definition, Execution.Workers'Image);", 'policy identity'),
]



def run(root):
    for name in ('gpr', 'src', 'backtest', 'storage/interface', 'replay/src', 'strategies/src',
                 'sync/planner', 'filesystem', 'optimization', 'examples/ada', 'indicators/src'):
        shutil.copytree(name, root/name)
    body = root/'optimization/src/market-optimization-intraday_sweeps.adb'
    source = body.read_text()

    def test(program=MAIN, *args, reason=None):
        project = 'optimization_minute_tests' if program == ACCOUNT else 'optimization_tests'
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', f'optimization/tests/{project}.gpr',
                        program+'.adb'], cwd=root, check=True)
        p = subprocess.run(['build/bin/'+program, *args], cwd=root, capture_output=True, text=True, timeout=30)
        if reason:
            assert p.returncode > 0 and reason in p.stderr, (reason, p.stderr)
        else:
            p.check_returncode()
            if args:
                assert 'injection recovered' in p.stdout

    test()
    test(ACCOUNT)
    for name, old, new, reason in CASES:
        assert source.count(old) == 1, name
        body.write_text(source.replace(old, new))
        test(ACCOUNT if name == 'account' else MAIN, reason=reason)
        print(name, 'detected:', reason, flush=True)
    # Use actual completion order. Reverse_Order blocks row 1 until row 3
    # is published, so this never depends on task scheduling or timestamps.
    ordered = source.replace('Ready : Natural := 0;', """Ready : Natural := 0;
      Arrival : Work_List (1 .. Size);
      Published : Natural := 0;""").replace('protected Dispatch is', '''protected Dispatch is
            procedure Record_Row (N : Positive);''').replace('protected body Dispatch is', '''protected body Dispatch is
            procedure Record_Row (N : Positive) is
            begin
               Published := Published + 1;
               Arrival (Published) := N;
            end Record_Row;''').replace('Run_Data (Ordinal).Completed := True;',
                'Run_Data (Ordinal).Completed := True; Dispatch.Record_Row (Ordinal);')
    ordered = ordered.replace('Joined_At := Stamp;', '''Joined_At := Stamp;
         if Published = Ready then
            for J in reverse 1 .. Ready loop
               Arrival (Work (J)) := Arrival (J);
            end loop;
         end if;''')
    body.write_text(ordered.replace('Row.Result := Done.Result;', 'Row.Result := Run_Data (Arrival (Ordinal)).Result;'))
    test(reason='ordered assembly')
    print('completion assembly detected', flush=True)
    body.write_text(ordered.replace('Frame (Results, Row.Result.Identity);', '''Frame (Results,
      (if Execution.Workers = 0 then Row.Result.Identity else Item.Data.Element (Arrival (Row.Ordinal)).Result.Identity));'''))
    test(reason='ordered identity')
    print('completion hashing detected', flush=True)
    for stage, marker, condition in [
        ('trace', 'H.Update (Trace_Hash, Bytes);', 'Row.Ordinal = 3'),
        ('summary', 'Result := (True, P.Summary', 'Row.Ordinal = 3'),
        ('partial capture', 'Curve.Append', 'Row.Ordinal = 3 and I = 4'),
        ('publication', 'Run_Data (Ordinal).Completed := True;', 'Ordinal = 3')]:
        assert source.count(marker) == 1
        body.write_text(source.replace(marker, f'if Execution.Workers = 2 and then ({condition}) then raise Constraint_Error; end if; {marker}'))
        test(MAIN, 'inject')
        print(stage, 'recovered', flush=True)
    body.write_text(source)
    # Instrument only the disposable engine. A second allocation on the same
    # task before Finalize, or a second release, must fail the clean run.
    ledger = root/'backtest/src/market-backtest-intraday-portfolios.adb'
    original = ledger.read_text()
    ledger.write_text('with Ada.Task_Attributes;\n' + original.replace(
        '   procedure Free is new', '   package Live is new Ada.Task_Attributes (Boolean, False);\n   procedure Free is new'
    ).replace('Item.Data := new Result_Data', 'pragma Assert (not Live.Value); Live.Set_Value (True); Item.Data := new Result_Data'
    ).replace('      Free (Item.Data);', '''      if Item.Data /= null then
         pragma Assert (Live.Value);
         Live.Set_Value (False);
      end if;
      Free (Item.Data);'''))
    test()
    ledger.write_text(original)
    test()
    test(ACCOUNT)
    print('clean controls passed')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        run(Path(directory))
