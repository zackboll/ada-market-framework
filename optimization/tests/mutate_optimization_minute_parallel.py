# SPDX-License-Identifier: Apache-2.0
"""Compiled native minute mutants. A timeout, crash or compiler error fails the campaign."""
from pathlib import Path
import os
import resource
import shutil
import subprocess
import tempfile

MAIN = 'test_optimization_minute_parallel'
ACCOUNT = 'test_sweep_allocation'
CASES = [
    ('capacity', 'Execution.Capacity / Cost', 'Max_Workers', 'worker count'),
    ('effective workers', 'Run_Parallel (Item, Item.Pool.Effective_Workers);',
     'Run_Parallel (Item, Item.Pool.Effective_Workers + 1);', 'worker count'),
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


def bounded():
    resource.setrlimit(resource.RLIMIT_AS, (128 * 1024**2,) * 2)


# Only linked into the disposable fault builds. Bracket each reserve on its
# own thread, then follow that exact backing allocation across Vector.Move.
TRACKER = r'''
#include <assert.h>
#include <stdlib.h>
static _Thread_local int reserving;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static void *curve[7];
static int allocated, released;
extern void *__real___gnat_malloc(size_t);
extern void __real___gnat_free(void *);
void reserve_row(int row) { reserving = row; }
void *__wrap___gnat_malloc(size_t size) {
    void *p = __real___gnat_malloc(size);
    if (reserving) {
        pthread_mutex_lock(&lock);
        assert(reserving <= 6 && p && !curve[reserving]);
        curve[reserving] = p;
        ++allocated;
        pthread_mutex_unlock(&lock);
    }
    return p;
}
void __wrap___gnat_free(void *p) {
    pthread_mutex_lock(&lock);
    for (int i = 1; p && i <= 6; ++i)
        if (curve[i] == p) {
            curve[i] = NULL;
            ++released;
        }
    pthread_mutex_unlock(&lock);
    __real___gnat_free(p);
}
/* The caller checks only after join. Bit positions are raw ordinals. */
void check_curves(int mask, int finish) {
    int live = 0;
    for (int i = 1; i <= 6; ++i)
        if (curve[i]) live |= 1 << i;
    assert(live == mask && allocated > 0);
    if (mask) assert(allocated == 5);
    if (finish) {
        assert(allocated == released);
        allocated = released = 0;
    }
}
'''


def campaign(root, body, source, test):
    tests = root/'optimization/tests'
    wrapper = tests/'worker_faults.c'
    project = tests/'optimization_tests.gpr'
    driver = tests/(MAIN+'.adb')
    originals = {p: p.read_text() for p in (wrapper, project, driver)}
    wrapper.write_text(originals[wrapper] + TRACKER)
    project.write_text(originals[project].replace('-Wl,--wrap=pthread_create',
        '-Wl,--wrap=pthread_create,--wrap=__gnat_malloc,--wrap=__gnat_free'))
    check = '''   procedure Check_Curves (Mask, Finish : Integer)
     with Import, Convention => C, External_Name => "check_curves";
'''
    driver.write_text(originals[driver].replace('   procedure Arm', check + '   procedure Arm').replace(
        '         Check (3, 21, 3);', '         Check_Curves (0, 1);\n         Check (3, 21, 3);'))
    tracked = source.replace('   package P renames', check + '''   procedure Reserve_Row (Ordinal : Integer)
     with Import, Convention => C, External_Name => "reserve_row";
   package P renames''').replace('               Curve.Reserve_Capacity', '''               if Execution.Workers = 2 then Reserve_Row (Row.Ordinal); end if;
               Curve.Reserve_Capacity''').replace('               for I in 1 .. P.Release_Count', '''               Reserve_Row (0);
               for I in 1 .. P.Release_Count''')
    # After freeing completions only already moved buffers may remain. After
    # unwinding the limited return object the driver must find none at all.
    for stage, marker, condition, ordinal, mask in [
        ('trace', 'H.Update (Trace_Hash, Bytes);', 'Row.Ordinal = 3', 3, 0),
        ('summary', 'Result := (True, P.Summary', 'Row.Ordinal = 3', 3, 0),
        ('partial capture', 'Curve.Append', 'Row.Ordinal = 3 and I = 4', 3, 0),
        ('publication', 'Run_Data (Ordinal).Completed := True;', 'Ordinal = 3', 3, 0),
        ('one move', 'Accumulate (Item.Timing, Done.Timing);', 'Ordinal = 1', 1, 2),
        ('three moves', 'Accumulate (Item.Timing, Done.Timing);', 'Ordinal = 4', 4, 26)]:
        assert tracked.count(marker) == 1
        fault = f'if Execution.Workers = 2 and then ({condition}) then raise Constraint_Error with "private"; end if; '
        variant = tracked.replace(marker, fault + marker).replace(
            '            Free (Run_Data);\n            raise;',
            f'            Free (Run_Data);\n            Check_Curves ({mask}, 0);\n            raise;')
        assert f'Check_Curves ({mask}, 0);' in variant
        body.write_text(variant)
        test(MAIN, 'inject', '1000', str(ordinal))
        print(stage, '1000 bounded parallel rejections and recoveries passed', flush=True)
    for path, text in originals.items():
        path.write_text(text)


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
        p = subprocess.run(['build/bin/'+program, *args], cwd=root, capture_output=True, text=True,
                           timeout=180 if args else 30, preexec_fn=bounded if args else None,
                           env=dict(os.environ, MALLOC_ARENA_MAX='2') if args else None)
        if reason:
            assert p.returncode > 0 and reason in p.stderr, (reason, p.stderr)
        else:
            if p.returncode:
                raise RuntimeError((p.returncode, p.stderr))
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
    campaign(root, body, source, test)
    body.write_text(source)
    # Instrument only the disposable engine. A second allocation on the same
    # task before Finalize, or a second release, must fail the clean run.
    ledger = root/'backtest/src/market-backtest-intraday-portfolios.adb'
    original = ledger.read_text()
    for anchor in ('   procedure Free is new', 'Item.Data := new Result_Data', '      Free (Item.Data);'):
        assert original.count(anchor) == 1, anchor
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
