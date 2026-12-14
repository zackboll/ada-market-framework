--  SPDX-License-Identifier: Apache-2.0

with Market.Collection.Calendars;
with Market.Backtest.Performance;
with Market.Indicators;
with Research_Config;
with Research_Report;

package Research_Results is
   --  Worker-owned candidate until successful publication. Readers thereafter
   --  borrow immutable data from the one retained run on the reactor alone.
   --  One run captures its replay input from SQLite, simulates it once with
   --  `Research_Simulation`, hashes the trace and projects a bounded view
   --  for the browser. Internal to the research terminal composition; not
   --  a supported library interface.
   use Research_Config;

   --  Abbreviation for `Market.Backtest.Performance`.
   package F renames BT.Performance;

   --  Abbreviation for `Market.Indicators`.
   package I renames Market.Indicators;

   --  Captured replay input, owned by a `Result`.
   type Input_Access is access R.Snapshot;

   --  Simulated portfolio, owned by a `Result`.
   type Portfolio_Access is access P.Result;

   --  Chart overlay of one series at one session.
   --  @field Fast Fast moving average, or the RSI value.
   --  @field Slow Slow moving average.
   --  @field Fill Index of the opening event filled at this bar, or 0.
   --  @field Fast_Ready Fast holds a value.
   --  @field Slow_Ready Slow holds a value.
   type Bar_Projection is record
      Fast, Slow : I.Value := 0.0;
      Fill : Natural range 0 .. R.Max_Observations := 0;
      Fast_Ready, Slow_Ready : Boolean := False;
   end record;
   --  Overlays by session and series.
   type Bar_Grid is array (Positive range <>, Positive range <>) of Bar_Projection;

   --  Drawdown after each evaluation session, as a nonpositive fraction of
   --  the running equity peak.
   type Drawdowns is array (Positive range <>) of F.Ratio;

   --  A published run.
   --  @field Sessions Replay sessions.
   --  @field Series Replayed series.
   --  @field Input Captured input.
   --  @field Portfolio Simulation result.
   --  @field Summary JSON summary for the status route (under 64 KiB).
   --  @field Identity Digest identifying the run.
   --  @field Grid Chart overlays.
   --  @field Curve Drawdown curve; it must reproduce the maximum drawdown
   --    of the performance summary.
   type Result (Sessions, Series : Natural) is limited record
      Input : Input_Access;
      Portfolio : Portfolio_Access;
      Summary : U.Unbounded_String;
      Identity : Research_Report.Digest;
      Grid : Bar_Grid (1 .. Sessions, 1 .. Series);
      Curve : Drawdowns (1 .. Sessions);
   end record;
   --  A run owned by the research task until published, then by the slot.
   type Result_Access is access Result;

   --  Phases of a run, reported through `Execute`'s Progress.
   --  @enum Capturing Checking the schedule and reading the input.
   --  @enum Simulating Simulating the portfolio.
   --  @enum Hashing Hashing the trace.
   --  @enum Projecting Building the browser view and summary.
   type Phase is (Capturing, Simulating, Hashing, Projecting);

   --  Capture with a fresh read-only connection, then run once and build a
   --  bounded view. Failures reclaim all candidate allocations.
   --  @param Settings Approved settings of the run.
   --  @param Calendar Session calendar of the configuration.
   --  @param Progress Called at the start of each phase.
   --  @return The run.
   --  @exception Incomplete_Coverage (`Market.Replay.Incomplete_Coverage`)
   --    The stored observations do not cover the replay.
   --  @exception Program_Error The projected drawdown does not match the
   --    performance summary, or the summary is too large. Other exceptions
   --    from validation, capture and simulation also propagate.
   function Execute
     (Settings : Configuration; Calendar : Market.Collection.Session_Calendar;
      Progress : not null access procedure (Current : Phase)) return Result_Access;

   --  Frees a run and everything it owns.
   --  @param Item Run to free, or null; null afterwards.
   procedure Free (Item : in out Result_Access);
end Research_Results;