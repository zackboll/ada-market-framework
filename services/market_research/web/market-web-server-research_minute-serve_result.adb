--  SPDX-License-Identifier: Apache-2.0

separate (Market.Web.Server.Research_Minute)
procedure Serve_Result
  (Route : Research_Route; Query : String; Data : Results.Result_Access;
   Check : not null access procedure (ID : String); Reply : in out Response)
is
   ID, Filter : Unbounded_String;
   After, Slot : Natural := 0;
   Seen_After, Seen_Slot, Is_Detail : Boolean := False;
   --  Rows that fit the unchanged response budgets at their widest: 128 KiB
   --  for bars, both equity views and both paired views, 64 KiB for the
   --  rest.
   Max_Rows : constant Positive :=
     (case Route is when Result_Bars => 256, when Result_Equity | Result_Sessions => 192,
                    when Result_Paired_Releases | Result_Paired_Sessions => 112,
                    when Result_Events => 48, when others => 64);
   Json : Builder (Reply.Content'Access);

   procedure Field (Name, Value : String) is
   begin
      if Name = "run_id" and then Length (ID) = 0 then
         ID := To_Unbounded_String (Value);
      elsif Name = "after" and then Route not in Result_Summary | Result_Comparison and then not Seen_After then
         After := (if Value = "0" then 0 else Queries.Limit_Value (Value, Max_Slots));
         Seen_After := True;
      elsif Name = "slot" and then Route in Result_Bars | Result_Events | Result_Decisions and then not Seen_Slot then
         Slot := Queries.Limit_Value (Value, R.Max_Series);
         Seen_Slot := True;
      elsif Name = "detail" and then Route = Result_Events and then Value = "1" and then not Is_Detail then
         Is_Detail := True;
      elsif Name = "disposition" and then Route = Result_Events and then Length (Filter) = 0
        and then Value in "fill" | "missing" | "insufficient_cash" | "deferred"
      then
         Filter := To_Unbounded_String (Value);
      else
         raise Queries.Invalid_Query;
      end if;
   end Field;

   procedure Exact (Name : Sparrow.UTF8_String; Value : M.Amount) is
   begin
      Text (Json, Name, M.Image (Value));
   end Exact;

   function Disposition_Of (Value : MP.Disposition) return String is
     (case Value is when MP.Filled => "fill", when MP.Missing_Opening => "missing",
                    when MP.Insufficient_Cash => "insufficient_cash");
   function Side_Of (Value : BT.Side) return String is (if Value = BT.Buy then "buy" else "sell");

   procedure Ratio (Name : Sparrow.UTF8_String; Value : MF.Metric) is
   begin
      if Value.Available then
         Text (Json, Name, Research_Report.Minute.Image (Value.Value));
      else
         Json.Null_Member (Name);
      end if;
   end Ratio;

   --  Curves of a loss are nonpositive on the wire.
   function Negated (Value : MF.Ratio) return MF.Ratio is (if Value = 0.0 then 0.0 else -Value);
   use type Results.Comparison_Access;
begin
   Queries.Read (Query, Field'Access);
   if Length (ID) = 0 or else (Route = Result_Bars and then Slot = 0) then
      raise Queries.Invalid_Query;
   end if;
   Check (To_String (ID));
   if Route in Result_Comparison .. Result_Paired_Sessions and then Data.Comparison = null then
      Error_Response (Reply, Not_Found, "no_comparison", "This run has no benchmark.");
      return;
   end if;
   declare
      View : Results.Result renames Data.all;
      Book : MP.Result renames View.Ledger.all;
      Totals : constant MF.Summary := Results.Performance (View);
      Warmup : constant Natural := MP.Release_Count (Book, R.Warm_Up);
      Total : constant Natural :=
        (case Route is when Result_Equity | Result_Paired_Releases => Totals.Releases.Count,
                       when Result_Sessions | Result_Paired_Sessions => Totals.Sessions.Count,
                       when Result_Bars => View.Releases, when Result_Events => MP.Event_Count (Book),
                       when Result_Decisions => View.Releases * View.Series, when others => 0);
      Seen, Last : Natural := 0;
      More : Boolean := False;

      function Row (Index : Positive) return Boolean is
      begin
         More := Seen = Max_Rows;
         if More then
            return False;
         end if;
         Seen := Seen + 1;
         Last := Index;
         Json.Begin_Object;
         Count (Json, "index", Index);
         return True;
      end Row;

      procedure Timing (Value : BT.Intraday.Minute_Timing; With_Sequence : Boolean := True) is
      begin
         if With_Sequence then
            Count (Json, "sequence", Value.Sequence);
         end if;
         Text (Json, "day", Value.Day);
         Count (Json, "interval", Value.Interval_Index);
      end Timing;

      procedure Write_Point (Point : MF.Point) is
         Account : constant MP.Balances := MP.Valuation_At (Book, Point.Last.Evaluation).Account;
      begin
         if Route = Result_Sessions then
            Count (Json, "first_evaluation", Point.First_Evaluation);
            Count (Json, "last_evaluation", Point.Last.Evaluation);
            Count (Json, "count", Point.Count);
            Json.Member ("any_stale", Point.Any_Stale);
         end if;
         Timing (Point.Last.Timing);
         Text (Json, "label", Point.Last.Timing.Label);
         Text (Json, "available_at", Point.Last.Timing.Available_At);
         Exact ("equity", Point.Last.Equity);
         Exact ("cash", Account.Cash);
         Exact ("invested", Account.Market_Value);
         Count (Json, "stale_held", Point.Stale_Held);
         Count (Json, "stale_flat", Point.Stale_Flat);
         Exact ("change", Point.Change);
         Ratio ("period_return", Point.Period_Return);
         Count (Json, "peak_evaluation", Point.Peak.Evaluation);
         Exact ("loss", Point.Loss);
         Text (Json, "drawdown", Research_Report.Minute.Image (Negated (Point.Drawdown_Fraction)));
      end Write_Point;

      --  One observation of both portfolios. The native comparison proved
      --  that their clocks agree, so the timing is written once.
      procedure Write_Pair (Pair : ML.Pair) is
         procedure Side (Name : Sparrow.UTF8_String; Point : MF.Point) is
         begin
            Json.Key (Name);
            Json.Begin_Object;
            Exact ("equity", Point.Last.Equity);
            Exact ("change", Point.Change);
            Ratio ("period_return", Point.Period_Return);
            Text (Json, "drawdown", Research_Report.Minute.Image (Negated (Point.Drawdown_Fraction)));
            Count (Json, "peak_evaluation", Point.Peak.Evaluation);
            Count (Json, "stale_held", Point.Stale_Held);
            Count (Json, "stale_flat", Point.Stale_Flat);
            if Route = Result_Paired_Sessions then
               Json.Member ("any_stale", Point.Any_Stale);
            end if;
            Json.End_Object;
         end Side;
         Point : MF.Point renames Pair.Strategy;
      begin
         if Route = Result_Paired_Sessions then
            Count (Json, "first_evaluation", Point.First_Evaluation);
            Count (Json, "last_evaluation", Point.Last.Evaluation);
            Count (Json, "count", Point.Count);
         end if;
         Timing (Point.Last.Timing);
         Text (Json, "label", Point.Last.Timing.Label);
         Text (Json, "available_at", Point.Last.Timing.Available_At);
         Side ("strategy", Pair.Strategy);
         Side ("benchmark", Pair.Benchmark);
         Text (Json, "strategy_wealth", Research_Report.Minute.Image (Pair.Strategy_Wealth));
         Text (Json, "benchmark_wealth", Research_Report.Minute.Image (Pair.Benchmark_Wealth));
         Ratio ("relative_wealth", Pair.Relative_Wealth);
         Ratio ("cumulative_return", Pair.Cumulative_Return);
         Ratio ("active_return", Pair.Active_Return);
         Ratio ("relative_drawdown", (if Pair.Drawdown.Available then (True, Negated (Pair.Drawdown.Value))
                                      else (Available => False)));
      end Write_Pair;

      procedure Write_Price (Item : Results.Cell; Info : BT.Intraday.Minute_Timing) is
         procedure Reading (Name : Sparrow.UTF8_String; Value : Market.Indicators.Value; Ready : Boolean) is
         begin
            if Ready then
               Text (Json, Name, Trim (Value'Image));
            else
               Json.Null_Member (Name);
            end if;
         end Reading;
         procedure Price (Name : Sparrow.UTF8_String; Value : Market.Bars.Price) is
         begin
            Exact (Name, M.Amount'Integer_Value (Value));
         end Price;
         Decision : constant BT.Intraday.Target_Intent := MP.Decision_At (Book, Info.Sequence, Slot);
      begin
         Timing (Info, With_Sequence => False);
         Text (Json, "available_at", Info.Available_At);
         Json.Member ("warmup", Info.Stage = R.Warm_Up);
         Json.Key ("bar");
         Json.Begin_Object;
         Text (Json, "timestamp", Info.Label);
         Price ("open", Item.Open);
         Price ("high", Item.High);
         Price ("low", Item.Low);
         Price ("close", Item.Close);
         Exact ("volume", M.Amount'Integer_Value (Item.Volume));
         Json.End_Object;
         Reading ("fast", Item.Fast, Item.Fast_Ready);
         Reading ("slow", Item.Slow, Item.Slow_Ready);
         if Decision.Present then
            Text (Json, "decision", Research_Report.Shares (Decision.Target));
         else
            Json.Null_Member ("decision");
         end if;
         if Item.Event = 0 then
            Json.Null_Member ("event");
         else
            declare
               Event : constant MP.Opening_Event := MP.Event_At (Book, Item.Event);
            begin
               Json.Key ("event");
               Json.Begin_Array;
               Json.Value (Long_Long_Integer (Item.Event));
               Json.Value (Sparrow.UTF8_String (Side_Of (Event.Direction)));
               Json.Value (Sparrow.UTF8_String (Disposition_Of (Event.Outcome)));
               Json.End_Array;
            end;
         end if;
      end Write_Price;

      procedure Write_Event (Event : MP.Opening_Event) is
         Info : constant BT.Intraday.Minute_Timing := MP.Minute_At (Book, Event.Sequence);
      begin
         Timing (Info);
         Count (Json, "slot", Event.Slot);
         Text (Json, "opens_at", Info.Label);
         Text (Json, "disposition", Disposition_Of (Event.Outcome));
         if Event.Pending.Present then
            Json.Key ("intent");
            Json.Begin_Object;
            Count (Json, "sequence", Event.Pending.Origin.Sequence);
            Text (Json, "label", Event.Pending.Origin.Label);
            Text (Json, "available_at", Event.Pending.Origin.Available_At);
            Text (Json, "target", Research_Report.Shares (Event.Pending.Target));
            Json.Member ("delay_seconds", Research_Report.Minute.Seconds_Between (Event.Pending.Origin.Available_At, Info.Label));
            Json.End_Object;
         else
            Json.Null_Member ("intent");
         end if;
         if Event.Outcome = MP.Missing_Opening then
            Json.Null_Member ("attempt");
         else
            Json.Key ("attempt");
            Json.Begin_Object;
            Text (Json, "side", Side_Of (Event.Direction));
            Text (Json, "quantity", Research_Report.Shares (Event.Quantity));
            Text (Json, "before", Research_Report.Shares (Event.Before));
            Text (Json, "after", Research_Report.Shares (Event.After));
            Exact ("open", M.Amount'Integer_Value (Event.Open_Price));
            Exact ("price", M.Amount'Integer_Value (Event.Execution_Price));
            Exact ("notional", Event.Notional);
            Exact ("commission", Event.Commission);
            Exact ("slippage", Event.Slippage);
            Exact ("cash_before", Event.Cash_Before);
            Exact ("cash_after", Event.Cash_After);
            Exact ("basis_before", Event.Basis_Before);
            Exact ("basis_after", Event.Basis_After);
            Exact ("released_basis", Event.Released_Basis);
            Exact ("realized_pnl", Event.Realized);
            Json.End_Object;
         end if;
      end Write_Event;

      procedure Write_Row (Index : Positive) is
      begin
         case Route is
            when Result_Equity | Result_Sessions =>
               if Row (Index) then
                  Write_Point (if Route = Result_Equity then Results.Release_At (View, Index)
                               else Results.Session_At (View, Index));
                  Json.End_Object;
               end if;
            when Result_Paired_Releases | Result_Paired_Sessions =>
               if Row (Index) then
                  Write_Pair (if Route = Result_Paired_Releases then MB.Release_At (View.Comparison.all, Index)
                              else MB.Session_At (View.Comparison.all, Index));
                  Json.End_Object;
               end if;
            when Result_Bars =>
               if View.Grid (Index, Slot).Present and then Row (Index) then
                  Write_Price (View.Grid (Index, Slot), MP.Minute_At (Book, Index));
                  Json.End_Object;
               end if;
            when Result_Events =>
               declare
                  Event : constant MP.Opening_Event := MP.Event_At (Book, Index);
               begin
                  if (Slot = 0 or else Slot = Event.Slot) and then
                    (Length (Filter) = 0 or else Filter = Disposition_Of (Event.Outcome) or else
                     (Filter = "deferred" and then Event.Outcome /= MP.Filled)) and then Row (Index)
                  then
                     Write_Event (Event);
                     Json.End_Object;
                  end if;
               end;
            when Result_Decisions =>
               declare
                  Sequence : constant Positive := (Index - 1) / View.Series + 1;
                  Series_Slot : constant Positive := (Index - 1) mod View.Series + 1;
                  Intent : constant BT.Intraday.Target_Intent := MP.Decision_At (Book, Sequence, Series_Slot);
               begin
                  if Intent.Present and then (Slot = 0 or else Slot = Series_Slot) and then Row (Index) then
                     Timing (MP.Minute_At (Book, Sequence));
                     Count (Json, "evaluation", Sequence - Warmup);
                     Count (Json, "slot", Series_Slot);
                     Text (Json, "label", Intent.Origin.Label);
                     Text (Json, "available_at", Intent.Origin.Available_At);
                     Text (Json, "target", Research_Report.Shares (Intent.Target));
                     Json.End_Object;
                  end if;
               end;
            when others => raise Program_Error;
         end case;
      end Write_Row;
   begin
      if After > Total or else Slot > View.Series or else
        (Is_Detail and then (not Seen_After or else After >= Total or else Length (Filter) > 0 or else Slot /= 0))
      then
         raise Queries.Invalid_Query;
      end if;
      Begin_Content (Reply, OK, Application_Json);
      Json.Begin_Object;
      Count (Json, "schema_version", 2);
      Text (Json, "run_id", To_String (ID));
      Text (Json, "run_sha256", View.Identity);
      --  Tells a client that the run has a comparison, and binds every
      --  comparison document to it.
      if View.Comparison /= null and then Route in Result_Summary | Result_Comparison .. Result_Paired_Sessions then
         Text (Json, "comparison_sha256", MB.Execution (View.Comparison.all).Comparison_ID);
      end if;
      if Route = Result_Summary then
         Count (Json, "releases", View.Releases);
         Count (Json, "warmup_releases", Warmup);
         Count (Json, "sessions", Totals.Sessions.Count);
         Count (Json, "events", MP.Event_Count (Book));
         Json.Key ("baseline");
         Json.Begin_Object;
         Exact ("capital", Totals.Baseline.Equity);
         Text (Json, "opens_at", Totals.Baseline.At_Time);
         Text (Json, "day", Totals.Baseline.Timing.Day);
         Json.End_Object;
         Json.Key ("report");
         Json.Raw_Value (Sparrow.UTF8_String (To_String (View.Summary)));
      elsif Route = Result_Comparison then
         Json.Key ("comparison");
         Json.Raw_Value (Sparrow.UTF8_String (To_String (View.Compared)));
      else
         Count (Json, "after", After);
         Count (Json, "extent", Total);
         if Route not in Result_Paired_Releases | Result_Paired_Sessions then
            Count (Json, "slot", Slot);
            if Slot > 0 then
               Json.Key ("series");
               Write_Key (Json, MP.Position_At (Book, Slot).Key);
            else
               Json.Null_Member ("series");
            end if;
            if Length (Filter) > 0 then
               Text (Json, "disposition", To_String (Filter));
            else
               Json.Null_Member ("disposition");
            end if;
         end if;
         Json.Key ("rows");
         Json.Begin_Array;
         for Index in After + 1 .. (if Is_Detail then After + 1 else Total) loop
            Write_Row (Index);
            exit when More;
         end loop;
         Json.End_Array;
         if More then
            Count (Json, "next_after", Last);
         else
            Json.Null_Member ("next_after");
         end if;
      end if;
      Json.End_Object;
      Finish (Json);
   end;
end Serve_Result;
