--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Indicators;
with Market.Reference.Intraday.Buy_Hold;
with Market.Reference.Intraday.Cash;
with Market.Reference.Intraday.Dual_SMA;
with Market.Reference.Intraday.RSI;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday.Runner;

--  Hand-computed decisions of the four minute reference rules. Two series
--  share a symbol; the schedule crosses midnight and has a break, single
--  gaps and a release without any observation.
procedure Test_Reference_Minute is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package Ref renames Market.Reference.Intraday;
   use type S.Quantity, B.Price;

   A_Day : constant String := "2024-01-02";
   B_Day : constant String := "2024-01-03";
   Labels : constant array (1 .. 9) of C.Timestamp :=
     [A_Day & "T23:57:00Z", A_Day & "T23:58:00Z", A_Day & "T23:59:00Z", B_Day & "T00:00:00Z",
      B_Day & "T00:05:00Z", B_Day & "T00:06:00Z", B_Day & "T00:07:00Z", B_Day & "T00:08:00Z",
      B_Day & "T00:09:00Z"];
   --  Zero means no observation.
   Closes : constant array (1 .. 2, Labels'Range) of B.Price'Base :=
     [[10.0, 11.0, 12.0, 0.0, 11.0, 9.0, 8.0, 12.0, 0.0],
      [0.0, 20.0, 0.0, 20.0, 21.0, 0.0, 0.0, 19.0, 0.0]];

   function Key (Asof : String) return Market.Storage.Series is
     (B.Synthetic, To_Unbounded_String ("SAME"), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Asof));
   Keys : constant Market.Replay.Series_List := [Key (A_Day), Key (B_Day)];

   procedure Read
     (Series : Market.Storage.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : B.Bar))
   is
      Slot : constant Positive := (if Series.Asof = A_Day then 1 else 2);
      Sent : Natural := 0;
   begin
      for I in Labels'Range loop
         if Labels (I) >= First and then Labels (I) <= Last and then Closes (Slot, I) > 0.0 then
            Visit (Series, B.Create ("SAME", Labels (I), Closes (Slot, I), Closes (Slot, I), Closes (Slot, I),
                                     Closes (Slot, I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;

   Input : aliased R.Snapshot;

   --  One character per evaluation release 3 .. 9: L long, F flat, - none.
   procedure Check (Name : String; Self : in out S.Intraday.Strategy'Class; First, Second : String) is
      Seen : array (1 .. 2) of String (1 .. 7);
      Next : Positive;
      procedure Consume (Batch : S.Intraday.Runner.Decision_Batch) is
      begin
         pragma Assert (S.Intraday.Runner.Information (Batch).Sequence = Next + 2);
         for I in 1 .. S.Intraday.Runner.Intention_Count (Batch) loop
            declare
               Item : constant S.Intraday.Runner.Intention := S.Intraday.Runner.Intention_At (Batch, I);
               Slot : constant Positive := (if Item.Key.Asof = A_Day then 1 else 2);
            begin
               pragma Assert (Item.Target in 0.0 | 1.25);
               Seen (Slot) (Next) := (if Item.Target = 0.0 then 'F' else 'L');
            end;
         end loop;
         Next := Next + 1;
      end Consume;
   begin
      --  The second pass proves that Start discards all earlier state.
      for Pass in 1 .. 2 loop
         Seen := [others => [others => '-']];
         Next := 1;
         declare
            Cursor : R.Session := R.Initialize (Input'Access);
         begin
            S.Intraday.Runner.Run (Self, Cursor, 2.0, Consume'Access);
         end;
         if Next /= 8 or else Seen (1) /= First or else Seen (2) /= Second then
            raise Program_Error with Name & Pass'Image & ": " & Seen (1) & " / " & Seen (2);
         end if;
      end loop;
   end Check;

   Spans : C.Intraday.Interval_Lists.Vector;
   Cash : Ref.Cash.Instance;
   Hold, Unset : Ref.Buy_Hold.Instance;
   SMA : Ref.Dual_SMA.Instance;
   RSI, Middle : Ref.RSI.Instance;
begin
   Spans.Append (C.Intraday.Interval'(A_Day, Labels (1), B_Day & "T00:01:00Z"));
   Spans.Append (C.Intraday.Interval'(B_Day, Labels (5), B_Day & "T00:10:00Z"));
   R.Admit (Input, (Labels (1), Labels (3), Labels (9), 0, B_Day & "T00:10:00Z", Market.Replay.Allow_Missing),
            C.Intraday.Create ("invented", "UTC", A_Day, B_Day, Spans), Keys, Read'Access);
   Ref.Buy_Hold.Configure (Hold, (Long_Target => 1.25));
   Ref.Dual_SMA.Configure (SMA, (1, 2, 1.25));
   Ref.RSI.Configure (RSI, (1, 0.0, 100.0, 1.25));
   Ref.RSI.Configure (Middle, (1, 50.0, 100.0, 1.25));
   Check ("cash", Cash, "-------", "-------");
   Check ("buy_hold", Hold, "L------", "-L-----");
   Check ("dual_sma", SMA, "L-FFFL-", "-FL--F-");
   --  Period one: 0 after a loss, 50 unchanged, 100 after a gain. An index
   --  of exactly 50 is interior for RSI and an inclusive entry for Middle.
   Check ("rsi", RSI, "F-LLLF-", "--F--L-");
   Check ("rsi entry equality", Middle, "F-LLLF-", "-LF--L-");
   begin
      Check ("unconfigured", Unset, "", "");
      raise Program_Error with "unconfigured strategy ran";
   exception
      when S.Invalid_Decision => null;
   end;
   begin
      Ref.Dual_SMA.Configure (SMA, (2, 2, 1.25));
      raise Program_Error with "equal periods accepted";
   exception
      when Market.Indicators.Invalid_Parameter => null;
   end;
   begin
      Ref.RSI.Configure (RSI, (1, 70.0, 70.0, 1.25));
      raise Program_Error with "equal thresholds accepted";
   exception
      when Market.Indicators.Invalid_Parameter => null;
   end;
   Ada.Text_IO.Put_Line ("minute reference strategies: hand-computed decisions, gaps, midnight, break and reuse");
end Test_Reference_Minute;
