--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;

separate (Market.Web.Server.History)
procedure Serve_Analysis
  (Reader : Bounded_Reader'Class; Route : Analysis_Route; Selection : Filter; Response : in out Responses.Response)
is
   use Ada.Strings.Fixed;
   package A renames Market.Analysis;
   package I renames Market.Indicators;
   package Numbers is new Ada.Text_IO.Float_IO (I.Value);
   Options : A.Settings (1 .. A.Max_Instances);
   Labels : array (Options'Range) of Unbounded_String;
   Last : Natural := 0;
   Json : Builder (Response.Content'Access);

   function Multiplier (Text : String) return I.Value is
      use type I.Value;
      Dot : constant Natural := Index (Text, ".");
   begin
      if Text'Length not in 1 .. 6 or else Text (Text'First) not in '0' .. '9'
        or else (Text (Text'First) = '0' and then Dot /= Text'First + 1)
        or else (Dot /= 0 and then (Text'Last - Dot not in 1 .. 3 or else Text (Text'Last) = '0'))
        or else (for some J in Text'Range => J /= Dot and then Text (J) not in '0' .. '9')
      then
         raise Invalid_Query;
      end if;
      declare
         K : constant I.Value := I.Value'Value (Text);
      begin
         if K > 100.0 then
            raise Invalid_Query;
         end if;
         return K;
      end;
   end Multiplier;

   function Parse_One (Text : String) return A.Configuration is
      function Period (S : String) return Positive is (Limit_Value (S, I.Max_Period));
      Tail : constant String := Text (Text'First + 1 .. Text'Last);
      Split : constant Natural := Index (Tail, "_");
   begin
      case Text (Text'First) is
         when 's' => return (A.SMA, Period (Tail));
         when 'e' => return (A.EMA, Period (Tail));
         when 'r' => return (A.RSI, Period (Tail));
         when 'a' => return (A.ATR, Period (Tail));
         when 'b' | 'm' =>
            if Split = 0 then
               raise Invalid_Query;
            end if;
            declare
               N : constant Positive := Period (Tail (Tail'First .. Split - 1));
               Rest : constant String := Tail (Split + 1 .. Tail'Last);
               Next : constant Natural := Index (Rest, "_");
            begin
               if Text (Text'First) = 'b' then
                  return (A.Bollinger, N, Multiplier (Rest));
               elsif Next = 0 then
                  raise Invalid_Query;
               end if;
               return (A.MACD, N, Period (Rest (Rest'First .. Next - 1)), Period (Rest (Next + 1 .. Rest'Last)));
            end;
         when others => raise Invalid_Query;
      end case;
   end Parse_One;

   procedure Decode (Text : String) is
      First : Positive := Text'First;
   begin
      for J in Text'First .. Text'Last + 1 loop
         if J > Text'Last or else Text (J) = '-' then
            if First = J or else Last = Options'Last then
               raise Invalid_Query;
            end if;
            Last := Last + 1;
            Options (Last) := Parse_One (Text (First .. J - 1));
            Labels (Last) := To_Unbounded_String (Text (First .. J - 1));
            First := J + 1;
         end if;
      end loop;
      A.Validate (Options (1 .. Last));
   end Decode;

   function Image (X : I.Value) return Sparrow.UTF8_String is
      use type I.Value;
      Buffer : String (1 .. 29);
   begin
      if not (X >= I.Value'First and then X <= I.Value'Last) then
         raise I.Numerical_Error;
      end if;
      Numbers.Put (Buffer, X, Aft => 20, Exp => 5);
      return Sparrow.UTF8_String (Trim (Buffer, Ada.Strings.Left));
   exception
      when Ada.Text_IO.Layout_Error | Constraint_Error => raise I.Numerical_Error;
   end Image;

   procedure Write (Data : A.Snapshot) is
      Column : Natural := 0;
      procedure Output (Name : Sparrow.UTF8_String) is
      begin
         Column := Column + 1;
         Json.Key (Name);
         Json.Begin_Array;
         for Row of Data.Rows loop
            if Row (Column).Ready then
               Json.Value (Image (Row (Column).Amount));
            else
               Json.Null_Value;
            end if;
         end loop;
         Json.End_Array;
      end Output;
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("schema_version", Long_Long_Integer'(1));
      Json.Key ("series");
      Write_Key (Json, Selection.Key);
      if Route = Minute_Analyze then
         Json.Member ("interval_seconds", Long_Long_Integer'(60));
      end if;
      Json.Key ("calculation");
      Json.Begin_Object;
      if Length (Data.First_Timestamp) = 0 then
         Json.Null_Member ("first_timestamp");
      else
         Json.Member ("first_timestamp", Sparrow.UTF8_String (To_String (Data.First_Timestamp)));
      end if;
      Json.Member ("preceding_observations", Long_Long_Integer (Data.Preceding));
      Json.Member ("observations_processed", Long_Long_Integer (Data.Preceding + Data.Rows.Last_Index));
      Json.Member ("full_stored_prefix", Data.Full_Stored_Prefix);
      Json.End_Object;
      Json.Key ("bars");
      Json.Begin_Array;
      for Item of Data.Display loop
         Write_Bar (Json, Item);
      end loop;
      Json.End_Array;
      Json.Key ("indicators");
      Json.Begin_Array;
      for J in 1 .. Last loop
         Json.Begin_Object;
         Json.Member ("config", Sparrow.UTF8_String (To_String (Labels (J))));
         case Options (J).Method is
            when A.MACD =>
               Output ("line");
               Output ("signal");
               Output ("histogram");
            when A.Bollinger =>
               Output ("middle");
               Output ("upper");
               Output ("lower");
               Output ("standard_deviation");
            when others => Output ("values");
         end case;
         Json.End_Object;
      end loop;
      Json.End_Array;
      Json.End_Object;
      Finish (Json);
   end Write;
begin
   Decode (To_String (Selection.Studies));
   if not Supported (Route, Selection.Key, Response) then
      return;
   end if;
   --  Only a complete snapshot is written, so a failure leaves no partial
   --  analysis behind.
   Write (case Route is
             when Analyze => A.Evaluate
               (Reader, Selection.Key, To_String (Selection.Start_At), To_String (Selection.End_At),
                Options (1 .. Last), To_String (Selection.Calculate_From)),
             when Minute_Analyze => A.Evaluate_Minutes
               (Reader, Selection.Key, To_String (Selection.Start_At), To_String (Selection.End_At),
                Options (1 .. Last), To_String (Selection.Calculate_From)));
end Serve_Analysis;