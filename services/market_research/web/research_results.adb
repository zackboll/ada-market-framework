--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Market.Backtest.Money;
with Market.Bars;
with Market.Indicators.RSI;
with Market.Indicators.SMA;
with Market.Replay.SQLite;
with Research_Simulation;

package body Research_Results is
   package M renames BT.Money;
   use all type Research_Jobs.Phase;
   use type F.Ratio, M.Amount, P.Disposition;

   procedure Free_Input is new Ada.Unchecked_Deallocation (R.Snapshot, Input_Access);
   procedure Free_Portfolio is new Ada.Unchecked_Deallocation (P.Result, Portfolio_Access);
   procedure Free_View is new Ada.Unchecked_Deallocation (Result, Result_Access);

   procedure Free (Item : in out Result_Access) is
   begin
      if Item /= null then
         Free_Input (Item.Input);
         Free_Portfolio (Item.Portfolio);
         Free_View (Item);
      end if;
   end Free;

   procedure Project_Indicators (Item : in out Result; Choice : Rule) is
   begin
      if Choice.Kind not in Dual_SMA | RSI then
         return;
      end if;
      --  Project one complete instrument at a time. Missing observations do
      --  not advance state, and no reset occurs at the evaluation boundary.
      for Slot in 1 .. Item.Series loop
         declare
            Fast, Slow : I.SMA.State;
            RSI_State : I.RSI.State;
            Sequence : Positive := 1;
            procedure Read (Bar : Market.Bars.Bar) is
               Sample : Bar_Projection renames Item.Grid (Sequence, Slot);
               procedure Save (Reading : I.Sample; Value : out I.Value; Ready : out Boolean) is
               begin
                  Ready := Reading.Ready;
                  Value := (if Ready then Reading.Amount else 0.0);
               end Save;
            begin
               case Choice.Kind is
                  when Dual_SMA =>
                     I.SMA.Update (Fast, Bar);
                     I.SMA.Update (Slow, Bar);
                     Save (I.SMA.Current (Fast), Sample.Fast, Sample.Fast_Ready);
                     Save (I.SMA.Current (Slow), Sample.Slow, Sample.Slow_Ready);
                  when RSI =>
                     I.RSI.Update (RSI_State, Bar);
                     Save (I.RSI.Current (RSI_State), Sample.Fast, Sample.Fast_Ready);
                  when others => raise Program_Error;
               end case;
            end Read;
         begin
            if Choice.Kind = Dual_SMA then
               I.SMA.Initialize (Fast, Choice.SMA.Fast);
               I.SMA.Initialize (Slow, Choice.SMA.Slow);
            else
               I.RSI.Initialize (RSI_State, Choice.RSI_Settings.Period);
            end if;
            for Index in 1 .. Item.Sessions loop
               Sequence := Index;
               R.Visit_Observation (Item.Input.all, Index, Slot, Read'Access);
            end loop;
         end;
      end loop;
   end Project_Indicators;

   procedure Project (Item : in out Result; Choice : Rule) is
      Book : P.Result renames Item.Portfolio.all;
      Maximum : constant F.Drawdown_Extent := P.Summary (Book).Metrics.Maximum_Drawdown;
      Peak : M.Amount := P.Initial_Balances (Book).Equity;
      Peak_At : Market.Collection.Timestamp :=
        (if Maximum.Has_Loss then P.Session_At (Book, P.Release_Count (Book, R.Warm_Up) + 1).Opening.Opens_At
         else (others => ' '));
      Matched_Trough : Boolean := not Maximum.Has_Loss and then Maximum.Magnitude = 0.0;
   begin
      for Index in 1 .. P.Release_Count (Book, R.Evaluation) loop
         declare
            Value : constant P.Valuation := P.Valuation_At (Book, Index);
            Prior_Peak : constant M.Amount := Peak;
            Loss : M.Amount;
         begin
            F.Drawdown_Step (Peak, Value.Account.Equity, Loss);
            if Peak > Prior_Peak then
               Peak_At := Value.At_Time;
            end if;
            Item.Curve (Index) := (if Loss = 0 then 0.0 else -(F.Ratio (Loss) / F.Ratio (Peak)));
            --  Performance orders exact loss fractions. Check its selected row,
            --  not the minimum of the rounded projections, which can reorder near ties.
            if Maximum.Has_Loss and then Value.At_Time = Maximum.Trough_At then
               Matched_Trough := Loss > 0 and then Peak_At = Maximum.Peak_At and then
                 Item.Curve (Index) = -Maximum.Magnitude;
            elsif not Maximum.Has_Loss and then Loss /= 0 then
               raise Program_Error with "unexpected_projected_drawdown";
            end if;
         end;
      end loop;
      if not Matched_Trough then
         raise Program_Error with "projected_drawdown_mismatch";
      end if;
      for Index in 1 .. P.Event_Count (Book) loop
         declare
            Event : constant P.Opening_Event := P.Event_At (Book, Index);
         begin
            if Event.Outcome = P.Filled then
               Item.Grid (Event.Sequence, Event.Slot).Fill := Index;
            end if;
         end;
      end loop;
      Project_Indicators (Item, Choice);
   end Project;

   function Execute
     (Settings : Configuration; Calendar : Market.Collection.Session_Calendar;
      Progress : not null access procedure (Current : Phase)) return Result_Access
   is
      Item : Result_Access;
   begin
      Progress (Capturing);
      Validate_Schedule (Settings.Scope, Calendar, Settings.Schedule);
      Item := new Result (Settings.Sessions, Settings.Series);
      Item.Input := new R.Snapshot;
      R.SQLite.Capture (Item.Input.all, U.To_String (Settings.Database), Settings.Scope, Calendar, Settings.Keys);
      Progress (Simulating);
      Item.Portfolio := new P.Result'(Research_Simulation.Run (Item.Input, Settings));
      Progress (Hashing);
      declare
         Trace_Hash : constant Research_Report.Digest := Research_Report.Trace_Digest (Item.Portfolio.all);
      begin
         Progress (Projecting);
         Project (Item.all, Settings.Strategy);
         Item.Summary := U.To_Unbounded_String
           (Research_Report.Web_Summary (Item.Portfolio.all, Settings, Trace_Hash, Item.Identity));
      end;
      if U.Length (Item.Summary) > 65_536 - 256 then
         raise Program_Error;
      end if;
      return Item;
   exception
      when others =>
         Free (Item);
         raise;
   end Execute;
end Research_Results;