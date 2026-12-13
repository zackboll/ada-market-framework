--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Backtest.Portfolios.Test_Checks;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Test_Portfolio is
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
   package F renames BT.Performance;
   use type B.Price, S.Quantity, S.Run_Outcome, P.Disposition, M.Amount, R.Phase, BT.Side, F.Ratio, P.Balances;

   type Test_Row is record
      Open, Close : B.Price := 10.0;
      Target : S.Quantity := -1.0;
   end record;
   type Test_Grid is array (Positive range <>, Positive range <>) of Test_Row;
   type Failure is (None, At_Start, At_Release, At_Decision, At_Finish, At_Cleanup, During_Warmup);
   Original, Cleanup : exception;

   type Probe (Days, Keys : Positive) is limited new S.Strategy with record
      Input : Test_Grid (1 .. Days, 1 .. Keys);
      Starts, Releases, Finishes : Natural := 0;
      Outcome : S.Run_Outcome := S.Completed;
      Fault : Failure := None;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Releases := 0;
      if Self.Fault = At_Start then
         raise Original with "start";
      end if;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Info : constant R.Release := R.Information (Batch);
   begin
      Self.Releases := Self.Releases + 1;
      pragma Assert (Info.Sequence = Self.Releases);
      if Self.Fault = At_Release then
         raise Original with "release";
      end if;
      for Slot in reverse 1 .. R.Series_Count (Batch) loop
         declare
            Row : Test_Row renames Self.Input (Info.Sequence, Slot);
         begin
            pragma Assert (R.Available (Batch, Slot) = (Row.Open > 0.0));
            if R.Available (Batch, Slot) then
               pragma Assert (B.Open_Price (R.Observation (Batch, Slot)) = Row.Open and then
                              B.Close_Price (R.Observation (Batch, Slot)) = Row.Close);
               if Info.Stage = R.Evaluation and then Row.Target >= 0.0 then
                  S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Row.Target);
               end if;
               if Self.Fault = At_Decision or else (Self.Fault = During_Warmup and Info.Stage = R.Warm_Up) then
                  S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), -1.0);
               end if;
            end if;
         end;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Self.Fault = At_Finish then
         raise Original with "finish";
      elsif Self.Fault = At_Cleanup and Outcome = S.Failed then
         raise Cleanup;
      end if;
   end Finish;

   function Run (Self : in out Probe; Settings : P.Configuration; Warm : Natural := 0;
                 Allow_Gaps, Empty, Bad_Schedule : Boolean := False) return P.Result is
      Calendar : constant C.Session_Calendar := D.Schedule (if Empty then 0 else Self.Days);
      Schedule : BT.Execution_Schedule (1 .. C.Session_Count (Calendar));
      Keys : constant R.Series_List := D.Keys (Self.Keys);
      Scope : R.Scope := D.Settings (Calendar);
      Input : aliased R.Snapshot;
      procedure Read (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
                      Visit : not null access procedure (Actual : K.Series; Item : B.Bar)) is
         Remaining : Natural := Limit;
      begin
         for Slot in Keys'Range loop
            if Key.Symbol = Keys (Slot).Symbol then
               for I in Schedule'Range loop
                  declare
                     Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
                     Row : Test_Row renames Self.Input (I, Slot);
                  begin
                     if Row.Open > 0.0 and then Label >= First and then Label <= Last then
                        Visit (Key, B.Create (To_String (Key.Symbol), Label, Row.Open, B.Price'Max (Row.Open, Row.Close),
                                              B.Price'Min (Row.Open, Row.Close), Row.Close, 0.0,
                                              B.Synthetic, B.Synthetic_Feed, B.Raw));
                        Remaining := Remaining - 1;
                        exit when Remaining = 0;
                     end if;
                  end;
               end loop;
               return;
            end if;
         end loop;
      end Read;
   begin
      for I in Schedule'Range loop
         declare
            Day : constant C.Date := C.Session_At (Calendar, I).Day;
         begin
            Schedule (I) := (Day, Day & (if Bad_Schedule then "T21:10:00Z" else "T14:30:00Z"));
         end;
      end loop;
      if Warm /= 0 then
         Scope.Evaluation_Start := Schedule (Warm + 1).Day;
      end if;
      if Allow_Gaps then
         Scope.Missing := R.Allow_Missing;
      end if;
      R.Admit (Input, Scope, Calendar, Keys, Read'Access);
      return P.Run (Input'Access, Self, Schedule, Settings);
   end Run;

   function Settings (Capital : String; Fee : String := "0"; Slip : T.Slippage_Rate := 0) return P.Configuration is
     (M.Parse (Capital), S.Quantity'Last, (M.Parse (Fee), 0), Slip, P.Cash_Constrained_Next_Open, 252);

   procedure Accounting (Item : P.Result) is
   begin
      for I in 1 .. P.Release_Count (Item, R.Evaluation) loop
         declare
            A : constant P.Balances := P.Valuation_At (Item, I).Account;
         begin
            pragma Assert (A.Cash >= 0 and A.Basis >= 0 and A.Market_Value >= 0);
            pragma Assert (A.Equity = A.Cash + A.Market_Value);
            pragma Assert (A.Equity = P.Initial_Balances (Item).Equity + A.Realized + A.Unrealized);
         end;
      end loop;
   end Accounting;

   procedure Hand_Cases is
      Self : Probe (3, 1);
   begin
      Self.Input := ((1 => (100.0, 100.0, 5.0)), (1 => (103.0, 110.0, 3.0)), (1 => (112.0, 115.0, 0.0)));
      declare
         Item : constant P.Result := Run (Self, Settings ("1000", "1"));
         Purchase : constant P.Opening_Event := P.Event_At (Item, 1);
         Sale : constant P.Opening_Event := P.Event_At (Item, 2);
         Day_2 : constant P.Balances := P.Valuation_At (Item, 2).Account;
         Day_3 : constant P.Balances := P.Valuation_At (Item, 3).Account;
         Pos : constant P.Position := P.Position_At (Item, 1);
      begin
         pragma Assert (P.Event_Count (Item) = 2 and Self.Starts = 1 and Self.Releases = 3 and Self.Finishes = 1);
         pragma Assert (Purchase.Sequence = 2 and Purchase.Intent.Origin.Sequence = 1 and Purchase.After = 5.0);
         pragma Assert (Purchase.Notional = M.Parse ("515") and Purchase.Commission = M.Parse ("1"));
         pragma Assert (Day_2.Cash = M.Parse ("484") and Day_2.Basis = M.Parse ("516") and
                        Day_2.Market_Value = M.Parse ("550") and Day_2.Unrealized = M.Parse ("34") and
                        Day_2.Equity = M.Parse ("1034"));
         pragma Assert (Sale.Sequence = 3 and Sale.Notional = M.Parse ("224") and
                        Sale.Notional - Sale.Commission = M.Parse ("223") and Sale.Released_Basis = M.Parse ("206.40"));
         pragma Assert (Day_3.Cash = M.Parse ("707") and Day_3.Basis = M.Parse ("309.60") and
                        Day_3.Market_Value = M.Parse ("345") and Day_3.Realized = M.Parse ("16.60") and
                        Day_3.Unrealized = M.Parse ("35.40") and Day_3.Equity = M.Parse ("1052"));
         pragma Assert (Pos.Shares = 3.0 and Pos.Mark.Price = 115.0 and not Pos.Mark.Stale and
                        Pos.Unresolved.Present and P.Summary (Item).Metrics.Net_Profit = M.Parse ("52"));
         Self.Input (3, 1).Close := 80.0;
         declare
            Changed : constant P.Result := Run (Self, Settings ("1000", "1"));
         begin
            pragma Assert (P.Valuation_At (Changed, 2).Account = Day_2 and
                           P.Event_At (Changed, 2).Cash_After = Sale.Cash_After and
                           P.Event_At (Changed, 2).Execution_Price = Sale.Execution_Price and
                           P.Decision_At (Changed, 2, 1).Target = 3.0 and
                           P.Summary (Changed).Final.Unrealized = M.Parse ("-69.60"));
         end;
         Accounting (Item);
      end;
   end Hand_Cases;

   procedure Fractional is
      Self : Probe (6, 1);
   begin
      Self.Input := ((1 => (1.0, 1.0, 0.5)), (1 => (0.00000002, 0.00000002, 1.5)),
                     (1 => (0.00000004, 0.00000004, 1.0)), (1 => (0.00000001, 0.00000001, 0.5)),
                     (1 => (0.00000001, 0.00000001, 0.0)), (1 => (0.00000001, 0.00000001, -1.0)));
      declare
         Item : constant P.Result := Run (Self, Settings ("1"));
      begin
         pragma Assert (P.Event_Count (Item) = 5 and P.Event_At (Item, 2).Basis_After = 5);
         pragma Assert (P.Event_At (Item, 3).Released_Basis = 2 and P.Event_At (Item, 3).Realized = -2);
         pragma Assert (P.Event_At (Item, 4).Released_Basis = 2 and P.Event_At (Item, 4).Basis_After = 1);
         pragma Assert (P.Event_At (Item, 5).Released_Basis = 1 and P.Event_At (Item, 5).Basis_After = 0);
         pragma Assert (P.Position_At (Item, 1).Shares = 0.0 and P.Summary (Item).Final.Realized = -5);
         Accounting (Item);
      end;
   end Fractional;

   procedure Funding is
      Self : Probe (5, 3);
   begin
      Self.Input := (((10.0, 10.0, 1.0), (10.0, 10.0, 1.0), (10.0, 10.0, -1.0)),
                     ((10.0, 10.0, 0.0), (10.0, 10.0, -1.0), (10.0, 10.0, 1.0)),
                     ((10.0, 10.0, -1.0), (10.0, 10.0, 0.0), (10.0, 10.0, -1.0)),
                     ((10.0, 10.0, -1.0), (10.0, 10.0, -1.0), (10.0, 10.0, -1.0)),
                     (others => <>));
      declare
         Item : constant P.Result := Run (Self, Settings ("10"));
         Deferral : constant P.Opening_Event := P.Event_At (Item, 2);
      begin
         pragma Assert (P.Event_At (Item, 1).Slot = 1 and P.Event_At (Item, 1).Cash_After = 0);
         pragma Assert (Deferral.Slot = 2 and Deferral.Outcome = P.Insufficient_Cash and Deferral.After = 0.0);
         pragma Assert (P.Event_At (Item, 3).Direction = BT.Sell and P.Event_At (Item, 3).Cash_After = M.Parse ("10"));
         pragma Assert (P.Event_At (Item, 4).Slot = 2 and P.Event_At (Item, 4).Outcome = P.Filled and
                        P.Event_At (Item, 4).Intent.Origin.Sequence = 1);
         pragma Assert (P.Event_At (Item, 5).Slot = 3 and P.Event_At (Item, 5).Outcome = P.Insufficient_Cash);
         pragma Assert (P.Position_At (Item, 3).Shares = 1.0 and P.Summary (Item).Cash_Deferrals = 2);
         Accounting (Item);
      end;
      declare
         Other : Probe (4, 1);
      begin
         Other.Input := ((1 => (10.0, 10.0, 1.0)), (1 => (10.0, 10.0, 0.5)), (1 => (10.0, 10.0, 0.0)),
                         (1 => (0.00000001, 0.00000001, -1.0)));
         declare
            Item : constant P.Result := Run (Other, Settings ("10.99999999", "1"));
         begin
            pragma Assert (P.Event_At (Item, 1).Outcome = P.Insufficient_Cash and
                           P.Event_At (Item, 1).Cash_After = M.Parse ("10.99999999") and
                           P.Valuation_At (Item, 2).Account.Commissions = 0);
            pragma Assert (P.Event_At (Item, 2).Quantity = 0.5 and P.Event_At (Item, 2).Intent.Origin.Sequence = 2);
            pragma Assert (P.Event_At (Item, 3).Outcome = P.Filled and P.Event_At (Item, 3).Notional = 0 and
                           P.Summary (Item).Final.Cash = M.Parse ("3.99999999"));
            Accounting (Item);
         end;
         declare
            Item : constant P.Result := Run (Other, Settings ("6", "1"));
         begin
            pragma Assert (P.Event_At (Item, 3).Outcome = P.Insufficient_Cash and
                           P.Event_At (Item, 3).Direction = BT.Sell and P.Event_At (Item, 3).Cash_After = 0 and
                           P.Position_At (Item, 1).Shares = 0.5 and P.Summary (Item).Final.Commissions = M.Parse ("1"));
            Accounting (Item);
         end;
         declare
            Item : constant P.Result := Run (Other, Settings ("9.99999999"));
         begin
            pragma Assert (P.Event_At (Item, 1).Outcome = P.Insufficient_Cash);
         end;
      end;
   end Funding;

   procedure Gaps is
      Self : Probe (5, 1);
   begin
      Self.Input := ((1 => (10.0, 20.0, 9.0)), (1 => (10.0, 20.0, 1.0)), (1 => (10.0, 15.0, 3.0)),
                     (1 => (0.0, 0.0, -1.0)), (1 => (0.0, 0.0, -1.0)));
      declare
         Item : constant P.Result := Run (Self, Settings ("10"), Warm => 1, Allow_Gaps => True);
         Pos : constant P.Position := P.Position_At (Item, 1);
      begin
         pragma Assert (not P.Decision_At (Item, 1, 1).Present and P.Valuation_At (Item, 1).Sequence = 2);
         pragma Assert (P.Event_Count (Item) = 3 and P.Event_At (Item, 2).Outcome = P.Missing_Opening and
                        P.Event_At (Item, 2).Intent.Target = 3.0);
         pragma Assert (P.Valuation_At (Item, 3).Stale_Holdings = 1 and P.Valuation_At (Item, 4).Stale_Holdings = 1);
         pragma Assert (P.Mark_At (Item, 2, 1).Price = 15.0 and not P.Mark_At (Item, 2, 1).Stale and
                        P.Mark_At (Item, 3, 1).Stale and P.Mark_At (Item, 3, 1).At_Time = P.Valuation_At (Item, 2).At_Time);
         pragma Assert (Pos.Mark.Stale and Pos.Mark.Price = 15.0 and Pos.Mark.At_Time = P.Valuation_At (Item, 2).At_Time);
         pragma Assert (P.Summary (Item).Metrics.Stale_Valuations = 2 and P.Summary (Item).Unresolved_Targets = 1);
         Accounting (Item);
      end;
      declare
         Item : constant P.Result := Run (Self, Settings ("10"), Empty => True);
      begin
         pragma Assert (Self.Releases = 0 and Self.Outcome = S.Completed and P.Event_Count (Item) = 0 and
                        P.Release_Count (Item, R.Evaluation) = 0 and P.Summary (Item).Final.Equity = M.Parse ("10"));
         pragma Assert (not P.Summary (Item).Metrics.CAGR.Available and not P.Position_At (Item, 1).Mark.Present);
      end;
   end Gaps;

   procedure Metrics is
      Start : constant C.Timestamp := "2024-01-01T14:30:00Z";
      function Analyze (A, B, C : M.Amount; Stale : Boolean := False) return F.Summary is
        (F.Analyze (100, Start, (("2024-01-01", "2024-01-01T22:00:00Z", A, False),
                                 ("2024-02-29", "2024-02-29T22:00:00Z", B, Stale),
                                 ("2024-12-31", "2024-12-31T22:00:00Z", C, False)), 4));
      procedure Near (Actual, Expected : F.Ratio) is
      begin
         pragma Assert (abs (Actual - Expected) < 1.0E-12);
      end Near;
      Flat : constant F.Summary := Analyze (100, 100, 100);
      Constant_Gain : constant F.Summary := Analyze (200, 400, 800);
      Rising : constant F.Summary := Analyze (110, 121, 133);
      Falling : constant F.Summary := Analyze (80, 65, 50);
      Alternating : constant F.Summary := Analyze (125, 100, 125, True);
      Zero : constant F.Summary := Analyze (100, 0, 0);
      Ties : constant F.Summary := Analyze (100, 50, 50);
      One : constant F.Summary := F.Analyze (100, Start, (1 => ("2024-01-01", "2024-01-01T22:00:00Z", 0, False)), 4);
      Recovered : constant F.Summary := Analyze (0, 50, 100);
      Range_Limit : constant F.Summary := F.Analyze
        (1, Start, (("2024-01-01", "2024-01-01T22:00:00Z", 1, False),
                    ("2024-01-02", "2024-01-02T22:00:00Z", M.Amount'Last, False)), 4);
   begin
      pragma Assert (Flat.Annualized_Volatility.Value = 0.0 and not Flat.Sharpe.Available and Flat.CAGR.Value = 0.0);
      pragma Assert (Constant_Gain.Annualized_Volatility.Value = 0.0 and not Constant_Gain.Sharpe.Available);
      pragma Assert (Rising.Total_Return = 0.33 and not Rising.Maximum_Drawdown.Has_Loss);
      pragma Assert (Falling.Maximum_Drawdown.Magnitude = 0.5 and Falling.Maximum_Drawdown.Peak_At = Start);
      Near (Alternating.Maximum_Drawdown.Magnitude, 0.2);
      Near (Alternating.CAGR.Value, 0.25);
      Near (Alternating.Annualized_Volatility.Value, 0.51961524227066319);
      Near (Alternating.Sharpe.Value, 0.76980035891950102);
      pragma Assert (Alternating.Stale_Valuations = 1 and Alternating.Maximum_Drawdown.Peak_At = "2024-01-01T22:00:00Z");
      pragma Assert (Ties.Maximum_Drawdown.Peak_At = Start and Ties.Maximum_Drawdown.Trough_At = "2024-02-29T22:00:00Z");
      pragma Assert (Zero.CAGR.Value = -1.0 and Zero.Undefined_Returns = 1 and not Zero.Sharpe.Available and
                     not Zero.Annualized_Volatility.Available and Zero.Maximum_Drawdown.Magnitude = 1.0);
      pragma Assert (not One.CAGR.Available and not One.Annualized_Volatility.Available and One.Total_Return = -1.0);
      pragma Assert (Recovered.Total_Return = 0.0 and Recovered.Undefined_Returns = 1 and
                     not Recovered.Sharpe.Available and not Recovered.Annualized_Volatility.Available);
      pragma Assert (not Range_Limit.CAGR.Available and Range_Limit.Net_Profit = M.Amount'Last - 1);
      pragma Assert (not F.Period_Return (0, 100).Available);
   end Metrics;

   procedure Drawdown_Ordering is
      Start : constant C.Timestamp := "2024-01-01T14:30:00Z";
      type Equities is array (Positive range 1 .. 6) of M.Amount;
      function Extent (Initial : M.Amount; Values : Equities) return F.Drawdown_Extent is
         Days : constant array (Values'Range) of C.Date :=
           ("2024-01-01", "2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05", "2024-01-08");
         Observations : F.Observations (Values'Range);
      begin
         for Index in Values'Range loop
            Observations (Index) := (Days (Index), Days (Index) & "T21:10:00Z", Values (Index), False);
         end loop;
         return F.Analyze (Initial, Start, Observations, 252).Maximum_Drawdown;
      end Extent;

      Initial : constant M.Amount := 10 ** 35;
      --  USD 10^27 less 1,000,000 shares bought at $100, plus each marked position.
      Close_Losses : constant F.Drawdown_Extent := Extent
        (Initial, (Initial, Initial, 100_000_000_000_730_386_217_847_392_629_000_000,
                   100_000_000_000_031_415_994_253_050_149_000_000,
                   100_000_000_000_998_552_289_271_404_961_000_000,
                   100_000_000_000_299_582_065_675_188_080_000_000));
      Expected : constant F.Ratio := 6.989702235892372978310242E-12;
      Ties : constant F.Drawdown_Extent := Extent (100, (200, 200, 150, 150, 400, 300));
      No_Loss : constant F.Drawdown_Extent := Extent (100, (100, 110, 110, 125, 150, 150));
      Ordinary : constant F.Drawdown_Extent := Extent (100, (200, 150, 400, 300, 200, 300));
   begin
      --  The second ratio is only ~1.10E-31 larger, but must win before rounding.
      pragma Assert (Close_Losses.Has_Loss and then Close_Losses.Peak_At = "2024-01-05T21:10:00Z" and then
                     Close_Losses.Trough_At = "2024-01-08T21:10:00Z" and then
                     abs (Close_Losses.Magnitude - Expected) <= 4.0 * F.Ratio'Model_Epsilon * Expected);
      --  Same peak equity twice, then three equal loss fractions, including one
      --  from a different peak. Keep the earliest peak and the earliest trough.
      pragma Assert (Ties.Has_Loss and then Ties.Magnitude = 0.25 and then Ties.Peak_At = "2024-01-01T21:10:00Z" and then
                     Ties.Trough_At = "2024-01-03T21:10:00Z");
      pragma Assert (not No_Loss.Has_Loss and then No_Loss.Magnitude = 0.0);
      pragma Assert (Ordinary.Has_Loss and then Ordinary.Magnitude = 0.5 and then
                     Ordinary.Peak_At = "2024-01-03T21:10:00Z" and then Ordinary.Trough_At = "2024-01-05T21:10:00Z");
   end Drawdown_Ordering;

   procedure Completion_Failure is
      package Runner renames S.Runner;
      Calendar : constant C.Session_Calendar := D.Schedule (0);
      Input : aliased R.Snapshot;
      Self : Probe (1, 1);
      procedure Consume (Batch : Runner.Decision_Batch) is null;
      procedure Complete is
      begin
         raise BT.Execution_Failure with "synthetic_eof_failure";
      end Complete;
   begin
      D.Generate (Input, D.Settings (Calendar), Calendar, D.Keys (1));
      Self.Fault := At_Cleanup;
      declare
         Cursor : R.Session := R.Initialize (Input'Access);
      begin
         Runner.Run (Self, Cursor, 1.0, Consume'Access, null, Complete'Access);
         raise Program_Error with "EOF hook failure permitted";
      exception
         when E : BT.Execution_Failure =>
            pragma Assert (Self.Starts = 1 and Self.Finishes = 1 and Self.Outcome = S.Failed and
                           Ada.Exceptions.Exception_Message (E) = "synthetic_eof_failure");
      end;
   end Completion_Failure;

   procedure Failures is
      Self : Probe (2, 1);
      Object : P.Configuration := Settings ("10");
   begin
      Self.Input (1, 1).Target := 1.0;
      for Trial in 1 .. 5 loop
         Object := Settings ("10");
         case Trial is
            when 1 => Object.Starting_Capital := 0;
            when 2 => Object.Starting_Capital := P.Max_Starting_Capital + 1;
            when 3 => Object.Commission.Fixed := -1;
            when 4 => Object.Commission.Fixed := T.Max_Fixed + 1;
            when others => null;
         end case;
         begin
            declare
               Item : constant P.Result := Run (Self, Object, Bad_Schedule => Trial = 5);
            begin
               raise Program_Error with "invalid configuration succeeded";
            end;
         exception
            when BT.Invalid_Configuration | T.Invalid_Commission =>
               pragma Assert (Self.Starts = 0 and Self.Releases = 0 and Self.Finishes = 0);
         end;
      end loop;
      for Fault in At_Start .. During_Warmup loop
         if Fault /= At_Cleanup then
            Self.Fault := Fault;
            begin
               declare
                  Item : constant P.Result := Run (Self, Settings ("10"), Warm => (if Fault = During_Warmup then 1 else 0));
               begin
                  raise Program_Error with "strategy failure permitted";
               end;
            exception
               when E : Original =>
                  pragma Assert (Self.Outcome = (if Fault = At_Finish then S.Completed else S.Failed));
                  pragma Assert (Ada.Exceptions.Exception_Message (E) =
                                (case Fault is when At_Start => "start", when At_Release => "release", when others => "finish"));
               when S.Invalid_Decision =>
                  pragma Assert (Fault in At_Decision | During_Warmup and Self.Outcome = S.Failed);
            end;
            pragma Assert (Self.Starts = Self.Finishes);
         end if;
      end loop;
      Self.Fault := At_Cleanup;
      Self.Input (2, 1).Open := B.Price'Last;
      begin
         declare
            Item : constant P.Result := Run (Self, Settings ("10", Slip => 1));
         begin
            raise Program_Error with "invalid execution price permitted";
         end;
      exception
         when E : T.Invalid_Execution_Price =>
            pragma Assert (Self.Releases = 1 and Self.Outcome = S.Failed and Self.Starts = Self.Finishes and
                           Ada.Exceptions.Exception_Message (E) = "execution_price_range");
      end;
      Self.Input (2, 1).Open := 10.0;
      declare
         Item : constant P.Result := Run (Self, Settings ("10"));
      begin
         pragma Assert (Self.Releases = 2 and Self.Outcome = S.Completed and P.Event_Count (Item) = 1);
      end;
   end Failures;

   procedure Money_Cases is
      use Ada.Text_IO;
   begin
      pragma Assert (M.Parse (M.Image (M.Amount'First)) = M.Amount'First and
                     M.Parse (M.Image (M.Amount'Last)) = M.Amount'Last);
      pragma Assert (M.Parse ("-0.00000001") = -1 and M.Parse ("0.00000001") = 1 and M.Image (M.Parse ("-0")) = "0.00000000");
      pragma Assert (M.Image (M.Amount'Last) = "99999999999999999999999999999.99999999");
      for I in 1 .. 7 loop
         declare
            Text : constant String := (case I is when 1 => "", when 2 => "1.", when 3 => "+1", when 4 => "-",
              when 5 => "1e2", when 6 => "1.001000000", when others => "100000000000000000000000000000");
         begin
            if M.Parse (Text) = 0 then
               null;
            end if;
            raise Program_Error with "invalid money permitted";
         exception
            when M.Invalid_Amount => null;
         end;
      end loop;
      begin
         if T.Fee ((1, 10_000), M.Amount'Last) = 0 then
            null;
         end if;
         raise Program_Error with "monetary overflow permitted";
      exception
         when Constraint_Error => null;
      end;
      begin
         if T.Execution_Price (0.00000001, BT.Sell, 1) = 0.0 then
            null;
         end if;
         raise Program_Error with "zero execution price permitted";
      exception
         when T.Invalid_Execution_Price => null;
      end;
      if Ada.Command_Line.Argument_Count = 1 then
         Put_Line (M.Image (M.Notional (B.Price'Last, S.Quantity'Last)));
         Put_Line (M.Image (M.Notional (0.00000001, 0.00000001)));
         Put_Line (M.Image (M.Notional (0.00000003, 0.5)));
         Put_Line (M.Image (M.Notional (0.00000005, 0.5)));
         Put_Line (M.Image (M.Released_Basis (M.Amount'Last, 9_999_999_999.99999998, S.Quantity'Last)));
         Put_Line (M.Image (T.Fee ((2, 5_000), 5)));
         Put_Line (M.Image (T.Fee ((2, 5_000), 3)));
         Put_Line (B.Price'Image (T.Execution_Price (0.00000001, BT.Buy, 1)));
         Put_Line (B.Price'Image (T.Execution_Price (0.00000002, BT.Sell, 1)));
      end if;
   end Money_Cases;
begin
   Money_Cases;
   if Ada.Command_Line.Argument_Count = 0 then
      Hand_Cases;
      Fractional;
      Funding;
      Gaps;
      Metrics;
      Drawdown_Ordering;
      Failures;
      Completion_Failure;
      P.Test_Checks.Run;
      Ada.Text_IO.Put_Line ("portfolio: exact ledger, funding, causal marks, analytics and lifecycle passed");
   end if;
end Test_Portfolio;