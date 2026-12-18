--  SPDX-License-Identifier: Apache-2.0

--  Reproduce the 14:34 distinction in docs/intraday-account-feedback.md.
--  Run test_cash_deferral with no arguments; assertion failures exit nonzero.
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Sizing;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Cash_Deferral is
   package X renames Market.Backtest.Intraday.Portfolios;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package Money renames Market.Backtest.Money;
   use type X.Account_Snapshot, X.Disposition, Money.Amount, S.Quantity, S.Run_Outcome,
     Market.Backtest.Intraday.Target_Intent, Market.Bars.Price;
   package History is new Ada.Containers.Indefinite_Vectors (Positive, X.Account_Snapshot);
   Saved : History.Vector;
   type Scenario is (Refused, Missing, Break_Time, Worked, Worked_Missing);
   Current : Scenario;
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
      Opens : Prices :=
        (if Series.Symbol = "A" then [10.0, 10.0, 0.0, 10.0, 10.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 0.0, 22.0, 22.0]);
      Closes : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 11.0, 0.0, 12.0, 13.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 21.0, 21.0, 22.0, 19.0, 18.0, 0.0, 22.0, 22.0]);
      use Market.Bars;
      Sent : Natural := 0;
   begin
      if Current = Break_Time or (Series.Symbol = "B" and Current in Missing | Worked_Missing) then
         Opens (34) := 0.0;
      elsif Series.Symbol = "B" and Current = Refused then
         Opens (34) := 50.0;
      end if;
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

   type Rule is new X.Account_Strategy with null record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set);

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed);
   end Finish;

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set)
   is
      Funds : constant X.Balances := X.Balances_Of (Account);
      A : constant X.Position := X.Position_At (Account, 1);
      B : constant X.Position := X.Position_At (Account, 2);
      Competing : constant Boolean := Current in Worked | Worked_Missing;
   begin
      pragma Assert (not X.Cash_Deferred (Account, 1));
      case M.Information (Batch).Sequence is
         when 1 =>
            pragma Assert (not X.Cash_Deferred (Account, 2));
            begin
               if X.Cash_Deferred (Account, 3) then
                  raise Program_Error;
               end if;
               raise Program_Error with "accepted nonexistent slot";
            exception
               when Constraint_Error => null;
            end;
         when 2 =>
            I.Set_Target (Decisions, 2, B.Key, Market.Backtest.Sizing.Percent_Of_Equity
                          (Funds.Equity, 6_000, X.Mark_At (Account, 2).Price));
            if Competing then
               I.Set_Target (Decisions, 1, A.Key, Market.Backtest.Sizing.Fixed_Notional
                             (66 * Money.Scale, X.Mark_At (Account, 1).Price));
            end if;
         when 3 =>
            pragma Assert (X.Information (Account).Available_At = Stamp (34));
            pragma Assert (Funds.Cash = (if Competing then 39 else 100) * Money.Scale);
            pragma Assert (Funds.Equity = (if Competing then 105 else 100) * Money.Scale);
            pragma Assert (A.Shares = (if Competing then 6.0 else 0.0) and B.Shares = 0.0);
            pragma Assert (B.Desired = B.Unresolved and B.Unresolved.Target = 3.0
                           and B.Unresolved.Origin.Sequence = 2 and X.Mark_At (Account, 2).Price = 21.0);
            Saved.Append (Account);
            pragma Assert (X.Cash_Deferred (Account, 2) = (Current in Refused | Worked));
            if Competing and X.Cash_Deferred (Account, 2) then
               I.Set_Target (Decisions, 2, B.Key, Market.Backtest.Sizing.Cash_Budget
                             (Funds.Cash, X.Mark_At (Account, 2).Price, X.Settings_Of (Account).Commission,
                              X.Target_Ceiling (Account)));
               pragma Assert (X.Cash_Deferred (Account, 2));
            end if;
         when others => null;
      end case;
   end On_Account_Release;

   procedure Exercise is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
      Instance : Rule;
      Config : constant X.Configuration :=
        (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, X.Cash_Constrained_Next_Eligible_Minute_Open);
   begin
      if Current = Break_Time then
         Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (34)));
         Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (35), Stamp (40)));
      else
         Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
      end if;
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (39), 60, Stamp (41), Market.Replay.Allow_Missing),
               Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
      declare
         Result : constant X.Result := X.Run_With_Account (Input'Access, Instance, Config);
         Attempts : Natural := 0;
      begin
         --  Establish the independent opening prefix, not the final deferral count.
         for J in 1 .. X.Event_Count (Result) loop
            declare
               E : constant X.Opening_Event := X.Event_At (Result, J);
               Label : constant Market.Collection.Timestamp := X.Minute_At (Result, E.Sequence).Label;
            begin
               if Label <= Stamp (34) and E.Slot = 2 then
                  Attempts := Attempts + 1;
                  pragma Assert (Label = Stamp (34) and E.Pending.Origin.Sequence = 2);
                  if Current in Refused | Worked then
                     pragma Assert (E.Outcome = X.Insufficient_Cash);
                     pragma Assert (E.Notional + E.Commission = (if Current = Refused then 151 else 61) * Money.Scale);
                  else
                     pragma Assert (E.Outcome = X.Missing_Opening);
                  end if;
               end if;
            end;
         end loop;
         pragma Assert (Attempts = (if Current = Break_Time then 0 else 1));
         pragma Assert (X.Decision_At (Result, 3, 2).Present = (Current = Worked));
         if Current = Worked then
            pragma Assert (X.Decision_At (Result, 3, 2).Target = 1.80952380);
         elsif Current = Worked_Missing then
            pragma Assert (X.Position_At (Result, 2).Unresolved.Origin.Sequence = 2);
         end if;
      end;
   end Exercise;
begin
   for Mode in Scenario loop
      Current := Mode;
      Exercise;
   end loop;
   pragma Assert (Saved (1) /= Saved (2) and Saved (2) = Saved (3));
   pragma Assert (Saved (4) /= Saved (5));
   for J in 1 .. Saved.Last_Index loop
      pragma Assert (X.Cash_Deferred (Saved (J), 2) = (J in 1 | 4));
   end loop;
   Ada.Text_IO.Put_Line ("cash refusal distinguished from missing opening and break; only refused B resized");
end Test_Cash_Deferral;
