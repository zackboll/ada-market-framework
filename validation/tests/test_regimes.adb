--  SPDX-License-Identifier: Apache-2.0
--  Synthetic clock and financial rejection checks; emits rows for the
--  independent oracle. No arguments, nonzero on failure. See docs/market-regimes.md.

with Ada.Text_IO; use Ada.Text_IO;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Collection;
with Market.Storage;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Regimes.Analysis;

procedure Test_Regimes is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package B renames BT.Benchmarks;
   package S renames Market.Strategies;
   package R renames Market.Replay;
   package V renames Market.Validation;
   package G renames V.Regimes;
   package A renames G.Analysis;
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   use type Big.Big_Integer, A.Assignment;
   use type G.Classification, G.Regime, G.Reason, G.Direction, G.Volatility, G.Perf.Ratio;
   Prices : constant array (1 .. 13) of Natural := [100, 110, 99, 99, 99, 0, 110, 110, 121, 121, 140, 160, 100];
   Data : Continuous_Data.Quotes (Prices'Range, 1 .. 1);
   Rules : constant G.Policy := (1, 1_000, 2, 1_000, 1);
   Bounds : constant G.Budget := (13, 13, 13, 7, 49);
   function Make (Alter : Natural := 0; Limits : G.Budget := Bounds) return G.Timeline is
      Input : R.Snapshot;
      Copy : Continuous_Data.Quotes := Data;
      Opens : BT.Execution_Schedule (Prices'Range);
   begin
      if Alter > 0 then
         Copy (Alter, 1) := (400.0, 400.0);
      end if;
      Continuous_Data.Generate (Input, Opens, Copy);
      return G.Classify (Input, 1, Opens, 1, Rules, Limits);
   end Make;

   procedure Late is
      package C renames Market.Collection;
      Base, Delayed : R.Snapshot;
      Opens : BT.Execution_Schedule (Prices'Range);
      Sessions : C.Session_Lists.Vector;
      procedure Read (Key : Market.Storage.Series; First, Last : C.Timestamp; Limit : Positive;
                      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
         procedure Forward (Item : Market.Bars.Bar) is
         begin
            Visit (Key, Item);
         end Forward;
      begin
         for I in Prices'Range loop
            R.Visit_Observation (Base, I, 1, Forward'Access);
         end loop;
      end Read;
   begin
      Continuous_Data.Generate (Base, Opens, Data);
      for I in Prices'Range loop
         declare
            Day : C.Session := R.Scheduled_Session (Base, I);
         begin
            if I = 3 then
               Day.Eligible_UTC := Opens (4).Opens_At;
            end if;
            Sessions.Append (Day);
         end;
      end loop;
      declare
         First : constant C.Date := Sessions.First_Element.Day;
         Last : constant C.Date := Sessions.Last_Element.Day;
      begin
         R.Admit (Delayed, (First, First, Last, Sessions.Last_Element.Eligible_UTC, R.Allow_Missing),
                  C.Create_Calendar ("delayed", "UTC", First, Last, Sessions, R.Max_Sessions),
                  [R.Key_At (Base, 1)], Read'Access);
      end;
      declare
         Clock : constant G.Timeline := G.Classify (Delayed, 1, Opens, 1, Rules, Bounds);
      begin
         pragma Assert (G.Row (Clock, 4).Sigma.Status = G.Not_Released and G.Row (Clock, 5).Sigma.Status = G.Ready,
                        "strict release cutoff");
      end;
   end Late;

   type Hold is limited new S.Strategy with null record;
   overriding procedure Start (Self : in out Hold) is null;
   overriding procedure Finish (Self : in out Hold; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Hold; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Hold; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), (if R.Information (Batch).Sequence = 1 then 1.0 else 0.0));
   end On_Release;

   type Account_Hold is limited new P.Account_Strategy with null record;
   overriding procedure Start (Self : in out Account_Hold) is null;
   overriding procedure Finish (Self : in out Account_Hold; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Account_Hold; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure On_Account_Release
     (Self : in out Account_Hold; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set) is
   begin
      S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), (if P.Information (Account).Sequence = 1 then 1.0 else 0.0));
   end On_Account_Release;

   function Finance (Mismatch : Natural := 0; Episodes : Natural := 3) return A.Report is
      Input : aliased R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 5);
      --  Buy at 10 with a fee of 1, sell at 1 with a fee of 1: zero cash.
      Quotes : constant Continuous_Data.Quotes (1 .. 5, 1 .. 1) :=
        [[(10.0, 10.0)], [(10.0, 10.0)], [(1.0, 1.0)], [(1.0, 1.0)], [(1.0, 1.0)]];
      Self : Hold;
      Aware : Account_Hold;
      Settings : constant P.Configuration :=
        (M.Parse ("11"), 2.0, (M.Parse ("1"), 0), 0, P.Cash_Constrained_Next_Open, 252);
      Budget : constant A.Limits := (5, 5, 7, Episodes);
   begin
      Continuous_Data.Generate (Input, Opens, Quotes);
      declare
         Ledger : constant P.Result := P.Run (Input'Access, Self, Opens, Settings);
         Match : constant B.Result := B.Compare (Ledger, Input'Access, Opens, (Mode => B.Cash), Settings, (5, 5, 5));
      begin
         if Mismatch > 0 then
            Opens (4).Opens_At := Opens (4).Day & "T14:30:01Z";
         end if;
         declare
            Clock : constant G.Timeline := G.Classify (Input, 1, Opens, 1, Rules, Bounds);
         begin
            if Mismatch = 2 then
               return A.Attribute (Match, Clock, Budget);
            end if;
            return Result : constant A.Report := A.Attribute (Ledger, Clock, Budget) do
               declare
                  Other : constant P.Result := P.Run_With_Account (Input'Access, Aware, Opens, Settings);
                  Actual : constant A.Report := A.Attribute (Other, Clock, Budget);
                  Paired : constant A.Report := A.Attribute (Match, Clock, Budget);
                  Changed : R.Snapshot;
                  Variant : Continuous_Data.Quotes := Quotes;
                  Total, Defined, Undefined : Natural := 0;
               begin
                  Variant (4, 1).Close := 25.0;
                  Continuous_Data.Generate (Changed, Opens, Variant);
                  declare
                     Later : constant G.Timeline := G.Classify (Changed, 1, Opens, 1, Rules, Bounds);
                     After : constant A.Report := A.Attribute (Ledger, Later, Budget);
                  begin
                     for I in 1 .. 4 loop
                        pragma Assert (Result.Periods (I) = After.Periods (I), "financial prefix");
                     end loop;
                     pragma Assert (Result.Periods (5).Clock.Label /= After.Periods (5).Clock.Label);
                  end;
                  pragma Assert (Actual.Net = Result.Net and Actual.By_Label (G.Unknown).Realized = -1_100_000_000
                                   and Actual.By_Label (G.Unknown).Commissions = 200_000_000, "account attribution");
                  for C of Paired.By_Label loop
                     Total := Total + C.Scheduled;
                     Defined := Defined + C.Active.Defined;
                     Undefined := Undefined + C.Undefined;
                  end loop;
                  pragma Assert (Total = 5 and Defined = 3 and Undefined = 2, "zero prior equity");
               end;
            end return;
         end;
      end;
   end Finance;
begin
   for I in Prices'Range loop
      Data (I, 1) := (Market.Bars.Price (Prices (I)), Market.Bars.Price (Prices (I)));
   end loop;
   declare
      Clock : constant G.Timeline := Make;
      function Image (X : G.Reading) return String is
        (if X.Status = G.Ready then X.Value'Image else " " & X.Status'Image);
   begin
      pragma Assert (G.Identity (Clock) = G.Identity (Make));
      pragma Assert (G.Row (Clock, 3).Trend = G.Rising and G.Row (Clock, 4).Trend = G.Falling, "direction boundary");
      pragma Assert (G.Row (Clock, 4).Risk = G.High and G.Row (Clock, 5).Risk = G.Low, "prior volatility");
      pragma Assert (G.Summary (Clock, G.Unknown).Episodes = 2 and G.Summary (Clock, G.Unknown).Longest = 3 and
                       G.Summary (Clock, G.Unknown).To_Label (G.Unknown) = 4, "unknown transitions");
      for I in Prices'Range loop
         declare
            Altered : constant G.Timeline := Make (I);
            C : constant G.Classification := G.Row (Clock, I);
         begin
            for J in 1 .. I loop
               pragma Assert (G.Row (Altered, J) = G.Row (Clock, J), "future perturbation");
            end loop;
            Put_Line ("Synthetic" & I'Image & " " & C.Label'Image & " " & Image (C.Change) & " " & Image (C.Sigma));
         end;
      end loop;
   end;
   Late;
   declare
      Empty : R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 0);
   begin
      declare
         Bad : constant G.Timeline := G.Classify (Empty, 1, Opens, 1, Rules, Bounds);
      begin
         raise Program_Error with G.Identity (Bad);
      end;
   exception
      when G.Invalid_Reference => null;
   end;
   declare
      Base : R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 5);
      Flat : constant Continuous_Data.Quotes (1 .. 5, 1 .. 1) :=
        [[(100.0, 100.0)], [(150.0, 150.0)], [(150.0, 150.0)], [(75.0, 75.0)], [(75.0, 75.0)]];
   begin
      Continuous_Data.Generate (Base, Opens, Flat);
      --  Returns +1/2, 0, -1/2 have exact sample sigma 1/2.
      pragma Assert (G.Row (G.Classify (Base, 1, Opens, 5, (1, 5000, 3, 5000, 1), Bounds), 1).Label = G.Falling_High);
      Opens (3).Day := Opens (4).Day;
      begin
         declare
            Bad : constant G.Timeline := G.Classify (Base, 1, Opens, 5, Rules, Bounds);
         begin
            raise Program_Error with G.Identity (Bad);
         end;
      exception
         when G.Invalid_Reference => null;
      end;
   end;
   for I in 1 .. 2 loop
      begin
         declare
            Bad : constant A.Report := Finance (I);
         begin
            raise Program_Error with Bad.ID;
         end;
      exception
         when A.Misaligned => null;
      end;
   end loop;
   begin
      declare
         Bad : constant G.Timeline := Make (Limits => (13, 13, 12, 7, 49));
      begin
         raise Program_Error with G.Identity (Bad);
      end;
   exception
      when V.Limit_Exceeded => null;
   end;
   begin
      declare
         Bad : constant A.Report := Finance (Episodes => 0);
      begin
         raise Program_Error with Bad.ID;
      end;
   exception
      when V.Limit_Exceeded => null;
   end;
   declare
      Owned : constant A.Report := Finance;
   begin
      pragma Assert (Owned.Maximum = 1 and Owned.Drawdowns (1).Magnitude = 1.0 and
                       not Owned.Drawdowns (1).Recovered, "owned drawdown");
   end;
end Test_Regimes;
