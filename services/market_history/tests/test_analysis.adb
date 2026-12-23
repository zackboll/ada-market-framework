--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Indicator_Fixtures; use Indicator_Fixtures;
with Market.Analysis;
with Market.Storage; use Market.Storage;

procedure Test_Analysis is
   package A renames Market.Analysis;
   use type I.Sample, I.Value, A.Samples;
   function U (Text : String) return Unbounded_String renames To_Unbounded_String;
   Identity : constant Series := (B.Synthetic, U ("INVENTED"), B.Synthetic_Feed, B.Raw,
                                  U ("1Day"), U ("USD"), U ("2024-12-31"));
   function Item (J : Positive) return B.Bar is
     (Observation (J, B.Price (J mod 17 + 2), Spread => 1.0));
   function Stamp (J : Positive) return String is (B.Timestamp (Item (J)));
   type Memory is limited new Bounded_Reader with null record;
   overriding procedure List_Symbols
     (DB : Memory; After : String; Limit : Positive; Visit : not null access procedure (Symbol : String)) is null;
   overriding procedure List_Series
     (DB : Memory; Symbol : String; After : access constant Series; Limit : Positive;
      Visit : not null access procedure (Item : Series)) is null;
   overriding function Availability (DB : Memory; Key : Series; Limit : Positive)
     return Series_Availability is (raise Program_Error);
   overriding procedure Query
     (DB : Memory; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : B.Bar));
   overriding procedure Query
     (DB : Memory; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : B.Bar))
   is
   begin
      pragma Assert (Limit = 16_385);
      if Key /= Identity then
         return;
      end if;
      for J in 1 .. Limit loop
         exit when Stamp (J) > End_At;
         if Stamp (J) >= Start_At then
            Visit (Item (J));
         end if;
      end loop;
   end Query;

   --  Bar J is labelled with minute J of 2000-01-01, except that the bar at
   --  Defect is labelled one second late and the one at Repeated like the bar
   --  before it. Two labels are not stored.
   Minute_Identity : constant Series := (Identity with delta Timeframe => U ("1Min"));
   subtype Omitted is Positive range 20 .. 21;
   type Minute_Memory is limited new Memory with record
      Defect, Repeated : Natural := 0;
   end record;
   overriding procedure Query
     (DB : Minute_Memory; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : B.Bar));
   function Minute_Item (J : Positive; Late : Natural := 0) return B.Bar is
     (Observation (60 * J + Late, B.Price (J mod 17 + 2), Spread => 1.0));
   function Minute (J : Positive) return String is (B.Timestamp (Minute_Item (J)));
   --  Label of the Nth stored bar.
   function Stored (N : Positive) return String is
     (Minute (if N < Omitted'First then N else N + Omitted'Last - Omitted'First + 1));
   overriding procedure Query
     (DB : Minute_Memory; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : B.Bar))
   is
      Count : Natural := 0;
   begin
      pragma Assert (Limit = 16_385 and Key = Minute_Identity);
      for J in 1 .. 20_000 loop
         exit when Count = Limit or else Minute (J) > End_At;
         if J not in Omitted and then Minute (J) >= Start_At then
            Count := Count + 1;
            Visit (if J = DB.Defect then Minute_Item (J, Late => 1)
                   elsif J = DB.Repeated then Minute_Item (J - 1) else Minute_Item (J));
         end if;
      end loop;
   end Query;

   Reader : Memory;
   Options : constant A.Settings := [(A.SMA, 2), (A.EMA, 3), (A.RSI, 2), (A.MACD, 1, 3, 2),
                                    (A.Bollinger, 2, 2.0), (A.ATR, 2), (A.SMA, 1), (A.EMA, 4_096)];
   All_Rows : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (1), Stamp (52), Options);
   Subset : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (8), Stamp (35), Options);
   Short : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (8), Stamp (35), Options, Stamp (7));
   Direct : Suite;
   Other : Series := Identity;
   Result : A.Snapshot;

   procedure Check_Minutes is
      Minutes : Minute_Memory;
      Whole : constant A.Snapshot := A.Evaluate_Minutes (Minutes, Minute_Identity, Minute (1), Minute (60), Options);
      Part : constant A.Snapshot := A.Evaluate_Minutes (Minutes, Minute_Identity, Minute (15), Minute (40), Options);
      Seeded : constant A.Snapshot :=
        A.Evaluate_Minutes (Minutes, Minute_Identity, Minute (22), Minute (40), Options, Minute (20));
      Fresh : Suite;
      Row : Natural := 0;

      type Outcome is (Success, Bad_Input, Bad_Database, Too_Long, Too_Wide);
      function Try (Store : Bounded_Reader'Class; Key : Series; First, Last : String; From : String := "")
        return Outcome is
      begin
         Result := A.Evaluate_Minutes (Store, Key, First, Last, [(A.SMA, 2)], From);
         return Success;
      exception
         when Invalid_Input => return Bad_Input;
         when Invalid_Database => return Bad_Database;
         when A.History_Limit => return Too_Long;
         when A.Display_Limit => return Too_Wide;
      end Try;
   begin
      Initialize (Fresh, (2, 3, 2, 1, 3, 2, 2, 2));
      pragma Assert (Whole.Rows.Last_Index = 58 and Whole.Full_Stored_Prefix and Whole.Preceding = 0);
      --  Bars are counted, not minutes: the omitted labels leave no row, no
      --  update and no reset.
      for J in 1 .. 60 loop
         if J not in Omitted then
            Row := Row + 1;
            Update (Fresh, Minute_Item (J));
            declare
               D : constant Snapshot := Current (Fresh);
               R : constant A.Samples := Whole.Rows (Row);
            begin
               pragma Assert (B.Timestamp (Whole.Display (Row)) = Minute (J));
               pragma Assert (R (1) = D.S and R (2) = D.E and R (3) = D.R and R (4) = D.M.Line
                              and R (5) = D.M.Signal and R (6) = D.M.Histogram and R (11) = D.A);
               pragma Assert (R (7).Ready = D.W.Ready and then (if D.W.Ready then R (7).Amount = D.W.Middle
                              and then R (8).Amount = D.W.Upper and then R (9).Amount = D.W.Lower
                              and then R (10).Amount = D.W.Standard_Deviation));
               if J in 15 .. 40 then
                  pragma Assert (R = Part.Rows (Row - 14));
               end if;
            end;
         end if;
      end loop;
      pragma Assert (Part.Preceding = 14 and Part.First_Timestamp = Minute (1) and Part.Rows.Last_Index = 24);
      --  The explicit bound need not be stored; the next bar seeds.
      pragma Assert (Seeded.First_Timestamp = Minute (22) and Seeded.Preceding = 0 and not Seeded.Full_Stored_Prefix);
      pragma Assert (not Seeded.Rows (1) (1).Ready and Seeded.Rows (2) (1).Ready);

      --  Each function serves its own timeframe and label rule.
      pragma Assert (Try (Minutes, Identity, Minute (1), Minute (2)) = Bad_Input);
      pragma Assert (Try (Minutes, (Identity with delta Timeframe => U ("1min")), Minute (1), Minute (2)) = Bad_Input);
      begin
         Result := A.Evaluate (Minutes, Minute_Identity, Minute (1), Minute (2), Options);
         raise Program_Error;
      exception when Invalid_Input => null;
      end;
      pragma Assert (Try (Minutes, Minute_Identity, Stamp (61), Minute (9)) = Bad_Input);
      pragma Assert (Try (Minutes, Minute_Identity, Minute (1), Stamp (61)) = Bad_Input);
      pragma Assert (Try (Minutes, Minute_Identity, Minute (5), Minute (9), Stamp (61)) = Bad_Input);
      pragma Assert (Try (Minutes, Minute_Identity, Minute (5), Minute (9), Minute (6)) = Bad_Input);
      pragma Assert (Try (Minutes, Minute_Identity, Minute (5), "9999-12-31T23:59:00Z") = Bad_Input);
      pragma Assert (Try (Minutes, Minute_Identity, Minute (20), Minute (21)) = Success
                     and then Result.Rows.Is_Empty and then Result.Preceding = 19);

      --  Limits count stored bars.
      pragma Assert (Try (Minutes, Minute_Identity, Stored (1), Stored (999)) = Success);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (1), Stored (1_000)) = Success
                     and then Result.Rows.Last_Index = 1_000);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (1), Stored (1_001)) = Too_Wide);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (16_383), Stored (16_383)) = Success);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (16_384), Stored (16_384)) = Success
                     and then Result.Preceding = 16_383);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (16_385), Stored (16_385)) = Too_Long);
      pragma Assert (Try (Minutes, Minute_Identity, Stored (16_385), Stored (16_385), Stored (2)) = Success);

      --  Every bar read is checked: warm-up, displayed, and the excess bar of
      --  either limit. A defect outside the bars read is not seen.
      for Defect in Positive range 5 .. 6 loop
         declare
            Late : constant Minute_Memory := (Memory with Defect => Defect, Repeated => 0);
            Twice : constant Minute_Memory := (Memory with Defect => 0, Repeated => Defect);
         begin
            for First in 5 .. 8 loop
               pragma Assert (Try (Late, Minute_Identity, Minute (First), Minute (9)) = Bad_Database);
               pragma Assert (Try (Twice, Minute_Identity, Minute (First), Minute (9)) = Bad_Database);
            end loop;
            pragma Assert (Try (Late, Minute_Identity, Minute (8), Minute (9), Minute (7)) = Success);
         end;
      end loop;
      declare
         Wide : constant Minute_Memory := (Memory with Defect => 1_003, Repeated => 0);
         Long : constant Minute_Memory := (Memory with Defect => 16_387, Repeated => 0);
      begin
         pragma Assert (Stored (1_001) = Minute (1_003) and Stored (16_385) = Minute (16_387));
         pragma Assert (Try (Wide, Minute_Identity, Stored (1), Stored (1_002)) = Bad_Database);
         pragma Assert (Try (Long, Minute_Identity, Stored (16_385), Stored (16_386)) = Bad_Database);
      end;
   end Check_Minutes;
