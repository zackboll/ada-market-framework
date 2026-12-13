--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Test_Account_Feedback is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package C renames D.C;
   package B renames D.B;
   package K renames D.S;
   package S renames Market.Strategies;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package T renames BT.Costs;
   package Z renames BT.Sizing;
   use type S.Quantity, S.Run_Outcome, B.Price, M.Amount, K.Series, R.Phase, R.Release, P.Balances, P.Disposition;

   procedure Sizing is
      Step : constant S.Target_Quantity := 0.00000001;
      Max : constant S.Target_Quantity := S.Target_Quantity'Last;
      Max_Ticks : constant M.Amount := 999_999_999_999_999_999;

      procedure Invalid (Which : Positive; Error : Ada.Exceptions.Exception_Id) is
         use type Ada.Exceptions.Exception_Id;
         Result : S.Target_Quantity;
         Rate : Natural := 10_001 with Volatile;
         Quantity : S.Quantity := -Step with Volatile;
      begin
         case Which is
            when 1 => Result := Z.Fixed_Notional (-1, 1.0);
            when 2 => Result := Z.Fixed_Notional (0, 0.0);
            when 3 => Result := Z.Percent_Of_Equity (-1, 0, 1.0);
            when 4 => Result := Z.Cash_Budget (0, -1.0, (0, 0), 0.0);
            when 5 => Result := Z.Cash_Budget (0, 1.0, (T.Max_Fixed + 1, 0), 0.0);
            when 6 => Result := Z.Cash_Budget (-1, 1.0, (0, 0), 0.0);
            when 7 => Result := Z.Fixed_Notional (Max_Ticks + 1, 1.0);
            when 8 => Result := Z.Fixed_Notional (M.Amount'Last, 0.00000001);
            when 9 => Result := Z.Percent_Of_Equity (M.Amount'Last, 1, B.Price'Last);
            when 10 => Result := Z.Percent_Of_Equity (0, Rate, 1.0);
            when 11 => Result := Z.Cash_Budget (0, 1.0, (0, 0), Quantity);
            when 12 => Result := Z.Cash_Budget (1, 1.0, (-1, 0), Step);
            when others => raise Program_Error;
         end case;
         raise Program_Error with "invalid sizing accepted: " & Result'Image;
      exception
         when E : others =>
            if Ada.Exceptions.Exception_Identity (E) /= Error then
               raise;
            end if;
      end Invalid;

      --  Independent small-grid oracle: round halves using integer parity,
      --  then enumerate every candidate rather than search monotonically.
      function Half_Even (Twice : Natural) return Natural is
        (Twice / 2 + (if Twice mod 4 = 3 then 1 else 0));
   begin
      pragma Assert (Z.Fixed_Notional (0, B.Price'Last) = 0.0 and Z.Fixed_Notional (1, 1.0) = Step);
      pragma Assert (Z.Fixed_Notional (1, 1.00000001) = 0.0 and Z.Fixed_Notional (M.Scale, 3.0) = 0.33333333);
      pragma Assert (Z.Fixed_Notional (Max_Ticks, 1.0) = Max and Z.Fixed_Notional (1, 0.00000001) = 1.0);
      pragma Assert (Z.Percent_Of_Equity (0, 10_000, 1.0) = 0.0 and
                     Z.Percent_Of_Equity (M.Amount'Last, 0, 0.00000001) = 0.0);
      pragma Assert (Z.Percent_Of_Equity (Max_Ticks * 2, 5_000, 1.0) = Max and
                     Z.Percent_Of_Equity (1, 5_000, 0.25) = 0.00000002);
      pragma Assert (Z.Cash_Budget (0, 0.00000001, (0, 0), Max) = 0.0 and
                     Z.Cash_Budget (1, 0.00000001, (0, 0), 0.0) = 0.0 and
                     Z.Cash_Budget (1, 1.0, (2, 0), Max) = 0.0);
      pragma Assert (Z.Cash_Budget (M.Amount'Last, B.Price'Last, (T.Max_Fixed, 10_000), Max) = Max);
      pragma Assert (Z.Cash_Budget (1, 1.0, (1, 0), Max) = 0.0 and
                     Z.Cash_Budget (2, 1.0, (1, 0), Max) = Step and
                     Z.Cash_Budget (1, 0.00000001, (1, 0), Max) = 0.5);
      for Budget in 1 .. 35 loop
         for Cap in 0 .. 24 loop
            for Price_Twice in 1 .. 3 loop
               declare
                  Best : Natural := 0;
               begin
                  for Q in 1 .. Cap loop
                     declare
                        Notional : constant Natural := Half_Even (Q * Price_Twice);
                     begin
                        if Notional + 3 + Half_Even (Notional) <= Budget then
                           Best := Q;
                        end if;
                     end;
                  end loop;
                  pragma Assert (Z.Cash_Budget (M.Amount (Budget), B.Price (Price_Twice) / 2, (3, 5_000),
                                                Step * Cap) = Step * Best);
               end;
            end loop;
         end loop;
      end loop;
      for I in 1 .. 12 loop
         Invalid (I, (if I in 5 | 12 then T.Invalid_Commission'Identity
                      elsif I >= 7 then Constraint_Error'Identity else Z.Invalid_Input'Identity));
      end loop;
   end Sizing;

   Calendar : constant C.Session_Calendar := D.Schedule (6);
   Keys : constant R.Series_List := D.Keys (2);
   Settings : constant P.Configuration := (M.Parse ("100"), 10.0, (M.Parse ("1"), 1_000), 1_000,
                                            P.Cash_Constrained_Next_Open, 252);
   type Prices is array (1 .. 6, 1 .. 2) of B.Price;
   Opens : constant Prices := ((10.0, 0.0), (10.0, 5.0), (10.0, 10.0), (0.0, 0.0), (20.0, 7.5), (5.0, 10.0));
   Closes : constant Prices := ((10.0, 0.0), (10.0, 5.0), (15.0, 10.0), (0.0, 0.0), (5.0, 10.0), (5.0, 10.0));

   --  At #3 both buys would cost $73.60 individually; A settles first.
   --  At #5 A sells 2 @18, fee 4.60, releases 73.60/3 rounded; the proceeds
   --  fund B (6 @8.25 plus 5.95), which could not be paid from $26.40 alone.
   --  At #6 A nets 15.20 and B nets 47.60. Neither holds any basis after sale.
   type Ledger_Row is array (1 .. 10) of M.Amount;
   Expected : constant array (1 .. 6) of Ledger_Row :=
     ((10_000_000_000, 0, 0, 0, 0, 10_000_000_000, 0, 0, 0, 0),
      (10_000_000_000, 0, 0, 0, 0, 10_000_000_000, 0, 0, 0, 0),
      (2_640_000_000, 7_360_000_000, 0, 1_640_000_000, 9_000_000_000, 11_640_000_000,
       760_000_000, 600_000_000, 6_600_000_000, 0),
      (2_640_000_000, 7_360_000_000, 0, 1_640_000_000, 9_000_000_000, 11_640_000_000,
       760_000_000, 600_000_000, 6_600_000_000, 0),
      (235_000_000, 10_451_666_667, 686_666_667, -2_451_666_667, 8_000_000_000, 8_235_000_000,
       1_815_000_000, 1_450_000_000, 11_550_000_000, 3_600_000_000),
      (6_515_000_000, 0, -3_485_000_000, 0, 0, 6_515_000_000,
       2_735_000_000, 2_250_000_000, 11_550_000_000, 10_800_000_000));

   package Retained is new Ada.Containers.Indefinite_Holders (P.Account_Snapshot, P."=");
   type Failure is (None, At_Start, At_Release, Warm_Target, At_Finish, No_Feedback);
   Original, Cleanup : exception;
   type Probe is limited new P.Account_Strategy with record
      Starts, Releases, Finishes : Natural := 0;
      Outcome : S.Run_Outcome := S.Completed;
      Fault : Failure := None;
      First : Retained.Holder;
      Alter_Future : Boolean := False;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Account_Release
     (Self : in out Probe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Releases := 0;
      Self.First.Clear;
      if Self.Fault = At_Start then
         raise Original with "start";
      end if;
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Probe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Info : constant R.Release := P.Information (Account);
      I : constant Positive := Info.Sequence;
      A : constant P.Balances := P.Balances_Of (Account);
      Row : constant Ledger_Row := (A.Cash, A.Basis, A.Realized, A.Unrealized, A.Market_Value, A.Equity,
                                    A.Commissions, A.Slippage, A.Buy_Notional, A.Sell_Notional);
      Left : constant P.Position := P.Position_At (Account, 1);
      Right : constant P.Position := P.Position_At (Account, 2);

      procedure Set (Slot : Positive; Target : S.Quantity) is
      begin
         S.Set_Target (Decisions, Slot, P.Position_At (Account, Slot).Key, Target);
      end Set;
   begin
      Self.Releases := Self.Releases + 1;
      pragma Assert (Info = R.Information (Batch) and I = Self.Releases and
                     Info.Available_At = C.Session_At (Calendar, I).Eligible_UTC);
      pragma Assert (P.Starting_Capital (Account) = 10_000_000_000 and P.Target_Ceiling (Account) = 10.0 and
                     P.Instrument_Count (Account) = 2 and Row = Expected (I));
      pragma Assert (Left.Key = Keys (1) and Left.Key = R.Key_At (Batch, 1) and
                     Right.Key = Keys (2) and Right.Key = R.Key_At (Batch, 2));
      for Slot in Keys'Range loop
         declare
            Pos : constant P.Position := P.Position_At (Account, Slot);
            Origin : constant Positive := (if I = 4 then 3 else I);
            Price : constant B.Price := (if I = 6 and Slot = 1 and Self.Alter_Future then 99.0
                                         else Closes (Origin, Slot));
         begin
            pragma Assert (R.Available (Batch, Slot) = (Opens (I, Slot) > 0.0));
            pragma Assert (Pos.Mark.Present = (Price > 0.0));
            if Pos.Mark.Present then
               pragma Assert (Pos.Mark.Price = Price and Pos.Mark.Stale = (I = 4) and
                              Pos.Mark.At_Time = C.Session_At (Calendar, Origin).Eligible_UTC);
            end if;
         end;
      end loop;

      case I is
         when 1 | 2 =>
            pragma Assert (Left.Shares = 0.0 and Right.Shares = 0.0 and not Left.Desired.Present and
                           not Right.Desired.Present and not Left.Unresolved.Present and not Right.Unresolved.Present);
            pragma Assert (Z.Percent_Of_Equity (A.Equity, 5_000, 10.0) = 5.0);
            if I = 1 then
               pragma Assert (Info.Stage = R.Warm_Up);
               Self.First.Replace_Element (Account);
               if Self.Fault = Warm_Target then
                  begin
                     Set (1, 0.0);
                     raise Program_Error with "warm target accepted";
                  exception
                     when S.Invalid_Decision => null; --  Poisoning must still abort the run.
                  end;
               end if;
            else
               pragma Assert (Info.Stage = R.Evaluation);
               Set (2, 6.0); --  Propose in reverse order; shared cash settles canonically.
               pragma Assert (not P.Position_At (Account, 2).Desired.Present and P.Balances_Of (Account) = A);
               Set (1, 6.0);
            end if;
         when 3 | 4 =>
            pragma Assert (Left.Shares = 6.0 and Left.Basis = 7_360_000_000 and Left.Market_Value = 9_000_000_000 and
                           Right.Shares = 0.0 and Right.Basis = 0 and Right.Market_Value = 0);
            pragma Assert (Right.Unresolved.Present and then Right.Unresolved.Target = 6.0 and then
                           Right.Unresolved.Origin.Sequence = 2 and then
                           Right.Unresolved.Origin.Available_At = C.Session_At (Calendar, 2).Eligible_UTC);
            pragma Assert (Z.Percent_Of_Equity (A.Equity, 5_000, 10.0) = 5.82);
            if I = 3 then
               pragma Assert (Left.Desired.Present and then Left.Desired.Target = 6.0 and then not Left.Unresolved.Present);
               Set (1, 4.0);
               if Self.Fault = At_Release then
                  raise Original with "release";
               end if;
            else
               pragma Assert (not R.Available (Batch, 1) and then not R.Available (Batch, 2) and then
                              Left.Unresolved.Present and then Left.Unresolved.Target = 4.0);
            end if;
         when 5 =>
            pragma Assert (Left.Shares = 4.0 and Left.Basis = 4_906_666_667 and Left.Market_Value = 2_000_000_000 and
                           Right.Shares = 6.0 and Right.Basis = 5_545_000_000 and Right.Market_Value = 6_000_000_000 and
                           not Left.Unresolved.Present and not Right.Unresolved.Present);
            pragma Assert (Z.Percent_Of_Equity (A.Equity, 5_000, 10.0) = 4.1175);
            Set (1, 0.0);
            Set (2, 0.0);
         when 6 =>
            pragma Assert (Left.Shares = 0.0 and then Right.Shares = 0.0 and then not Left.Unresolved.Present and then
                           not Right.Unresolved.Present and then Left.Desired.Present and then Left.Desired.Target = 0.0);
         when others => raise Program_Error;
      end case;
   end On_Account_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Self.Fault = At_Finish then
         raise Original with "finish";
      elsif Outcome = S.Failed then
         raise Cleanup;
      end if;
   end Finish;

   function Run (Self : in out Probe) return P.Result is
      Input : aliased R.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. 6);
      Scope : R.Scope := D.Settings (Calendar);

      procedure Read (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
                      Visit : not null access procedure (Actual : K.Series; Item : B.Bar)) is
         Slot : constant Positive := (if Key = Keys (1) then 1 else 2);
         Remaining : Natural := Limit;
      begin
         for I in Schedule'Range loop
            declare
               Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
               Open : constant B.Price := Opens (I, Slot);
               Close : constant B.Price := (if I = 6 and Slot = 1 and Self.Alter_Future then 99.0 else Closes (I, Slot));
            begin
               if Open > 0.0 and then Label >= First and then Label <= Last then
                  Visit (Key, B.Create (To_String (Key.Symbol), Label, Open, B.Price'Max (Open, Close),
                                        B.Price'Min (Open, Close), Close, 0.0, Key.Provider, Key.Feed, Key.Adjustment));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end;
         end loop;
      end Read;

      procedure Consume (Batch : S.Runner.Decision_Batch) is
         pragma Unreferenced (Batch);
      begin
         raise Program_Error with "plain runner consumed account strategy";
      end Consume;
   begin
      for I in Schedule'Range loop
         declare
            Day : constant C.Date := C.Session_At (Calendar, I).Day;
         begin
            Schedule (I) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      Scope.Evaluation_Start := Schedule (2).Day;
      Scope.Missing := R.Allow_Missing;
      R.Admit (Input, Scope, Calendar, [Keys (2), Keys (1)], Read'Access);
      if Self.Fault = No_Feedback then
         declare
            Session : R.Session := R.Initialize (Input'Access);
         begin
            S.Runner.Run (Self, Session, 10.0, Consume'Access);
            raise Program_Error with "plain runner delivered a release";
         end;
      end if;
      return P.Run_With_Account (Input'Access, Self, Schedule, Settings);
   end Run;

   function Trace (Item : P.Result) return Unbounded_String is
      Data : Unbounded_String;
      procedure Copy (Bytes : String) is
      begin
         Append (Data, Bytes);
      end Copy;
   begin
      P.Write_Trace (Item, Copy'Access);
      return Data;
   end Trace;

   procedure Empty_Run is
      Empty_Calendar : constant C.Session_Calendar := D.Schedule (0);
      Input : aliased R.Snapshot;
      Self : Probe;
   begin
      D.Generate (Input, D.Settings (Empty_Calendar), Empty_Calendar, Keys);
      declare
         Item : constant P.Result := P.Run_With_Account (Input'Access, Self, [], Settings);
      begin
         pragma Assert (Self.Starts = 1 and Self.Finishes = 1 and Self.Releases = 0 and Self.Outcome = S.Completed);
         pragma Assert (P.Summary (Item).Final.Equity = 10_000_000_000 and P.Event_Count (Item) = 0);
      end;
   end Empty_Run;

   Self : Probe;
begin
   Sizing;
   Empty_Run;
   for Fault in At_Start .. No_Feedback loop
      Self.Fault := Fault;
      begin
         declare
            Item : constant P.Result := Run (Self);
            pragma Unreferenced (Item);
         begin
            raise Program_Error with "failed run returned a result";
         end;
      exception
         when E : Original =>
            pragma Assert (Ada.Exceptions.Exception_Message (E) =
                           (case Fault is when At_Start => "start", when At_Release => "release",
                            when At_Finish => "finish", when others => "wrong"));
         when S.Invalid_Decision => pragma Assert (Fault = Warm_Target);
         when P.Account_Feedback_Required => pragma Assert (Fault = No_Feedback);
      end;
      pragma Assert (Self.Starts = Failure'Pos (Fault) and Self.Starts = Self.Finishes and
                     Self.Outcome = (if Fault = At_Finish then S.Completed else S.Failed) and
                     Self.Releases = (case Fault is when At_Release => 3, when Warm_Target => 1,
                                      when At_Finish => 6, when others => 0));
   end loop;
   Self.Fault := None;
   declare
      First : constant P.Result := Run (Self);
      Copy : constant P.Account_Snapshot := Self.First.Element;
      Second : constant P.Result := Run (Self);
      Stats : constant P.Report := P.Summary (First);
   begin
      pragma Assert (Trace (First) = Trace (Second) and Self.Outcome = S.Completed and Self.Releases = 6);
      pragma Assert (Self.Starts = 7 and Self.Finishes = 7 and P.Balances_Of (Copy).Cash = 10_000_000_000 and
                     P.Information (Copy).Sequence = 1 and not P.Position_At (Copy, 2).Mark.Present and
                     P.Position_At (Copy, 1).Key = Keys (1));
      pragma Assert (Stats.Final.Equity = 6_515_000_000 and Stats.Intentions = 5 and Stats.Cash_Deferrals = 1 and
                     Stats.Buys = 2 and Stats.Sells = 3 and Stats.Missing_Openings = 3 and Stats.Unresolved_Targets = 0);
      pragma Assert (not P.Decision_At (First, 1, 1).Present and not P.Decision_At (First, 4, 1).Present and
                     P.Valuation_At (First, 3).Stale_Holdings = 1 and P.Event_Count (First) = 9);
      pragma Assert (P.Event_At (First, 2).Slot = 1 and P.Event_At (First, 2).Outcome = P.Filled and
                     P.Event_At (First, 3).Slot = 2 and P.Event_At (First, 3).Outcome = P.Insufficient_Cash and
                     P.Event_At (First, 3).Commission = 760_000_000 and P.Event_At (First, 3).Cash_After = 2_640_000_000);
      pragma Assert (P.Event_At (First, 6).Released_Basis = 2_453_333_333 and P.Event_At (First, 7).Cash_After = 235_000_000);

      Self.Alter_Future := True;
      declare
         Altered : constant P.Result := Run (Self);
      begin
         --  The same independently checked snapshots for #1–5 despite a
         --  changed future close. A flat final mark changes the trace, not equity.
         pragma Assert (Trace (Altered) /= Trace (First) and P.Summary (Altered).Final = Stats.Final);
      end;
   end;
   Ada.Text_IO.Put_Line ("account feedback: exact pre-decision states, settlement, sizing and lifecycle passed");
end Test_Account_Feedback;
