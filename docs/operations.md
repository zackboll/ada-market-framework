# Operating local services

This page is the starting point for running the framework's programs: collecting data, keeping
it, showing it in a browser and recovering after a failure. Each section says what a program
needs and links the guide with the details. If something fails, use
[troubleshooting](troubleshooting.md).

Everything runs on one machine. The web programs listen on 127.0.0.1 only, and there is no
order submission anywhere.

## Which program for which job

| Job | Program | Guide |
| --- | --- | --- |
| Collect one bounded range | `market-alpaca` | [Intraday market data](intraday-market-data.md) for minutes, [README](https://github.com/zackboll/ada-market-framework/blob/main/README.md#collect-alpaca-historical-daily-bars) for the request file |
| Create, fill and query a database | `market-storage` | [Storage](storage.md) |
| Fill gaps on a schedule you control | `market-sync` | [Incremental collection](incremental-collection.md) |
| Collect without giving users the credentials | `market-data-service`, `market-data-request` | [Data access](data-access.md), [service installation](https://github.com/zackboll/ada-market-framework/blob/main/docs/deployment/marketdata-service.md) |
| Look at synthetic data | `market-server`, `market-terminal` | [Web architecture](web-architecture.md), [frontend](https://github.com/zackboll/ada-market-framework/blob/main/docs/frontend.md) |
| Look at stored bars and indicators | `market-history-server`, `market-history-terminal` | [Historical API](historical-api.md), [history terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/historical-terminal.md), [indicators](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicator-terminal.md) |
| Collect and import from a browser | `market-collection-terminal` | [Collection terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md), [synchronization](https://github.com/zackboll/ada-market-framework/blob/main/docs/synchronization-terminal.md) |
| Run one configured backtest | `market-backtest` | [Research runner](research-runner.md) |
| Run research from a browser | `market-backtest-terminal` | [Research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md), [research API](research-api.md) |

The guides with screenshots are on GitHub, because the published site cannot show images yet.

`alr build` builds the command-line programs, the service and the two servers without a user
interface. The four programs whose names end in `-terminal` also need Node.js while they are
built, but not when they run. Each has its own target, for example
`alr exec -- make build-history-terminal`.

## Try it without an account

These commands need no credentials and no provider:

```sh
alr build
alr exec -- make demo
alr exec -- make demo-reference-strategies
alr exec -- make test-examples-storage
./build/bin/market-server
```

The last one serves synthetic bars at http://127.0.0.1:8080 until you stop it. Ports 8080
(demo, history and collection programs) and 8081 (research) are defaults. Use `--port` to run two
programs that share one.

## From collection to research

```text
 request.json ─> market-alpaca ─> archive run-*  ─> market-storage import ─┐
 config.json  ─> market-sync   ─> archive run-*  ─> import in one step ────┤
 browser      ─> collection terminal ─> service ─> normalized import ──────┤
                                                                           v
                              market-storage query  <── private SQLite database
                              history terminal      <──        │
                              market-backtest, research terminal, your program
```

1. **Prepare private places.** Databases, archives and token files belong in directories that you
   own, with mode `0700`, outside every Git checkout. Set `umask 077` first. The programs refuse a
   Git checkout for all of them, and a directory that others can read for databases and tokens.
   They do **not** check the mode of an existing archive directory, so check it yourself; a missing
   one is created with mode `0700`. See [filesystem policy](filesystem.md).
2. **Create the database** with `market-storage init`.
3. **Plan before you collect.** `market-sync plan` reads the database and a calendar you supply. It
   lists what is missing and never contacts the provider.
4. **Collect.** Each successful collection publishes one complete `run-*` directory or none.
   `market-sync sync` then imports it. After `market-alpaca`, use `market-storage import`.
5. **Check** with `market-storage summary` and `market-storage series`, and repeat the plan.
   Minutes that stay missing may simply have had no trades.

The archive is the evidence. An import records the archive's manifest, so that every stored bar can
be traced to the run it came from. Keep archives for as long as you rely on the database.

## Credentials

There are two ways to give a program the provider's key pair. They differ in who else can read it.

| | Direct: `market-alpaca`, `market-sync sync` | Service: `market-data-service` |
| --- | --- | --- |
| Where the pair lives | Environment of your own process | Encrypted systemd credentials, readable by the service's worker |
| Who can reach it | Every process with your user ID | Root and the service account |
| What other users can do | Nothing | Ask for a bounded collection, if they are in the approved group |

Neither way needs the values on a command line, and no program prints them. Never put them in a
configuration file, a repository or a log.

The service keeps ordinary users away from the pair, but it does not protect you from
programs that run as root or as its administrator. [Data access](data-access.md) states the whole trust
model.

### systemd credentials

The unit loads two encrypted files with `LoadCredentialEncrypted=`. An administrator seals each value
with `systemd-creds`. systemd decrypts them into a private directory when the service starts,
and only the worker process opens them. New values take effect after a restart. The
[installation guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/deployment/marketdata-service.md)
has the steps. Accounts, installation, sealing and rotation are the administrator's work and are not
part of any automated check.

When the service reports that it is ready, the files had the right format. That does not show that the
provider accepts them.

### OpenBao

[`deploy/examples/openbao`](https://github.com/zackboll/ada-market-framework/blob/main/deploy/examples/openbao/README.md)
is an example of keeping the pair in an OpenBao vault and delivering it to systemd. Know what it is
before you use it:

- It is a tested example, not an installed tool. Its adapter refuses to run outside the disposable
  test guest, and nothing in the framework needs a vault.
- It was tested with invented values, on disposable servers and in a disposable virtual machine. A
  production vault, power loss, upgrades and hardware-backed sealing were not tested.
- The collector never talks to the vault. It keeps using the last delivered pair while the vault is
  down.
- Going back to the previous pair locally does not revoke anything at the provider.
- For one collector on one machine, systemd credentials alone are enough.

## Tokens for the web programs

The history, collection and research programs each check a bearer token of their own. Create one file
per role with 64 random hexadecimal characters, mode `0600`, in a private directory:

```sh
umask 077
openssl rand -hex 32 > "$HOME/private-market/history.token"
```

The collection program needs two different tokens, one for reading and one for collecting, and
refuses to start if they are equal. Restart a program after you replace its token. The tokens are
local permissions and have nothing to do with the provider's key pair. The demo programs need none,
because they serve synthetic data only.

## What the programs log

There are no log files and no log levels. This is deliberate: messages name a category and never
include prices, paths, symbols or credentials.

| Program | What you see |
| --- | --- |
| `market-alpaca` | The new archive's path, or one line that starts with `Collection failed:` |
| `market-storage` | Totals, or one category such as `database_busy`. `query` prints private bars because you asked for them |
| `market-sync` | `key=value` totals, or `failure=` and a category. `--details` adds series and dates |
| `market-data-service` | Nothing in normal operation. Two possible failure lines in the journal, without the cause |
| `market-data-request` | The service's JSON reply |
| Web programs | `ready` and `stopped`, or one failure line; the demo programs print their address first. No access log |
| `market-backtest` | The report, or one category |

The service does not record who asked for what.

Exit codes are 0 for success, 1 for failure and 2 for wrong usage, with these additions:

| Program | Code | Meaning |
| --- | --- | --- |
| `market-storage` | 3 | A stored bar contradicts the import |
| `market-storage` | 4 | The database is busy or, for `import-export`, the service |
| `market-storage` | 5 to 9 | An import from the service failed; `market-storage --help` lists them |
| `market-sync` | 3 | Nothing to collect |
| `market-sync` | 4 | Collected, but some observations are still missing |
| `market-data-request` | 3 | No usable answer: not running, not permitted, or a broken reply |
| `market-backtest`, `market-data-service` | 1 | Every failure, wrong usage included |

## Recovery

Interrupted work leaves either a complete result or a remainder that no program mistakes for one.

| What happened | What is left | What to do |
| --- | --- | --- |
| A collection failed | Nothing | Fix the cause and repeat |
| A collection was killed | A hidden `.incomplete-*` directory | Delete it when no collector is running. It cannot be imported |
| Power was lost after a `market-alpaca` collection | A `run-*` directory that may be damaged | Import it as usual. The import verifies every file and refuses a damaged archive; then collect again |
| An import failed | The database as it was before | Repeat. Data that is already there is skipped |
| An import was killed | The database and often a `-journal` file | Check the [journal](#a-database-with-a-leftover-journal), then repeat the same command |
| `market-storage init` failed | Possibly an empty file | Use a new path. The empty file is refused |
| `market-sync` was killed or lost power | Finished windows, and perhaps an archive that was never checked against the plan | Run `sync` again. Do not import the archive yourself; see [below](#an-archive-that-was-not-imported) |
| `market-sync` reported a failure | The same | Read `failure=` first; see [below](#an-archive-that-was-not-imported) |
| The service stopped | Published archives and its rate ledger | An administrator starts it again. The unit does not restart itself |
| A request's reply was lost | Perhaps a finished collection | Do not repeat it blindly. Follow the [collection terminal guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md) |
| The machine was restarted | Archives and ledger | The service may answer `rate_limited` during the first minute |
| The research terminal stopped | Nothing | Run again. The same input gives the same digests |

Never delete the service's `attempts.v1` file. It counts requests against the provider's rate limit.
A damaged ledger stops collection, but a **missing one counts as empty**, so the service could then
exceed the limit. [Data access](data-access.md) says how an administrator recovers it.

### An archive that was not imported

What to do with a `run-*` directory that is not in the database depends on the program that made it.

**`market-alpaca`** only collects. You chose the request, and no calendar is involved. Import the
archive with `market-storage import`, which verifies that it is complete and unchanged.

**`market-sync`** publishes an archive first and checks it against its plan afterwards. That check covers
more than timestamps. The archive must answer exactly the planned request, with the same timeframe and
limits. Every bar must have the planned symbol and lie in the planned window at a time the calendar
expects. Minute bars must also have been complete, including the configured delay, before they were
collected. `market-storage import` does none of this, and no command deletes stored bars. So do not
import such an archive yourself, even if it is undamaged and its timestamps look right:

- **The result of the check is unknown.** The program was killed, the power failed, or it reported
  `storage_failure`, `budget_exhausted` or `local_failure`. Solve that problem first; for a budget,
  shorten the range or raise the limit. Then run `sync` again. It plans only what the database still
  lacks, so finished windows are not collected twice, and it checks the new archives before it imports
  them.
- **The archive was refused.** For `invalid_archive`, check the disk and the memory, then run `sync`
  again. For `unexpected_observations` or `import_conflict`, the bars do not fit the plan or
  contradict stored bars. Find out whether the calendar, the request or the data is wrong before you
  run `sync` again.

No program uses the old archive on its own. Keep it while you investigate. Give the two programs
separate archive directories, so that you can tell their archives apart. If you do not know which
program made an archive, treat it as one from `market-sync`.

### A database with a leftover journal

While a program writes, SQLite keeps a journal beside the database: a file with the same name and
`-journal` at the end. If the program is killed, the file can stay behind. It may or may not still be
needed. Stop every program that uses the database, then let `market-storage summary` tell you:

- **It prints the totals.** The journal is not needed, because the program was stopped before it
  changed the database. All programs work. Leave the file alone; SQLite uses it again for the next
  import and then removes it.
- **It reports `database_operation_failed`.** SQLite needs the journal to undo the unfinished import;
  this is called a hot journal. Framework programs open an existing database read-only first, and
  SQLite does not read it before the journal has been applied. `market-storage import` therefore
  fails in the same way, `market-sync` reports `storage_failure`, `market-backtest`
  `sqlite_capture_failed`, and the history server does not start.

To recover from a hot journal:

1. Make sure that no program uses the database.
2. Copy the database **and** its `-journal` file together to a private backup directory.
3. Run `sqlite3 DATABASE 'PRAGMA integrity_check;'` on the original. The `sqlite3` shell may write,
   so SQLite applies the journal and removes it. The command must print `ok`.
4. Check the database with `market-storage summary`. It is as it was before the import.

In both cases, then repeat what was interrupted: `market-storage import`, or `market-sync sync` if that
was the program. Do not replace an interrupted `sync` by an import of its archive.

Never delete, move or rename a journal yourself. If it was needed, the half-written database cannot be
repaired without it.

## Keep data private

- Provider data is yours to use under the provider's terms and must not be published. That includes
  databases, archives, exported CSV and screenshots of real prices.
- The service's normalized export is off by default, because it hands stored prices to local users.
  Enabling it is the administrator's decision.
- Do not forward the web ports. There is no TLS, no user management and no protection against a
  local program that has the token.
- Use invented data in bug reports. [Privacy](privacy.md) and the
  [security policy](https://github.com/zackboll/ada-market-framework/blob/main/SECURITY.md) say more.
