# MARKET-DOC-034 — Research tutorials from data to validation

Two tutorials follow one dataset through all eleven steps, from the CSV file to
a statement about how far to trust the result:
[daily](../tutorial-daily.md) and [minute](../tutorial-minute.md).

**Why new programs.** The 38 existing examples each show one library, most
of them with a few bars made in memory. None showed how the output of one step
becomes the input of the next, and none carried one dataset from SQLite to
validation. Two programs fill that gap; the tutorials link the existing
examples for detail.

| Program | Data | What it adds |
| --- | --- | --- |
| [`example_daily_research`](../../examples/ada/example_daily_research.adb) | [`tutorial_daily.csv`](../../examples/data/tutorial_daily.csv): 2 symbols, 90 weekdays, 179 bars, one missing | Next-day fills, a missing observation, passive comparison, independent and continuous tests |
| [`example_minute_research`](../../examples/ada/example_minute_research.adb) | [`tutorial_minute.csv`](../../examples/data/tutorial_minute.csv): 1 symbol, 12 sessions of 30 minutes, 359 bars, one missing | A calendar of minutes, availability at the minute's end, ending each day without a position |

- **Deterministic.** [`generate.py`](../../examples/data/generate.py) writes the
  datasets from fixed seeds. `make test-examples-storage` compares the files with
  the script and each program's output with the expected file, in two runs.
  The programs do not use the host's time zone.
- **The profits mean nothing.** The series are constructed with trends, and
  their construction was adjusted while the tutorials were written, so that
  each step has something to show. The tutorials say this and what else is weak:
  short tests, a bootstrap interval that includes losses, and winners that
  change when costs change.
- **Verbatim.** Every excerpt and every output in a tutorial is checked against
  its program ([MARKET-DOC-037](MARKET-DOC-037.md)).
