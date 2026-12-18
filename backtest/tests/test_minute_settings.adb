--  SPDX-License-Identifier: Apache-2.0

--  Check per-run settings ownership with the docs/intraday-portfolio.md
--  synthetic example. Use --account for the account suite; nonzero on error.
with Ada.Command_Line;
with Ada.Exceptions;
with GNAT.SHA256;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Minute_Settings is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (30 .. 39) of Market.Bars.Price;
      Opens : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 10.0, 0.0, 10.0, 10.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 0.0, 22.0, 22.0]);
      Closes : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 11.0, 0.0, 12.0, 13.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 21.0, 21.0, 22.0, 19.0, 18.0, 0.0, 22.0, 22.0]);
      use Market.Bars;
      Sent : Natural := 0;
   begin
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, Price'Max (P, Closes (I)), Price'Min (P, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   package X renames Market.Backtest.Intraday.Portfolios;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package Money renames Market.Backtest.Money;
   use type X.Configuration, X.Balances, X.Position, X.Statistics, X.Valuation,
     X.Opening_Event, X.Closing_Mark, Market.Backtest.Intraday.Target_Intent,
     Money.Amount, Market.Bars.Price, S.Run_Outcome;

   Standard_Inputs : constant X.Configuration :=
     (Money.Parse ("100"), 10.0, (Money.Parse ("1"), 0), 0,
      X.Cash_Constrained_Next_Eligible_Minute_Open);
   Alternate : constant X.Configuration :=
     (Money.Parse ("200"), 6.0, (Money.Parse ("0.50"), 100), 100,
      X.Cash_Constrained_Next_Eligible_Minute_Open);
   type Change is (Control, Final_Capital, First_Ceiling, At_Start, Warm_Fee,
                   Mid_Rate, Mid_Slip, Mid_All);
   type Rule is limited new S.Intraday.Strategy with record
      Config : X.Configuration := Standard_Inputs;
      Action : Change := Control;
      Calls, Starts, Finishes : Natural := 0;
      Status : S.Run_Outcome := S.Failed;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
      if Self.Action = At_Start then
         Self.Config := Alternate;
      end if;
   end Start;

   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set)
   is
      procedure Request (Slot : Positive; Shares : S.Quantity) is
      begin
         S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      Self.Calls := Self.Calls + 1;
      case M.Information (Batch).Sequence is
         when 1 =>
            if Self.Action = Warm_Fee then
               Self.Config.Commission.Fixed := Money.Parse ("3");
            end if;
         when 2 =>
            Request (2, 3.0);
            Request (1, 6.0);
            if Self.Action = First_Ceiling then
               Self.Config.Ceiling := 0.0;
            end if;
         when 3 =>
            case Self.Action is
               when Mid_Rate => Self.Config.Commission.Rate := 250;
               when Mid_Slip => Self.Config.Slippage := 150;
               when Mid_All => Self.Config := Alternate;
               when others => null;
            end case;
         when 4 => Request (1, 2.0);
         when 5 => Request (2, 0.0);
         when 10 =>
            Request (1, 0.0);
            if Self.Action = Final_Capital then
               Self.Config.Starting_Capital := Money.Parse ("200");
            end if;
         when others => null;
      end case;
   end On_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Status := Outcome;
   end Finish;

   procedure Check (OK : Boolean; Label : String) is
   begin
      if not OK then
         raise Program_Error with Label;
      end if;
   end Check;

   function Trace (Item : X.Result) return String is
      Buffer : Unbounded_String;
      procedure Write (Chunk : String) is
      begin
         Append (Buffer, Chunk);
      end Write;
   begin
      X.Write_Trace (Item, Write'Access);
      return To_String (Buffer);
   end Trace;

   procedure Reconcile (Item : X.Result; Inputs : X.Configuration) is
      Stats : constant X.Statistics := X.Summary (Item);
      Initial : constant X.Balances := X.Initial_Balances (Item);
   begin
      Check (X.Settings_Of (Item) = Inputs, "admitted settings");
      Check (X.Settings_Of (Item).Starting_Capital = Initial.Cash, "initial cash");
      Check (Stats.Net_Profit = Stats.Final.Equity - Initial.Equity, "profit vs initial equity");
      Check (Stats.Net_Profit = Stats.Final.Realized + Stats.Final.Unrealized, "profit vs gains");
   end Reconcile;

   procedure Compare (Item, Expected : X.Result) is
      Actual_Wire : constant String := Trace (Item);
      Control_Wire : constant String := Trace (Expected);
      Hash : constant String := GNAT.SHA256.Digest (Actual_Wire);
   begin
      Reconcile (Item, X.Settings_Of (Expected));
      Check (X.Initial_Balances (Item) = X.Initial_Balances (Expected), "initial balances");
      Check (X.Instrument_Count (Item) = 2 and X.Event_Count (Item) = X.Event_Count (Expected)
             and X.Valuation_Count (Item) = 9, "geometry");
      for Slot in 1 .. 2 loop
         for N in 1 .. 10 loop
            Check (X.Decision_At (Item, N, Slot) = X.Decision_At (Expected, N, Slot), "decision");
            Check (X.Mark_At (Item, N, Slot) = X.Mark_At (Expected, N, Slot), "mark");
         end loop;
         Check (X.Position_At (Item, Slot) = X.Position_At (Expected, Slot), "position and basis");
      end loop;
      for J in 1 .. X.Event_Count (Item) loop
         Check (X.Event_At (Item, J) = X.Event_At (Expected, J), "event");
      end loop;
      for J in 1 .. X.Valuation_Count (Item) loop
         Check (X.Valuation_At (Item, J) = X.Valuation_At (Expected, J), "valuation");
      end loop;
      Check (X.Summary (Item) = X.Summary (Expected), "summary");
      Check (Actual_Wire = Control_Wire, "trace");
      Check (Hash = GNAT.SHA256.Digest (Control_Wire), "SHA-256");
   end Compare;

   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased M.Snapshot;

   function Simulate (Action : Change; Inputs : X.Configuration) return X.Result is
      Instance : Rule;
      Expected : X.Configuration := Inputs;
   begin
      Instance.Config := Inputs;
      Instance.Action := Action;
      case Action is
         when Control => null;
         when Final_Capital => Expected.Starting_Capital := Money.Parse ("200");
         when First_Ceiling => Expected.Ceiling := 0.0;
         when At_Start | Mid_All => Expected := Alternate;
         when Warm_Fee => Expected.Commission.Fixed := Money.Parse ("3");
         when Mid_Rate => Expected.Commission.Rate := 250;
         when Mid_Slip => Expected.Slippage := 150;
      end case;
      --  Pass the component itself, not a separate constant copy.
      return Item : X.Result := X.Run (Input'Access, Instance, Instance.Config) do
         Check (Instance.Config = Expected and (Action = Control or Expected /= Inputs), "callback mutation");
         Check (Instance.Starts = 1 and Instance.Calls = 10 and Instance.Finishes = 1
                and Instance.Status = S.Completed, "lifecycle");
      end return;
   exception
      when Market.Backtest.Execution_Failure =>
         Check (Instance.Config = Expected, "mutation before failed acceptance");
         raise;
   end Simulate;

   procedure Report (Action : Change; Item : X.Result) is
      Stats : constant X.Statistics := X.Summary (Item);
   begin
      Ada.Text_IO.Put_Line
        (Action'Image & " initial=" & Money.Image (X.Initial_Balances (Item).Cash)
         & " admitted=" & Money.Image (X.Settings_Of (Item).Starting_Capital)
         & " equity=" & Money.Image (Stats.Final.Equity) & " profit=" & Money.Image (Stats.Net_Profit));
   end Report;

   procedure Feedback is separate;

   procedure Verify is
      Reference : constant X.Result := Simulate (Control, Standard_Inputs);
      Failed : Boolean := False;
   begin
      Report (Control, Reference);
      Reconcile (Reference, Standard_Inputs);
      Check (X.Summary (Reference).Final.Equity = Money.Parse ("116")
             and X.Summary (Reference).Net_Profit = Money.Parse ("16"), "fixture");
      for Action in Final_Capital .. Mid_All loop
         --  Keep the two independent review reproducers observable in one run.
         begin
            declare
               Item : constant X.Result := Simulate (Action, Standard_Inputs);
            begin
               Report (Action, Item);
               Compare (Item, Reference);
            end;
         exception
            when E : others =>
               Failed := True;
               Ada.Text_IO.Put_Line (Action'Image & " failed: " & Ada.Exceptions.Exception_Name (E)
                                     & ": " & Ada.Exceptions.Exception_Message (E));
         end;
      end loop;
      Check (not Failed, "configuration isolation");

      declare
         Other : constant X.Result := Simulate (Control, Alternate);
         Buy : constant X.Opening_Event := X.Event_At (Other, 2);
         task type Worker (Use_Alternate : Boolean) is
            entry Join (Success : out Boolean);
         end Worker;
         task body Worker is
            OK : Boolean := False;
         begin
            begin
               if Use_Alternate then
                  Compare (Simulate (First_Ceiling, Alternate), Other);
               else
                  Compare (Simulate (At_Start, Standard_Inputs), Reference);
               end if;
               OK := True;
            exception
               when others => null;
            end;
            accept Join (Success : out Boolean) do
               Success := OK;
            end Join;
         end Worker;
         A : Worker (False);
         B : Worker (True);
         First_OK, Second_OK : Boolean;
      begin
         A.Join (First_OK);
         B.Join (Second_OK);
         Check (First_OK and Second_OK, "concurrent settings");
         Reconcile (Other, Alternate);
         --  Six shares at 10.10: fixed 0.50 plus 1% of 60.60.
         Check (Buy.Execution_Price = 10.10 and Buy.Commission = Money.Parse ("1.106")
                and Buy.Cash_After = Money.Parse ("138.294"), "new inputs not honored");
      end;
   end Verify;
begin
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
   M.Admit (Input, (Stamp (30), Stamp (31), Stamp (39), 60, Stamp (41), Market.Replay.Allow_Missing),
            Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--account" then
      Feedback;
   end if;
   Verify;
   Ada.Text_IO.Put_Line ("minute portfolio: admitted settings and concurrent isolation passed");
end Test_Minute_Settings;
