--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Indicator_Fixtures; use Indicator_Fixtures;
with Market.Analysis;
with Market.Storage; use Market.Storage;

procedure Test_Analysis is
   package A renames Market.Analysis;
   use type I.Sample, A.Samples;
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

   Reader : Memory;
   Options : constant A.Settings := [(A.SMA, 2), (A.EMA, 3), (A.RSI, 2), (A.MACD, 1, 3, 2),
                                    (A.Bollinger, 2, 2.0), (A.ATR, 2), (A.SMA, 1), (A.EMA, 4_096)];
   All_Rows : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (1), Stamp (52), Options);
   Subset : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (8), Stamp (35), Options);
   Short : constant A.Snapshot := A.Evaluate (Reader, Identity, Stamp (8), Stamp (35), Options, Stamp (7));
   Direct : Suite;
   Other : Series := Identity;
   Result : A.Snapshot;
begin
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