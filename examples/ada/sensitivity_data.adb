--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Sizing;
with Market.Bars;
with Market.Collection;
with Market.Storage;

package body Sensitivity_Data is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package P renames Market.Backtest.Portfolios;
   package S renames Market.Strategies;
   package K renames Market.Storage;
   package O renames Market.Optimization;
   use type R.Phase;
   Key : constant K.Series := (B.Synthetic, To_Unbounded_String ("COST"), B.Synthetic_Feed, B.Raw,
                                To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
                                To_Unbounded_String ("2024-01-01"));

   procedure Generate (Input : in out R.Snapshot; Openings : out Market.Backtest.Execution_Schedule;
                       Losing_Cycle, Missing_Release : Natural := 0) is
      Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
      Sessions : C.Session_Lists.Vector;
      procedure Read (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
                      Visit : not null access procedure (Actual : K.Series; Item : B.Bar)) is
         pragma Unreferenced (First, Last, Limit);
      begin
         for I in 1 .. Openings'Length loop
            if I /= Missing_Release then
               declare
                  Price : constant B.Price := (if (I - 1) mod 4 < 2 then 10.00000001
                    elsif (I - 1) / 4 + 1 = Losing_Cycle then 9.40000001 else 10.40000001);
               begin
                  Visit (Series, B.Create ("COST", Sessions (I).Label_UTC, Price, Price, Price, Price, 50.0,
                                           Series.Provider, Series.Feed, Series.Adjustment));
               end;
            end if;
         end loop;
      end Read;
   begin
      for I in Openings'Range loop
         declare
            Day : constant C.Date := Ada.Calendar.Formatting.Image
              (Epoch + Duration ((I - Openings'First) * 86_400)) (1 .. 10);
         begin
            Sessions.Append (C.Session'(Day, Day & "T00:00:00Z", Day & "T21:00:00Z"));
            Openings (I) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      declare
         First : constant C.Date := Sessions.First_Element.Day;
         Last : constant C.Date := Sessions.Last_Element.Day;
      begin
         R.Admit (Input, (First, First, Last, Sessions.Last_Element.Eligible_UTC, R.Allow_Missing),
                  C.Create_Calendar ("cost-invented-v1", "UTC", First, Last, Sessions, R.Max_Sessions),
                  [Key], Read'Access);
      end;
   end Generate;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "target" else Index'Image);
   function Build (Size : Natural; Index : O.Coordinates) return Positive is (Index (1));
   function Canonical (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is (True);

   function Target (Item : Positive) return S.Target_Quantity is
      use type S.Quantity;
   begin
      return (if Item = 1 then 1.0 elsif Item = 2 then 0.0 else 1.0 / Item);
   end Target;

   type Fixed_Rule is limited new S.Strategy with record
      Item : Positive;
      Seen : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Fixed_Rule);
   overriding procedure On_Release (Self : in out Fixed_Rule; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Fixed_Rule; Outcome : S.Run_Outcome) is null;

   overriding procedure Start (Self : in out Fixed_Rule) is
   begin
      if Self.Seen /= 0 then
         raise Program_Error with "reused fixed strategy";
      end if;
   end Start;

   overriding procedure On_Release (Self : in out Fixed_Rule; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      if R.Information (Batch).Stage = R.Evaluation then
         Self.Seen := Self.Seen + 1;
         if R.Available (Batch, 1) and then Self.Item /= 2 then
            if Self.Seen = 1 then
               S.Set_Target (Decisions, 1, Key, Target (Self.Item));
            elsif Self.Seen = 2 then
               S.Set_Target (Decisions, 1, Key, 0.0);
            end if;
         end if;
      end if;
   end On_Release;

   type Account_Rule is limited new P.Account_Strategy with record
      Item : Positive;
      Finance : P.Configuration;
      Seen : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Account_Rule);
   overriding procedure On_Account_Release
     (Self : in out Account_Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Account_Rule; Outcome : S.Run_Outcome) is null;

   overriding procedure Start (Self : in out Account_Rule) is
   begin
      if Self.Seen /= 0 then
         raise Program_Error with "reused account strategy";
      end if;
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Account_Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set) is
      use type Market.Backtest.Money.Amount, S.Quantity;
      package BT renames Market.Backtest;
      Balances : constant P.Balances := P.Balances_Of (Account);
   begin
      if Self.Seen = 0 and then
        (Balances.Cash /= Self.Finance.Starting_Capital or else Balances.Equity /= Balances.Cash or else
         P.Position_At (Account, 1).Shares /= 0.0 or else P.Position_At (Account, 1).Desired.Present)
      then
         raise Program_Error with "reused portfolio state";
      end if;
      if R.Information (Batch).Stage = R.Evaluation then
         Self.Seen := Self.Seen + 1;
         if R.Available (Batch, 1) and then Self.Item /= 2 then
            if Self.Seen = 1 then
               S.Set_Target (Decisions, 1, Key, BT.Sizing.Cash_Budget
                 (Balances.Cash, BT.Costs.Execution_Price (B.Close_Price (R.Observation (Batch, 1)),
                  BT.Buy, Self.Finance.Slippage), Self.Finance.Commission, Target (Self.Item)));
            elsif Self.Seen = 2 then
               S.Set_Target (Decisions, 1, Key, 0.0);
            end if;
         end if;
      end if;
   end On_Account_Release;

   function Fixed (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      return Self : Fixed_Rule do
         Self.Item := Item;
      end return;
   end Fixed;

   function Account (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      return Self : Account_Rule do
         Self.Item := Item;
         Self.Finance := Finance;
      end return;
   end Account;
end Sensitivity_Data;