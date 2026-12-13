--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies;

procedure Example_Account_Feedback is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   package S renames Market.Strategies;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package Z renames BT.Sizing;
   use type R.Phase, S.Quantity, P.Disposition;

   function Key (Symbol : String) return K.Series is
     (B.Synthetic, To_Unbounded_String (Symbol), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2024-01-01"));

   Dates : constant array (1 .. 6) of C.Date :=
     ["2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05", "2024-01-08", "2024-01-09"];
   Anchor_Closes : constant array (Dates'Range) of B.Price := [10.0, 10.0, 14.0, 6.0, 6.0, 6.0];
   Weight : constant Z.Allocation_Rate := 2_500;

   --  Hold ANCHOR after its first allocation; rebalance RESIZE at its current
   --  close. A scheduled liquidation keeps this an illustration, not a signal.
   type Allocation_Demo is limited new P.Account_Strategy with null record;
   overriding procedure Start (Self : in out Allocation_Demo) is null;
   overriding procedure Finish (Self : in out Allocation_Demo; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Allocation_Demo; Batch : R.Batch; Account : P.Account_Snapshot;
      Decisions : in out S.Decision_Set);

   overriding procedure On_Account_Release
     (Self : in out Allocation_Demo; Batch : R.Batch; Account : P.Account_Snapshot;
      Decisions : in out S.Decision_Set)
   is
      pragma Unreferenced (Self);
      Info : constant R.Release := P.Information (Account);
      Balances : constant P.Balances := P.Balances_Of (Account);
   begin
      Put_Line ("release" & Info.Sequence'Image & " " & Info.Stage'Image &
                " cash=" & M.Image (Balances.Cash) & " invested=" & M.Image (Balances.Market_Value) &
                " equity=" & M.Image (Balances.Equity));
      for Slot in 1 .. P.Instrument_Count (Account) loop
         declare
            Pos : constant P.Position := P.Position_At (Account, Slot);
            Pending : constant String := (if Pos.Unresolved.Present then Pos.Unresolved.Target'Image else " none");
            Target : S.Target_Quantity;
         begin
            Put ("  " & To_String (Pos.Key.Symbol) & " held" & Pos.Shares'Image & " pending" & Pending);
            if Info.Stage = R.Warm_Up or else not R.Available (Batch, Slot) or else
              (Slot = 1 and then Pos.Desired.Present and then Info.Sequence < 5)
            then
               Put_Line ("; no proposal");
            else
               Target := (if Info.Sequence >= 5 then 0.0 else
                            S.Target_Quantity'Min (P.Target_Ceiling (Account),
                              Z.Percent_Of_Equity (Balances.Equity, Weight, Pos.Mark.Price)));
               if (Pos.Unresolved.Present and then Target = Pos.Unresolved.Target) or else
                 (not Pos.Unresolved.Present and then Target = Pos.Shares)
               then
                  Put_Line ("; no change");
               else
                  S.Set_Target (Decisions, Slot, Pos.Key, Target);
                  Put_Line ("; propose" & Target'Image);
               end if;
            end if;
         end;
      end loop;
   end On_Account_Release;

   procedure Read
     (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
   is
      Remaining : Natural := Limit;
      Anchor : constant Boolean := Series.Symbol = "ANCHOR";
   begin
      for I in Dates'Range loop
         declare
            Label : constant C.Timestamp := Dates (I) & "T05:00:00Z";
            Close : constant B.Price := (if Anchor then Anchor_Closes (I) else 10.0);
            Open : constant B.Price := (if not Anchor and then I = 3 then 50.0
                                        elsif Anchor and then I = 3 then 10.0 else Close);
         begin
            if Label >= First and then Label <= Last then
               Visit (Series, B.Create (To_String (Series.Symbol), Label, Open, B.Price'Max (Open, Close),
                                        B.Price'Min (Open, Close), Close, 100.0,
                                        Series.Provider, Series.Feed, Series.Adjustment));
               Remaining := Remaining - 1;
               exit when Remaining = 0;
            end if;
         end;
      end loop;
   end Read;

   Sessions : C.Session_Lists.Vector;
   Schedule : BT.Execution_Schedule (Dates'Range);
   Input : aliased R.Snapshot;
   Strategy : Allocation_Demo;
   Settings : constant P.Configuration := (M.Parse ("1000"), 100.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
begin
   for I in Dates'Range loop
      Sessions.Append (C.Session'(Dates (I), Dates (I) & "T05:00:00Z", Dates (I) & "T21:15:00Z"));
      Schedule (I) := (Dates (I), Dates (I) & "T14:30:00Z");
   end loop;
   R.Admit (Input, (Dates (1), Dates (2), Dates (6), Dates (6) & "T23:59:59Z", R.Require_Complete),
            C.Create_Calendar ("account-demo", "UTC", Dates (1), Dates (6), Sessions, Session_Limit => 6),
            [Key ("RESIZE"), Key ("ANCHOR")], Read'Access);
   declare
      Run : constant P.Result := P.Run_With_Account (Input'Access, Strategy, Schedule, Settings);
   begin
      Put_Line ("Opening outcomes:");
      for I in 1 .. P.Event_Count (Run) loop
         declare
            Event : constant P.Opening_Event := P.Event_At (Run, I);
         begin
            if Event.Outcome /= P.Missing_Opening then
               Put_Line ("  release" & Event.Sequence'Image & " " &
                         To_String (P.Position_At (Run, Event.Slot).Key.Symbol) & " " & Event.Direction'Image &
                         Event.Quantity'Image & " @" & Event.Execution_Price'Image & " " & Event.Outcome'Image);
            end if;
         end;
      end loop;
      Put_Line ("Final equity (USD): " & M.Image (P.Summary (Run).Final.Equity));
   end;
end Example_Account_Feedback;
