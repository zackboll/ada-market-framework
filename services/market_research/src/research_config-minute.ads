--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Collection.Intraday;
with Market.Replay.Intraday;

package Research_Config.Minute is
   --  One-minute research settings: the private startup file, the browser
   --  selection and the size of a request. Decoding is as strict as for the
   --  daily grammar and shares its fields and strategy rules. All labels are
   --  whole UTC minutes that the trusted v2 calendar must schedule. The
   --  calendar, availability lag, cutoff and paths come only from the startup
   --  file. An internal engineering interface of the research terminal; the
   --  package keeps no state.

   --  `Market.Replay.Intraday`, for the scope and the captured snapshot.
   package MR renames Market.Replay.Intraday;
   --  `Market.Backtest.Intraday.Portfolios`, for costs and the run result.
   package MP renames Market.Backtest.Intraday.Portfolios;
   --  `Market.Backtest.Intraday.Performance`, for the session frequency.
   package MF renames Market.Backtest.Intraday.Performance;
   --  `Market.Backtest.Intraday.Performance.Relative`, for paired statistics.
   package ML renames Market.Backtest.Intraday.Performance.Relative;
   --  `Market.Backtest.Intraday.Benchmarks`, for the passive comparison.
   package MB renames Market.Backtest.Intraday.Benchmarks;
   --  `Market.Collection.Intraday`, for the session calendar.
   package MC renames Market.Collection.Intraday;

   --  Most scheduled releases of one research run, including warm-up. Lower
   --  than the replay's own limit, which does not change.
   Max_Releases : constant := 4_096;
   --  Most scheduled releases times selected series of one research run.
   Max_Slots : constant := 131_072;

   --  Work and retention ceilings of one passive comparison. They follow
   --  from the limits of the run, so every admitted selection fits.
   Comparison_Limits : constant MB.Budget :=
     (Scheduled => Max_Releases, Slots => Max_Slots,
      Rows => (Evaluations => Max_Releases, Sessions => R.Max_Sessions, Pairs => Max_Releases + R.Max_Sessions));

   --  The selection is valid but exceeds `Max_Releases` or `Max_Slots`.
   Too_Large : exception;

   --  Optional passive benchmark of a run. It is funded and charged like the
   --  strategy: capital, ceiling, costs, execution model and session
   --  frequency come from the same `Configuration`.
   --  @field Enabled False if the run has no benchmark; Mode is then ignored.
   --  @field Mode Policy of the passive portfolio.
   type Passive (Enabled : Boolean := False; Mode : MB.Kind := MB.Cash) is record
      case Enabled is
         when True =>
            --  Native definition, with the complete key of a selected series
            --  and, for fixed shares, a quantity within the ceiling.
            Choice : MB.Definition (Mode);
         when False => null;
      end case;
   end record;

   --  Explicit settings of one minute run, from `Read_Private` or
   --  `Select_Scope`; a default object is not valid settings.
   --  @field Series Number of selected series keys, 1 .. `R.Max_Series`.
   --  @field Database Absolute path of the SQLite database to capture.
   --  @field Calendar_Path Absolute path of the v2 calendar; empty in a
   --  browser selection.
   type Configuration (Series : Natural) is record
      Database, Calendar_Path : U.Unbounded_String;
      --  Inclusive replay, evaluation and end labels, lag, cutoff and policy.
      Scope : MR.Scope;
      --  Complete raw USD `1Min` keys with distinct symbols.
      Keys : R.Series_List (1 .. Series);
      --  Selected reference strategy and its parameters.
      Strategy : Rule;
      --  Capital, target ceiling, commission, slippage and execution model.
      Finance : MP.Configuration;
      --  Sessions per year, for annualized session statistics only.
      Frequency : MF.Frequency;
      --  Passive comparison; always disabled in the startup settings.
      Benchmark : Passive;
   end record;

   --  Schedule size of a scope, counted from the calendar alone.
   type Geometry is record
      --  Scheduled minutes from the first through the last label.
      Releases : Natural := 0;
      --  Those before the evaluation start.
      Warm_Up : Natural := 0;
   end record;

   --  Reads the private version 2 startup file, an object of exactly 17
   --  members, under the file policy of `Research_Config.Read_Private`.
   --  @param Path Absolute path of the configuration file.
   --  @return Decoded settings, not yet compared with a calendar.
   --  @exception Invalid_Config The path, file or any setting is rejected.
   function Read_Private (Path : String) return Configuration;

   --  Reads a private v2 calendar under the same file policy.
   --  @param Path Absolute path of the calendar file.
   --  @return Validated schedule with the digest of its exact bytes.
   --  @exception Invalid_Config The path, file or calendar is rejected.
   function Read_Calendar (Path : String) return MC.Schedule;

   --  Checks a scope against its calendar and counts its releases without
   --  allocating a timeline. Applies the replay's rules: ordered whole-minute
   --  labels, each scheduled, with the last release not after the cutoff.
   --  @param Scope Labels, lag and cutoff to check.
   --  @param Calendar Trusted schedule.
   --  @return Scheduled releases and warm-up releases.
   --  @exception Invalid_Config A rule is broken.
   function Measure (Scope : MR.Scope; Calendar : MC.Schedule) return Geometry;

   --  Tells whether one research run may have this size.
   --  @param Size Counted schedule.
   --  @param Series Number of selected series.
   --  @return True within `Max_Releases` and `Max_Slots`.
   function Fits (Size : Geometry; Series : Positive) return Boolean is
     (Size.Releases <= Max_Releases and then Size.Releases <= Max_Slots / Series);

   --  Decodes a browser selection: a JSON object of 1 .. 2,048 bytes with
   --  exactly 13 members, or 14 with `benchmark`, and one-based startup
   --  series IDs. It can only narrow the approved series and range; lag,
   --  cutoff and paths are copied. A benchmark names its instrument by a
   --  startup ID, which must be among the selected ones.
   --  @param Approved Startup settings.
   --  @param Calendar Trusted schedule.
   --  @param JSON Selection text.
   --  @return New settings with keys in startup order.
   --  @exception Invalid_Config The selection is malformed, unscheduled or
   --  outside the approved scope.
   --  @exception Too_Large The selection does not satisfy `Fits`.
   function Select_Scope
     (Approved : Configuration; Calendar : MC.Schedule; JSON : String) return Configuration;
end Research_Config.Minute;
