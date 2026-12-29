--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Research_Config.Minute;

package Research_Results.Minute is
   --  One minute run: captured once from SQLite, simulated once with
   --  `Research_Simulation.Minute`, analyzed, hashed and projected. The
   --  admitted bars are copied into a grid for constant-time paging, and the
   --  snapshot is released before publication. With a benchmark, one passive
   --  portfolio runs against the same snapshot, and its comparison becomes
   --  part of the result; a failure there discards the whole run. The research task owns a
   --  result until it is published; readers then borrow immutable data on the
   --  reactor. Internal to the research terminal composition.
   use Research_Config.Minute;

   --  Simulated ledger, owned by a `Result`.
   type Ledger_Access is access MP.Result;
   --  Release and session performance, owned by a `Result`.
   type Report_Access is access MF.Report;
   --  Passive comparison, owned by a `Result`.
   type Comparison_Access is access MB.Result;

   --  One series at one scheduled minute. Prices and readings are
   --  meaningless unless Present; a reading also needs its ready flag.
   --  @field Present The admitted input has this bar.
   --  @field Open Opening price.
   --  @field High Highest price.
   --  @field Low Lowest price.
   --  @field Close Closing price.
   --  @field Volume Traded volume.
   --  @field Fast Fast moving average, or the RSI value.
   --  @field Slow Slow moving average.
   --  @field Fast_Ready Fast holds a value.
   --  @field Slow_Ready Slow holds a value.
   --  @field Event Index of the attempt at this opening, or 0.
   type Cell is record
      Present : Boolean := False;
      Open, High, Low, Close : Market.Bars.Price := 0.0;
      Volume : Market.Bars.Volume := 0.0;
      Fast, Slow : I.Value := 0.0;
      Fast_Ready, Slow_Ready : Boolean := False;
      Event : Natural := 0;
   end record;
   --  Cells by scheduled sequence and canonical slot.
   type Cells is array (Positive range <>, Positive range <>) of Cell;

   --  A published run.
   --  @field Releases Scheduled releases, including warm-up.
   --  @field Series Selected series.
   --  @field Ledger Settlement evidence.
   --  @field Report Performance of both observation views; null with a
   --    Comparison, which already contains it. Use `Performance`,
   --    `Release_At` and `Session_At`.
   --  @field Comparison Passive comparison, or null without a benchmark.
   --  @field Compared Encoded comparison object; empty without one.
   --  @field Profile Stage times of the comparison, if there is one.
   --  @field Summary Encoded report object.
   --  @field Identity Content identity of the run.
   --  @field Grid Admitted bars with their overlays.
   type Result (Releases, Series : Positive) is limited record
      Ledger : Ledger_Access;
      Report : Report_Access;
      Comparison : Comparison_Access;
      Compared : U.Unbounded_String;
      Profile : MB.Timings;
      Summary : U.Unbounded_String;
      Identity : Research_Report.Digest;
      Grid : Cells (1 .. Releases, 1 .. Series);
   end record;
   --  Owned by the research task until published, then by the slot.
   type Result_Access is access Result;

   --  Performance summary of the strategy.
   --  @param Item Published run.
   --  @return Statistics of both views.
   function Performance (Item : Result) return MF.Summary;

   --  One evaluation release of the strategy.
   --  @param Item Published run.
   --  @param Index Evaluation number from 1.
   --  @return Its point.
   function Release_At (Item : Result; Index : Positive) return MF.Point;

   --  One trading session of the strategy.
   --  @param Item Published run.
   --  @param Index Represented session number from 1.
   --  @return Its endpoint.
   function Session_At (Item : Result; Index : Positive) return MF.Point;

   --  Captures with a fresh read-only connection, closes it, runs the
   --  strategy once and then its benchmark, if any, once, and builds the
   --  retained view. A failure reclaims every allocation.
   --  @param Settings Settings accepted by `Research_Config.Minute`.
   --  @param Calendar Trusted schedule.
   --  @param Progress Called at the start of each phase.
   --  @return The run. Exceptions of capture, simulation, analysis and
   --  encoding propagate.
   --  @exception Program_Error The views of the run disagree.
   function Execute
     (Settings : Research_Config.Minute.Configuration; Calendar : MC.Schedule;
      Progress : not null access procedure (Current : Phase)) return Result_Access;

   --  Frees a run and everything it owns.
   --  @param Item Run to free, or null; null afterwards.
   procedure Free (Item : in out Result_Access);
end Research_Results.Minute;
