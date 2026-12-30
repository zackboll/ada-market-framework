--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Market.Backtest.Money;
with Market.Indicators.RSI;
with Market.Indicators.SMA;
with Market.Replay.Intraday.SQLite;
with Research_Report.Minute;
with Research_Simulation.Minute;

package body Research_Results.Minute is
   package B renames Market.Bars;
   use all type Research_Jobs.Phase;
   use type MP.Disposition, BT.Money.Amount;

   type Input_Access is access MR.Snapshot;
   procedure Free_Input is new Ada.Unchecked_Deallocation (MR.Snapshot, Input_Access);
   procedure Free_Ledger is new Ada.Unchecked_Deallocation (MP.Result, Ledger_Access);
   procedure Free_Report is new Ada.Unchecked_Deallocation (MF.Report, Report_Access);
   procedure Free_Comparison is new Ada.Unchecked_Deallocation (MB.Result, Comparison_Access);
   procedure Free_View is new Ada.Unchecked_Deallocation (Result, Result_Access);

   procedure Free (Item : in out Result_Access) is
   begin
      if Item /= null then
         Free_Ledger (Item.Ledger);
         Free_Report (Item.Report);
         Free_Comparison (Item.Comparison);
         Free_View (Item);
      end if;
   end Free;

   function Performance (Item : Result) return MF.Summary is
     (if Item.Comparison = null then MF.Summary_Of (Item.Report.all)
      else MB.Summary_Of (Item.Comparison.all).Strategy);
   function Release_At (Item : Result; Index : Positive) return MF.Point is
     (if Item.Comparison = null then MF.Release_At (Item.Report.all, Index)
      else MB.Release_At (Item.Comparison.all, Index).Strategy);
   function Session_At (Item : Result; Index : Positive) return MF.Point is
     (if Item.Comparison = null then MF.Session_At (Item.Report.all, Index)
      else MB.Session_At (Item.Comparison.all, Index).Strategy);

   --  Runs the passive portfolio against the borrowed snapshot. The native
   --  comparison frees the passive ledger before it returns.
   procedure Compare (Item : in out Result; Input : not null Input_Access; Settings : Research_Config.Minute.Configuration)
   is
      Times : aliased MB.Timings;
   begin
      Item.Comparison := new MB.Result'
        (MB.Compare
           (Item.Ledger.all, Input, Settings.Benchmark.Choice, Settings.Finance, Settings.Frequency, Settings.Frequency,
            Comparison_Limits, Times'Access));
      Item.Profile := Times;
      if MB.Execution (Item.Comparison.all).Passive_Runs /= 1 then
         raise Program_Error with "passive_run_count";
      end if;
   end Compare;

   --  Copies the admitted bars and calculates the overlays in one pass over
   --  the whole prefix. As in the strategies, a missing bar does not advance
   --  an indicator, and nothing resets at evaluation or a session boundary.
   procedure Project_Bars (Item : in out Result; Input : not null Input_Access; Choice : Rule) is
      Fast, Slow : array (1 .. Item.Series) of I.SMA.State;
      Index : array (1 .. Item.Series) of I.RSI.State;
      Cursor : MR.Session := MR.Initialize (Input);
      Batch : MR.Batch;

      procedure Save (Reading : I.Sample; Value : out I.Value; Ready : out Boolean) is
      begin
         Ready := Reading.Ready;
         Value := (if Ready then Reading.Amount else 0.0);
      end Save;
   begin
      for Slot in 1 .. Item.Series loop
         case Choice.Kind is
            when Dual_SMA =>
               I.SMA.Initialize (Fast (Slot), Choice.SMA.Fast);
               I.SMA.Initialize (Slow (Slot), Choice.SMA.Slow);
            when RSI => I.RSI.Initialize (Index (Slot), Choice.RSI_Settings.Period);
            when Cash | Buy_Hold => null;
         end case;
      end loop;
      for Sequence in 1 .. Item.Releases loop
         MR.Advance (Cursor, Batch);
         for Slot in 1 .. Item.Series loop
            if MR.Available (Batch, Slot) then
               declare
                  Bar : constant B.Bar := MR.Observation (Batch, Slot);
                  Target : Cell renames Item.Grid (Sequence, Slot);
               begin
                  Target.Present := True;
                  Target.Open := B.Open_Price (Bar);
                  Target.High := B.High_Price (Bar);
                  Target.Low := B.Low_Price (Bar);
                  Target.Close := B.Close_Price (Bar);
                  Target.Volume := B.Trade_Volume (Bar);
                  case Choice.Kind is
                     when Dual_SMA =>
                        I.SMA.Update (Fast (Slot), Bar);
                        I.SMA.Update (Slow (Slot), Bar);
                        Save (I.SMA.Current (Fast (Slot)), Target.Fast, Target.Fast_Ready);
                        Save (I.SMA.Current (Slow (Slot)), Target.Slow, Target.Slow_Ready);
                     when RSI =>
                        I.RSI.Update (Index (Slot), Bar);
                        Save (I.RSI.Current (Index (Slot)), Target.Fast, Target.Fast_Ready);
                     when Cash | Buy_Hold => null;
                  end case;
               end;
            end if;
         end loop;
      end loop;
   end Project_Bars;

   procedure Link_Events (Item : in out Result) is
   begin
      for Index in 1 .. MP.Event_Count (Item.Ledger.all) loop
         declare
            Event : constant MP.Opening_Event := MP.Event_At (Item.Ledger.all, Index);
            Target : Cell renames Item.Grid (Event.Sequence, Event.Slot);
         begin
            if (Event.Outcome = MP.Missing_Opening) = Target.Present or else Target.Event /= 0 then
               raise Program_Error with "projected_event_mismatch";
            elsif Event.Outcome /= MP.Missing_Opening then
               Target.Event := Index;
            end if;
         end;
      end loop;
   end Link_Events;

   function Execute
     (Settings : Research_Config.Minute.Configuration; Calendar : MC.Schedule;
      Progress : not null access procedure (Current : Phase)) return Result_Access
   is
      Size : Geometry;
      Input : Input_Access;
      Item : Result_Access;
   begin
      Progress (Capturing);
      Size := Measure (Settings.Scope, Calendar);
      if not Fits (Size, Settings.Series) then
         raise Too_Large;
      end if;
      if Settings.Benchmark.Enabled then
         ML.Admit (Size.Releases - Size.Warm_Up, 1, Comparison_Limits.Rows);
      end if;
      Input := new MR.Snapshot;
      MR.SQLite.Capture
        (Input.all, U.To_String (Settings.Database), Settings.Scope, Calendar, Settings.Keys,
         (Releases => Max_Releases, Slots => Max_Slots, Observations => Max_Slots, others => <>));
      if MR.Totals (Input.all).Releases /= Size.Releases then
         raise Program_Error with "schedule_size_mismatch";
      end if;
      Progress (Simulating);
      Item := new Result (Size.Releases, Settings.Series);
      Item.Ledger := new MP.Result'(Research_Simulation.Minute.Run (Input, Settings));
      if Settings.Benchmark.Enabled then
         Progress (Comparing);
         Compare (Item.all, Input, Settings);
      end if;
      Progress (Hashing);
      declare
         --  The comparison has already hashed the same trace.
         Trace : constant Research_Report.Digest :=
           (if Item.Comparison = null then Research_Report.Minute.Trace_Digest (Item.Ledger.all)
            else MB.Execution (Item.Comparison.all).Strategy_Trace);
      begin
         Item.Identity := Research_Report.Minute.Identity (Item.Ledger.all, Settings, Trace);
         Progress (Projecting);
         if Item.Comparison = null then
            Item.Report := new MF.Report'(MF.Analyze (Item.Ledger.all, Settings.Frequency));
         end if;
         Project_Bars (Item.all, Input, Settings.Strategy);
         Free_Input (Input);
         Link_Events (Item.all);
         declare
            Totals : constant MF.Summary := Performance (Item.all);
         begin
            if Totals.Releases.Count /= MP.Valuation_Count (Item.Ledger.all)
              or else Totals.Ending_Equity /= MP.Summary (Item.Ledger.all).Final.Equity
            then
               raise Program_Error with "performance_mismatch";
            end if;
            Item.Summary := U.To_Unbounded_String
              (Research_Report.Minute.Summary (Item.Ledger.all, Totals, Settings, Trace, Item.Identity));
            if Item.Comparison /= null then
               Item.Compared := U.To_Unbounded_String
                 (Research_Report.Minute.Comparison (Item.Comparison.all, Item.Ledger.all));
            end if;
         end;
      end;
      return Item;
   exception
      when others =>
         Free_Input (Input);
         Free (Item);
         raise;
   end Execute;
end Research_Results.Minute;
