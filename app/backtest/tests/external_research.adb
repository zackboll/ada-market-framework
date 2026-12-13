--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Collection.Calendars;
with Market.Indicators.SMA;
with Market.Replay.SQLite;
with Market.Strategies;

procedure External_Research is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package C renames Market.Collection;
   package B renames Market.Bars;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package I renames Market.Indicators;
   use type R.Phase, I.Value, BT.Money.Amount;

   type Parameters is record
      Period : I.Period_Type;
      Target : S.Target_Quantity;
   end record;

   --  This example selects exactly one series. A multi-series consumer
   --  must own one indicator instance per full replay slot.
   type Strategy is limited new S.Strategy with record
      Settings : Parameters;
      Average : I.SMA.State;
   end record;
   overriding procedure Start (Self : in out Strategy);
   overriding procedure On_Release (Self : in out Strategy; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Strategy; Outcome : S.Run_Outcome) is null;

   overriding procedure Start (Self : in out Strategy) is
   begin
      I.SMA.Initialize (Self.Average, Self.Settings.Period);
   end Start;

   overriding procedure On_Release (Self : in out Strategy; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      if R.Available (Batch, 1) then
         declare
            Bar : constant B.Bar := R.Observation (Batch, 1);
         begin
            I.SMA.Update (Self.Average, Bar);
            declare
               Mean : constant I.Sample := I.SMA.Current (Self.Average);
            begin
               if R.Information (Batch).Stage = R.Evaluation and then Mean.Ready then
                  S.Set_Target (Decisions, 1, R.Key_At (Batch, 1),
                                (if I.Value (B.Close_Price (Bar)) > Mean.Amount then Self.Settings.Target else 0.0));
               end if;
            end;
         end;
      end if;
   end On_Release;

   Calendar : constant C.Calendars.Snapshot := C.Calendars.Read_Private (Ada.Command_Line.Argument (2));
   Keys : constant R.Series_List :=
     (1 => (B.Synthetic, To_Unbounded_String ("INVENT00"), B.Synthetic_Feed, B.Raw,
            To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2000-01-01")));
   Openings : constant BT.Execution_Schedule :=
     (("2000-01-03", "2000-01-03T14:30:00Z"), ("2000-01-04", "2000-01-04T14:30:00Z"),
      ("2000-01-05", "2000-01-05T14:30:00Z"), ("2000-01-06", "2000-01-06T14:30:00Z"));
   Input : aliased R.Snapshot;
   Self : Strategy;
begin
   Self.Settings := (Period => 2, Target => 1.25);
   R.SQLite.Capture (Input, Ada.Command_Line.Argument (1),
                     ("2000-01-03", "2000-01-04", "2000-01-06", "2000-01-06T23:59:59Z", R.Require_Complete),
                     Calendar.Calendar, Keys);
   declare
      Run : constant P.Result := P.Run (Input'Access, Self, Openings,
                                        (3_200_000_000, 2.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252));
      Report : constant P.Report := P.Summary (Run);
   begin
      pragma Assert (Report.Buys = 1 and Report.Sells = 0 and Report.Intentions = 3);
      pragma Assert (Report.Final.Equity = 2_825_000_000);
      Ada.Text_IO.Put_Line ("synthetic final equity: " & BT.Money.Image (Report.Final.Equity));
   end;
end External_Research;