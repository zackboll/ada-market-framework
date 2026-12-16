# SPDX-License-Identifier: Apache-2.0
"""No thresholds. Linux peak RSS via /proc/self/status, Ada elapsed times via Real_Time."""
from test_minutes import (BASE, BIN, ENV, INSERT, MIN, SYMBOL, fixture, invoke, label, row,
                          stamp, steps, transport)
from datetime import timedelta
from pathlib import Path
import sqlite3
import subprocess
import tempfile


def run(root, mode, snapshot, data=''):
    result = subprocess.run([BIN/'minute_probe', mode, root/'db', root/'config', snapshot],
                            input=data, env=ENV, capture_output=True, text=True, check=True, timeout=180)
    metrics = {k:v for k,*v in map(str.split, result.stdout.splitlines())}
    return metrics, int(metrics.get('VmHWM:', [0])[0])


def workload(n, shape, symbols):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        db = root/'db'
        invoke('market-storage','init','--db',db)
        series = [SYMBOL, 'SYNTHB', 'SYNTHC','SYNTHD'][:symbols]
        spans = [(BASE+timedelta(days=i//390), min(390,n//symbols-i)) for i in range(0,n//symbols,390)]
        fixture(root, spans, series, max_query_rows=256, min_request_interval_milliseconds=0)
        con = sqlite3.connect(db)
        sql = ('select timestamp from bars where provider=? and symbol=? and feed=? and adjustment=? and '
               'timeframe=? and currency=? and asof=? and timestamp between ? and ? order by timestamp limit ?')
        plan = con.execute('explain query plan '+sql, [None]*10).fetchall()
        assert len(plan)==1 and 'SEARCH bars USING COVERING INDEX' in plan[0][-1], plan
        if n == 390 and shape == 'empty':
            print(plan[0][-1])
        def rows():
            for sym in series:
                for a,count in spans:
                    for i in range(count):
                        if shape=='sparse' and 50 <= i < 60 or shape=='fragmented' and i%2:
                            continue
                        yield row(stamp(a+i*MIN),sym)
        if shape != 'empty':
            with con:
                con.executemany(INSERT, rows())
        observed, = con.execute('select count(*) from bars').fetchone()
        con.close()
        result,rss = run(root,'bench','2035-01-01T00:00:00Z')
        if shape=='fragmented' and n>20000:
            assert 'reject' in result
            print(n,shape,symbols,len(spans),observed,'rejected at window ceiling',*result['reject'],rss,db.stat().st_size,flush=True)
            return
        scheduled,existing,missing,deferred,gaps,queries,read = map(int,result['counts'])
        assert (scheduled,existing,missing,deferred,read)==(n,observed,n-observed,0,observed)
        # Logical payload, excluding container capacity, allocated key strings and runtime.
        workspace = gaps*int(result['gap_bytes'][0])+len(spans)*50
        print(n,shape,symbols,len(spans),observed,queries,read,gaps,*result['plan'],*result['recheck'],
              workspace,rss,db.stat().st_size,flush=True)


def acquisition():
    with tempfile.TemporaryDirectory() as tmp:
        root=Path(tmp)
        invoke('market-storage','init','--db',root/'db')
        fixture(root,[(BASE,390)],max_minutes_per_window=130)
        script=steps(*(transport(i,i+129,range(i,i+130),at=i/260) for i in range(0,390,130)))
        first,_=run(root,'sync',label(400),script)
        again,_=run(root,'sync',label(400),steps())
        assert first['result']==['COMPLETE','NONE','3','3','0','3','390','0','TRUE','3'], first
        assert again['result'][0]=='NO_WORK' and again['result'][-1]=='0'
        print('390 bars, 3 real archives: bars/s',390/float(first['sync'][0]),'repeat s',*again['sync'],flush=True)


if __name__=='__main__':
    print('scheduled shape symbols sessions observed queries rows windows plan_s recheck_s payload_B rss_KiB db_B')
    acquisition()
    for size in [390,1950,9750,100000,1000000]:
        for kind in ['empty','full','sparse','fragmented']:
            workload(size,kind, 2 if size<100000 and kind=='sparse' else 4 if size>=100000 else 1)