begin
   Check_Minutes;
   Initialize (Direct, (2, 3, 2, 1, 3, 2, 2, 2));
   pragma Assert (Subset.Full_Stored_Prefix and Subset.First_Timestamp = Stamp (1) and Subset.Preceding = 7);
   pragma Assert (not Short.Full_Stored_Prefix and Short.First_Timestamp = Stamp (7) and Short.Preceding = 1);
   pragma Assert (Short.Rows (1) (1).Ready and not Short.Rows (1) (2).Ready);
   pragma Assert (Subset.Display.Last_Index = 28 and B.Timestamp (Subset.Display.First_Element) = Stamp (8));
   for J in 1 .. 52 loop
      Update (Direct, Item (J));
      declare
         D : constant Snapshot := Current (Direct);
         R : constant A.Samples := All_Rows.Rows (J);
      begin
         pragma Assert (R (1) = D.S and R (2) = D.E and R (3) = D.R and R (4) = D.M.Line
                        and R (5) = D.M.Signal and R (6) = D.M.Histogram and R (11) = D.A);
         pragma Assert (R (12).Ready and not R (13).Ready);
         pragma Assert (R (4).Ready = (J >= 3) and R (5).Ready = (J >= 4));
         if D.W.Ready then
            pragma Assert (R (7) = (True, Stamp (J), D.W.Middle) and R (8) = (True, Stamp (J), D.W.Upper)
                           and R (9) = (True, Stamp (J), D.W.Lower) and R (10) = (True, Stamp (J), D.W.Standard_Deviation));
         else
            pragma Assert (for all K in 7 .. 10 => not R (K).Ready);
         end if;
         if J in 8 .. 35 then
            pragma Assert (R = Subset.Rows (J - 7));
         end if;
      end;
   end loop;
   Other.Asof := U ("2024-12-30");
   Result := A.Evaluate (Reader, Other, Stamp (1), Stamp (3), Options);
   pragma Assert (Result.Rows.Is_Empty and Result.First_Timestamp = "");
   begin
      Result := A.Evaluate (Reader, Identity, Stamp (1), Stamp (1_001), Options);
      raise Program_Error;
   exception when A.Display_Limit => null;
   end;
   begin
      Result := A.Evaluate (Reader, Identity, Stamp (16_385), Stamp (16_385), Options);
      raise Program_Error;
   exception when A.History_Limit => null;
   end;
   begin
      Result := A.Evaluate (Reader, Identity, Stamp (1), Stamp (10), [(A.Bollinger, 8, I.Value'Last)]);
      raise Program_Error;
   exception when I.Numerical_Error => null;
   end;
end Test_Analysis;