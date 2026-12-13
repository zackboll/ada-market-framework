--  SPDX-License-Identifier: Apache-2.0

separate (Market.Web.Server.Research)
procedure Serve_Result (Route : Research_Route; Query : String; Item : Jobs.Status; Reply : in out Response) is
   ID : Unbounded_String;
   After, Slot : Natural := 0;
   Filter : Unbounded_String;
   Seen_After, Seen_Slot : Boolean := False;
   Is_Detail : Boolean := False;
   Max_Rows : constant Positive := (if Route in Result_Equity | Result_Bars then 256 else 64);
   Json : Builder (Reply.Content'Access);

   function Cursor (Value : String; Maximum : Natural) return Natural is
   begin
      if Value = "0" then
         return 0;
      end if;
      return Queries.Limit_Value (Value, Maximum);
   end Cursor;

   procedure Field (Name, Value : String) is
   begin
      if Name = "run_id" and then Length (ID) = 0 then
         ID := To_Unbounded_String (Value);
      elsif Name = "after" and then Route /= Result_Summary and then not Seen_After then
         After := Cursor (Value, R.Max_Observations);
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

   function Disposition_Of (Value : P.Disposition) return String is
     (case Value is when P.Filled => "fill", when P.Missing_Opening => "missing",
                    when P.Insufficient_Cash => "insufficient_cash");

   procedure Write_Intent (Intent : BT.Target_Intent) is
   begin
      if Intent.Present then
         Json.Begin_Object;
         Count (Json, "sequence", Intent.Origin.Sequence);
         Text (Json, "available_at", Intent.Origin.Available_At);
         Text (Json, "target", Research_Report.Shares (Intent.Target));
         Json.End_Object;
      else
         Json.Null_Value;
      end if;
   end Write_Intent;
begin
   Queries.Read (Query, Field'Access);
   if Length (ID) = 0 or else (Route = Result_Bars and then Slot = 0) then
      raise Queries.Invalid_Query;
   elsif Revision_Of (To_String (ID)) /= Item.Number or else Item.Current /= Jobs.Completed then
      raise Invalid_Reference;
   end if;
   declare
      View : Results.Result renames Item.Data.all;
      Book : P.Result renames View.Portfolio.all;
      Valuations : constant Natural := P.Release_Count (Book, R.Evaluation);
      Warmup : constant Natural := P.Release_Count (Book, R.Warm_Up);
      Total : constant Natural :=
        (case Route is when Result_Equity => Valuations, when Result_Bars => View.Sessions,
                       when Result_Events => P.Event_Count (Book), when Result_Decisions => View.Sessions * View.Series,
                       when others => 0);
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

      procedure Write_Valuation (Index : Positive) is
         Value : constant P.Valuation := P.Valuation_At (Book, Index);
      begin
         Count (Json, "sequence", Value.Sequence);
         Text (Json, "date", Value.Day);
         Text (Json, "available_at", Value.At_Time);
         Exact ("equity", Value.Account.Equity);
         Exact ("cash", Value.Account.Cash);
         Exact ("invested", Value.Account.Market_Value);
         Count (Json, "stale_holdings", Value.Stale_Holdings);
         Text (Json, "drawdown", Trim (View.Curve (Index)'Image));
      end Write_Valuation;

      procedure Write_Price (Bar : Market.Bars.Bar; Index : Positive) is
         Projection : Results.Bar_Projection renames View.Grid (Index, Slot);
         Session : constant BT.Session_Timing := P.Session_At (Book, Index);
         procedure Write_Reading (Name : Sparrow.UTF8_String; Value : Results.I.Value; Ready : Boolean) is
         begin
            if Ready then
               Text (Json, Name, Trim (Value'Image));
            else
               Json.Null_Member (Name);
            end if;
         end Write_Reading;
      begin
         Text (Json, "available_at", Session.Completed_Bar.Eligible_UTC);
         Json.Member ("warmup", Session.Stage = R.Warm_Up);
         Json.Key ("bar");
         Write_Bar (Json, Bar);
         Write_Reading ("fast", Projection.Fast, Projection.Fast_Ready);
         Write_Reading ("slow", Projection.Slow, Projection.Slow_Ready);
         if Projection.Fill = 0 then
            Json.Null_Member ("fill");
         else
            Json.Key ("fill");
            Json.Begin_Array;
            Json.Value (Long_Long_Integer (Projection.Fill));
            Json.Value (Sparrow.UTF8_String'(if P.Event_At (Book, Projection.Fill).Direction = BT.Buy
                                            then "buy" else "sell"));
            Json.End_Array;
         end if;
      end Write_Price;

      procedure Write_Event (Event : P.Opening_Event) is
         Opening : constant BT.Session_Opening := P.Session_At (Book, Event.Sequence).Opening;
      begin
         Count (Json, "sequence", Event.Sequence);
         Count (Json, "slot", Event.Slot);
         Text (Json, "date", Opening.Day);
         Text (Json, "opens_at", Opening.Opens_At);
         Text (Json, "disposition", Disposition_Of (Event.Outcome));
         Json.Key ("intent");
         Write_Intent (Event.Intent);
         Json.Key ("attempt");
         if Event.Outcome = P.Missing_Opening then
            Json.Null_Value;
         else
            Json.Begin_Object;
            Text (Json, "side", (if Event.Direction = BT.Buy then "buy" else "sell"));
            Text (Json, "quantity", Research_Report.Shares (Event.Quantity));
            Text (Json, "before", Research_Report.Shares (Event.Before));
            Text (Json, "after", Research_Report.Shares (Event.After));
            Exact ("open", M.Amount'Integer_Value (Event.Open_Price));
            Exact ("price", M.Amount'Integer_Value (Event.Execution_Price));
            Exact ("notional", Event.Notional);
            Exact ("commission", Event.Commission);
            Exact ("realized_pnl", Event.Realized);
            Exact ("cash_after", Event.Cash_After);
            Json.End_Object;
         end if;
      end Write_Event;

      procedure Write_Row (Index : Positive) is
         procedure Price (Bar : Market.Bars.Bar) is
         begin
            if Row (Index) then
               Write_Price (Bar, Index);
               Json.End_Object;
            end if;
         end Price;
      begin
         case Route is
            when Result_Equity =>
               if Row (Index) then
                  Write_Valuation (Index);
                  Json.End_Object;
               end if;
            when Result_Bars => R.Visit_Observation (View.Input.all, Index, Slot, Price'Access);
            when Result_Events =>
               declare
                  Event : constant P.Opening_Event := P.Event_At (Book, Index);
               begin
                  if (Slot = 0 or else Slot = Event.Slot) and then
                    (Length (Filter) = 0 or else Filter = Disposition_Of (Event.Outcome) or else
                     (Filter = "deferred" and then Event.Outcome /= P.Filled)) and then Row (Index)
                  then
                     Write_Event (Event);
                     Json.End_Object;
                  end if;
               end;
            when Result_Decisions =>
               declare
                  Sequence : constant Positive := (Index - 1) / View.Series + 1;
                  Series_Slot : constant Positive := (Index - 1) mod View.Series + 1;
                  Intent : constant BT.Target_Intent := P.Decision_At (Book, Sequence, Series_Slot);
               begin
                  if Intent.Present and then (Slot = 0 or else Slot = Series_Slot) and then Row (Index) then
                     Count (Json, "slot", Series_Slot);
                     Json.Key ("intent");
                     Write_Intent (Intent);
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
      Count (Json, "schema_version", 1);
      Text (Json, "run_id", Run_ID (Item.Number));
      Text (Json, "run_sha256", View.Identity);
      if Route = Result_Summary then
         Count (Json, "sessions", View.Sessions);
         Count (Json, "warmup_sessions", Warmup);
         Count (Json, "events", P.Event_Count (Book));
         Json.Key ("baseline");
         Json.Begin_Object;
         Exact ("capital", P.Initial_Balances (Book).Equity);
         if Valuations = 0 then
            Json.Null_Member ("opens_at");
         else
            Text (Json, "opens_at", P.Session_At (Book, Warmup + 1).Opening.Opens_At);
         end if;
         Json.End_Object;
         Json.Key ("report");
         Json.Raw_Value (Sparrow.UTF8_String (To_String (View.Summary)));
      else
         Count (Json, "after", After);
         Count (Json, "extent", Total);
         Count (Json, "slot", Slot);
         if Slot > 0 then
            Json.Key ("series");
            Write_Key (Json, R.Key_At (View.Input.all, Slot));
         else
            Json.Null_Member ("series");
         end if;
         if Length (Filter) > 0 then
            Text (Json, "disposition", To_String (Filter));
         else
            Json.Null_Member ("disposition");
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