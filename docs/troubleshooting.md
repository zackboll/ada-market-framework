# Troubleshooting

Find the message you see, then read what it means and what to do. Messages are short on purpose:
programs name a category and leave out paths, prices and credentials. In the tables, a program's
own prefix such as `market-storage:` is left out unless it helps.

For running programs and recovering data, see [operating local services](operations.md).

## Building

| What you see | Why | What to do |
| --- | --- | --- |
| GPRbuild cannot find a `sparrow_` project file | The library needs Alire | Prefix the command with `alr exec --` |
| GPRbuild cannot find a `market_` project file from your own project | The project path is missing | Set `GPR_PROJECT_PATH` to the framework's `gpr` directory, or [pin the framework in Alire](getting-started.md) |
| The wrong compiler runs under Alire | Only the local toolchain was selected | Select it without `--local` too, run `alr update`, and check `alr exec -- which gnat gprbuild` |
| `GNATdoc not found` | The documentation build needs a separate tool | [Install the pinned version](https://github.com/zackboll/ada-market-framework/blob/main/docs/api-documentation.md) and pass `GNATDOC=` |
| `cannot resolve the projects` during a documentation build | It did not run through Alire | `alr -n build --stop-after=generation`, then `alr -n exec -- make docs` |
| `evidence does not match this tree` | A published guide, example or source has changed | Review the change, then follow [the evidence steps](https://github.com/zackboll/ada-market-framework/blob/main/docs/api-documentation.md) |
| `terminal embed:` and a reason | The browser files are missing or old | Run the whole `make build-...-terminal` target again |

## Using the libraries

| Exception | Usual cause | What to do |
| --- | --- | --- |
| `Market.Bars.Invalid_Bar` | A price is zero or negative, the high or low does not enclose the open and close, or a timestamp is not canonical UTC | Read the exception message. Fix the source; nothing is repaired for you |
| `Market.Fixtures.Invalid_Fixture` | One row of the CSV is wrong | The message names the line. The whole file is rejected |
| `Market.Replay.Incomplete_Coverage` | The calendar expects a bar that the source lacks | Collect it, shorten the range, or choose `Allow_Missing` |
| `Market.Replay.Invalid_Observation` with `off_calendar_observation` | The source has a bar the calendar does not expect | Correct the calendar. Check that it was not computed in local time |
| `Market.Strategies.Invalid_Decision` | The message names the fault, for example `WARM_UP_TARGET`, `MISSING_OBSERVATION`, `ABOVE_CEILING` or `DUPLICATE_TARGET` | Set one target per instrument, only in evaluation and only if it has a bar; see [strategies](strategies.md) |
| `Market.Strategies.Runner.Session_Not_Fresh` | The replay session was already used | `Reset` it or create a new one |
| `Market.Backtest.Portfolios.Account_Feedback_Required` | An account-aware strategy was run by the plain runner | Call `Run_With_Account` |
| A `Limit_Exceeded` exception | The work is larger than the budget you passed | Check the size first, then raise that budget on purpose |
| `Program_Error` or odd results from a parallel sweep | Strategies share changing state | Let the factory create everything anew; see [optimization](optimization.md) |

## Database and import

| Message | Why | What to do |
| --- | --- | --- |
| `unsafe_database_path` | The directory is not yours with mode `0700`, lies in a Git checkout, or the file is readable by others or is a link | Use a private directory outside Git. `chmod 700` the directory and `600` the file |
| `database_operation_failed` | The file or directory does not exist, or a killed program left a journal that SQLite must apply first | Run `init` for a new database. If there is a `-journal` file, keep it and follow the [recovery steps](operations.md#a-database-with-a-leftover-journal) |
| `invalid_or_unsupported_database` | Another SQLite file, another schema, WAL mode, or an empty file left by a failed `init` | Check the path. After a failed `init`, use a new one |
| `database_busy` | Another program is writing | Wait and repeat |
| `conflicting_observation` | A stored bar has other values for the same key and time | Nothing was imported. Find out which source is right before you do anything else |
| `sha256_mismatch`, `raw_csv_mismatch` | An archive file was changed | Use an unchanged copy or collect again |
| `invalid_run_name` | The directory was renamed or is an `.incomplete-*` remainder | Keep the original name. An `.incomplete-*` directory cannot be imported. For an archive from `market-sync`, run `sync` again [instead](operations.md#an-archive-that-was-not-imported) |

## Collecting

| Message | Why | What to do |
| --- | --- | --- |
| `configure valid APCA_API_KEY_ID and APCA_API_SECRET_KEY environment variables` | The key pair is missing or malformed | Load it from a private place, never on the command line |
| `unset SSLKEYLOGFILE before collecting` | TLS keys would be written to a file | `unset SSLKEYLOGFILE` |
| `cannot create private run directory outside a Git checkout` | The output directory is in a checkout, or cannot be created or written | Use a private directory elsewhere. A missing one is created; the mode of an existing one is not checked |
| `HTTP 401` or `HTTP 403: SIP access refused` | The provider refused the key or the feed | Check the account. The framework never switches to another feed |
| `attempt limit reached after HTTP` | The provider was busy or limiting requests | Try later, or raise the bounds in the request |
| `last requested minute has not ended` | The range reaches into the present | Move the end back |
| `timeframe does not match request schema` | Schema 1 is for days, schema 2 for minutes | Start from the [minute example](https://github.com/zackboll/ada-market-framework/blob/main/examples/alpaca-minute-request.json) |
| `dataset has no bars` | A holiday, a wrong range or a wrong symbol | Check the exchange's calendar |
| `failure=invalid_configuration` | A key is unknown or missing, or the calendar is not valid | Compare with the [example](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-config.json) |
| `failure=environment_rejected` | The key pair is missing or malformed, or `SSLKEYLOGFILE` is set | As in the first two rows of this table |
| `failure=collection_failed` | The provider, the network, or an archive directory that cannot be created or lies in a Git checkout | Run the same range with `market-alpaca`, which prints the reason |
| `failure=storage_failure` | The database is missing, busy or unsafe, or a [leftover journal](operations.md#a-database-with-a-leftover-journal) must be applied first | `market-storage summary` names the category. Then run `sync` again; do not import a leftover archive by hand |
| `failure=unexpected_observations` | The provider sent bars that your calendar does not expect | Do not import the archive by hand. Check the calendar; see [archives that were not imported](operations.md#an-archive-that-was-not-imported) |
| `failure=invalid_archive`, `failure=local_failure` | The new archive does not verify, or something unexpected went wrong on this machine | Do not import the archive by hand. Check the disk and the memory, then run `sync` again |
| `failure=budget_exhausted`, `failure=planning_limit_exceeded` | The work is larger than the limits in the configuration | Shorten the range, or raise the limit on purpose, then run `sync` again. Do not import a leftover archive by hand |
| `failure=import_conflict` | The archive was kept, but its import contradicts the database | Find out which values are right. Do not import the archive by hand |

If `market-sync` ended without a message, because it was killed or the power failed, run `sync` again.
Its last archive may not have been checked, so do not import it by hand; see
[archives that were not imported](operations.md#an-archive-that-was-not-imported).

`market-sync` exit code 3 (nothing to collect) and 4 (some minutes still missing) are not errors.

## Backtests and web programs

| Message | Why | What to do |
| --- | --- | --- |
| `invalid_research_configuration` | The file is not private, or a key or value is wrong | Compare with the [example](https://github.com/zackboll/ada-market-framework/blob/main/examples/research-config.json) |
| `invalid_opening_schedule` and a reason | The openings do not match the calendar | Give one opening for each expected session, inside that session. For `replay_outside_calendar`, shorten the replay range or extend the calendar. For `releases_after_cutoff`, move `availability_cutoff` later |
| `incomplete_replay_coverage` | A session has no stored bar | `market-sync plan` shows which |
| `invalid_private_calendar` | The calendar file is missing, not private, or not a valid daily calendar | Check its path and mode, then compare with the [example](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-sessions.json) |
| `replay_admission_failed` | The request and the stored data do not fit together: for example, a stored bar on a day the calendar does not expect, or more data than a limit allows | Check the range, the series and the calendar |
| `invalid_simulated_execution_price` | An opening price is outside the valid price range after slippage | Check the price and the slippage |
| `research_run_failed` | The configuration file is in a Git checkout or its directory does not exist; or any other failure | Move the file, or correct its path. Otherwise run `market-backtest --demo`; if that works, the cause is in the configuration or the data |
| `sqlite_capture_failed` | Any database error | `market-storage summary` names the category |
| `startup failed (configuration, database, or listener)` | The token file, the database or the port | Check the database with `market-storage summary`, the token file's mode and length, then try another `--port`. The collection program also refuses two equal tokens |
| `market-backtest-terminal: startup or service failure` | The same, or the research configuration | For daily research, run `market-backtest --config` first |
| HTTP 401 | A wrong token, or one from before a restart | Unlock with the token that belongs to this panel |
| HTTP 403 `minute_history_disabled` | Minute history is off by default | Restart with `--minute-history` |
| HTTP 503 `calendar_unavailable` | The collection program has no valid calendar | Fix the file given with `--calendar` and restart |

## The data service

| Message | Why | What to do |
| --- | --- | --- |
| `market-data-request: service unavailable` | The service is stopped, the socket path is wrong, or you are not in the approved group | Check the group first; a new membership needs a new login. Then ask the administrator |
| `rate_limited` | The limit of requests per minute (at most ten) is used up, or the machine has just started | Wait a minute; after a worker was killed, up to three |
| `rate_unavailable` | The rate ledger cannot be read | An administrator must look at it. Do not delete it |
| `archive_capacity` | The archive budget or the disk is too small | An administrator stops the service, moves whole `run-*` directories to private storage, leaves the ledger, and starts it again. Moved runs can no longer be exported. The budget cannot exceed 512 MiB |
| `archive_unavailable` | The archive directory cannot be checked, for example because it has a link or a file that is not private | An administrator must look at it |
| `busy` | Another collection or export is running | Wait and repeat |
| `work_limit`, `deadline` | The job used up its attempts or its time | Ask for fewer days or symbols |
| `collection_failed` | There are no bars for these dates and symbols, as on a holiday; the provider or the network failed; a response was refused or too large; or the archive could not be written | Check the dates and symbols first. Then try again later or ask for less. If it persists, tell the administrator |
| `credentials_or_unsafe_request` | The service refused its own credentials or environment before it contacted the provider | An administrator checks the credential files and the service's environment, which must not set `SSLKEYLOGFILE` |
| `worker_unavailable`, `worker_failed`, `archive_or_worker_failed` | The job could not start, ended abnormally, or its result could not be stored or sent | An administrator checks the disk space and the state directory |
| `export_disabled` | Export is off, which is the default | Collection still works. Enabling export is the administrator's decision |
| `run_unavailable`, `export_unavailable` | The run ID is wrong or the archive does not verify | Check the ID, then have the archive inspected |
| `unverified_collection_response` | The reply was lost, so the outcome is unknown | Do not repeat the request. Follow the [collection terminal guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md) |
| Journal: `startup or service failure` | The policy, the state directory, the socket or the credentials, or a second copy is running | Check them in this order; see the [installation guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/deployment/marketdata-service.md) |
| Journal: `worker initialization or execution failed` | Together with the line above: a malformed credential. Alone, while the service runs: one collection or export failed | For the first, provision both files again and restart. For the second, check disk space and the state directory |
| systemd reports a credential error and neither line appears | A credential file is missing or cannot be decrypted, so the program never started | Provision both files again |

## Reporting a problem

Open an issue with the program, its version or commit, the message and the exit code. Reproduce it
with invented data if you can. Leave out prices, symbols you hold, paths with your name, tokens and
credentials. Report security problems as the
[security policy](https://github.com/zackboll/ada-market-framework/blob/main/SECURITY.md) describes.
