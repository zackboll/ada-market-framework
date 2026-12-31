--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Market.Backtest.Portfolios;
with Market.Collection;
with Market.Reference.Buy_Hold;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Replay;

package Research_Config is
   --  Private application grammar and fully explicit research settings.
   --
   --  Decodes the version 1 research configuration (an owner-only JSON file
   --  outside Git) and the research terminal's browser selection into a
   --  `Configuration`: complete series keys, the replay scope and missing
   --  policy, one modeled opening per scoped calendar session, one built-in
   --  reference strategy, and the capital, target ceiling, costs and
   --  annualization of a `Market.Backtest.Portfolios` run. Nothing is
   --  defaulted, substituted or inferred: every field is required, objects
   --  reject unknown and duplicate members, and holidays, opening hours and
   --  missing sessions come only from the supplied calendar and openings.
   --
   --  This is an internal engineering interface of the `market-backtest`
   --  command and the `market-backtest-terminal` research terminal (and
   --  their tests), not a supported library API. Decoding opens no
   --  database and uses no network; `Read_Private` reads only the named
   --  file. Callers check the openings with `Validate_Schedule` before
   --  capturing SQLite data with `Market.Replay.SQLite`.
   --
   --  The settings describe a hypothetical simulation, not realized trading:
   --  orders are modeled to execute at the configured session openings, at
   --  the bar's opening price adjusted by the configured slippage and with
   --  the configured commission, and data counts as available only from
   --  each session's calendar release, no later than the availability
   --  cutoff. Money and share quantities stay exact on the eight-place
   --  decimal grid; RSI thresholds become approximate
   --  `Market.Indicators.Value` numbers.
   --
   --  The package keeps no state between calls.

   --  `Ada.Strings.Unbounded`, for the path components of `Configuration`.
   package U renames Ada.Strings.Unbounded;
   --  `Market.Backtest`, for the opening schedule.
   package BT renames Market.Backtest;
   --  `Market.Backtest.Portfolios`, for the financial configuration and the
   --  run result that the research packages exchange.
   package P renames BT.Portfolios;
   --  `Market.Replay`, for the scope, series keys and captured snapshot.
   package R renames Market.Replay;

   --  Rejections of decoding and validation, raised instead of returning
   --  partial settings:
   --
   --  - `Invalid_Config`: the file or browser selection is unreadable,
   --    unsafe, malformed, out of range or inconsistent. Carries no message
   --    with input data.
   --  - `Invalid_Schedule`: the openings are malformed, or do not match the
   --    calendar sessions of the scope. `Validate_Schedule` gives a fixed
   --    code as the message (for example `opening_schedule_count`).
   Invalid_Config, Invalid_Schedule : exception;

   --  Built-in reference strategy selected by the `strategy.type` member.
   type Strategy_Kind is (
      --  `cash`: `Market.Reference.Cash`, which holds no position.
      Cash,
      --  `buy_hold`: `Market.Reference.Buy_Hold`.
      Buy_Hold,
      --  `dual_sma`: `Market.Reference.Dual_SMA`.
      Dual_SMA,
      --  `rsi`: `Market.Reference.RSI`.
      RSI);

   --  Returns the configuration and report spelling of a strategy.
   --  @param Kind Strategy to name.
   --  @return `cash`, `buy_hold`, `dual_sma` or `rsi`.
   function Name (Kind : Strategy_Kind) return String;

   --  Validated parameters of the selected reference strategy. Share targets
   --  are exact and at most the configuration's `Finance.Ceiling`; SMA
   --  periods satisfy `Fast < Slow`; RSI thresholds lie in 0 .. 100 with at
   --  most eight decimal places and satisfy `Entry_Level < Exit_Level`.
   --  @field Kind Selected strategy; `Cash` has no parameters.
   type Rule (Kind : Strategy_Kind := Cash) is record
      case Kind is
         when Cash => null;
         --  Buy-and-hold target (`target_shares`).
         when Buy_Hold => Buy : Market.Reference.Buy_Hold.Parameters;
         --  Fast and slow periods and target (`fast_period`, `slow_period`,
         --  `target_shares`).
         when Dual_SMA => SMA : Market.Reference.Dual_SMA.Parameters;
         --  Period, entry and exit thresholds and target (`period`,
         --  `entry_threshold`, `exit_threshold`, `target_shares`).
         when RSI => RSI_Settings : Market.Reference.RSI.Parameters;
      end case;
   end record;

   --  Fully explicit settings of one research run. Values come from
   --  `Read_Private` or `Select_Scope`, which check every field; a default
   --  object is not valid settings.
   --  @field Series Number of selected series keys, 1 .. `R.Max_Series`.
   --  @field Sessions Number of modeled openings, 0 .. `R.Max_Sessions`.
   --  @field Database Absolute path of the SQLite database to capture.
   --  @field Calendar_Path Absolute path of the private v1 session calendar
   --  file; empty in the result of `Select_Scope`, whose caller keeps the
   --  calendar loaded at startup.
   type Configuration (Series, Sessions : Natural) is record
      Database, Calendar_Path : U.Unbounded_String;
      --  Replay, evaluation and end dates, availability cutoff and missing
      --  policy; `Replay_Start <= Evaluation_Start <= Replay_End`.
      Scope : R.Scope;
      --  Complete daily keys with distinct symbols: raw adjustment, `1Day`
      --  timeframe and `USD` currency, in file or startup order.
      Keys : R.Series_List (1 .. Series);
      --  One modeled opening per calendar session in the replay dates,
      --  including warm-up, in date order.
      Schedule : BT.Execution_Schedule (1 .. Sessions);
      --  Selected reference strategy and its parameters.
      Strategy : Rule;
      --  Starting capital, target ceiling, commission, slippage, the
      --  `Cash_Constrained_Next_Open` model and periods per year.
      Finance : P.Configuration;
   end record;

   --  Reads and decodes a version 1 research configuration file. The path
   --  must be absolute (at most 4,096 bytes, no control characters) and,
   --  after its directory is resolved, outside any Git worktree. The
   --  containing directory must be owned by the current user with mode
   --  0700, and the file must be a regular file of at most 512 KiB, owned by
   --  that user, with one link and no group or other permissions; a
   --  symbolic link is refused, and nothing is truncated. The JSON object
   --  has exactly its 17 members; series, openings, dates, money, shares,
   --  costs and strategy parameters are checked as described for
   --  `Configuration` and `Rule`. The openings are decoded but not compared
   --  with a calendar; call `Validate_Schedule` next.
   --  @param Path Absolute path of the private configuration file.
   --  @return Settings with `Series` keys and `Sessions` openings as listed.
   --  @exception Invalid_Config The path, file or any setting is rejected,
   --  except for the two cases below.
   --  @exception Unsafe_Path (`Market.Filesystem.Unsafe_Path`) The path cannot
   --  be resolved safely or is in a Git working tree.
   --  @exception Unavailable (`Market.Filesystem.Unavailable`) The containing
   --  directory does not exist or cannot be read.
   --  @exception Invalid_Schedule An opening is not exactly a `date` and a
   --  valid `opens_at` timestamp.
   function Read_Private (Path : String) return Configuration;

   --  Decode a bounded browser selection, using one-based startup series IDs.
   --  Copy only approved keys and openings; the paths and cutoff stay fixed.
   --  The selection is a JSON object of 1 .. 2,048 bytes with exactly its 13
   --  members; RSI thresholds are canonical eight-place strings. Its replay
   --  dates must lie within `Approved`'s. The result's keys follow ascending
   --  startup ID order, whatever the order of `series`, and its schedule is
   --  the slice of `Approved.Schedule` within the selected replay dates.
   --  `Database` is copied and `Calendar_Path` left empty.
   --  @param Approved Settings decoded at startup by `Read_Private` and
   --  checked by `Validate_Schedule`.
   --  @param JSON Selection text: series IDs into `Approved.Keys`, without
   --  duplicates, plus dates, missing policy, strategy and costs.
   --  @return New settings; `Approved` is not changed.
   --  @exception Invalid_Config The selection is malformed, out of range or
   --  outside the approved dates or series.
   function Select_Scope (Approved : Configuration; JSON : String) return Configuration;

   --  Checks calendar coverage, cutoff and all scoped openings before SQLite capture.
   --  The replay dates must lie within the calendar. For each calendar
   --  session in the replay dates, in order, the next opening must have the
   --  same date and an `Opens_At` on that date, at or after the session's
   --  label time, before its release (`Eligible_UTC`) and after the previous
   --  session's release; no release may follow the scope's availability
   --  cutoff, and no opening may be left over. Performs no I/O.
   --  @param Scope Replay dates and availability cutoff to check.
   --  @param Calendar Session calendar the run will be captured with.
   --  @param Schedule Openings to check, in date order.
   --  @exception Invalid_Schedule The check fails. The message is one of
   --  `replay_outside_calendar`, `opening_schedule_count`,
   --  `opening_session_mismatch`, `opening_outside_session_window` and
   --  `releases_after_cutoff`.
   procedure Validate_Schedule
     (Scope : R.Scope; Calendar : Market.Collection.Session_Calendar;
      Schedule : BT.Execution_Schedule);
private
   --  Checks an absolute path of at most 4,096 bytes without controls.
   --  @param Path Path to check; nothing is opened.
   --  @return The same path.
   --  @exception Invalid_Config The path is not acceptable.
   function Absolute_Path (Path : String) return String;
end Research_Config;
