--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators is
   use type Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   procedure Require_Initialized (Stream : Stream_State) is
   begin
      if not Stream.Configured then
         raise Not_Initialized with "initialize the indicator first";
      end if;
   end Require_Initialized;

   function Next_Stream
     (Stream : Stream_State; Item : Bars.Bar) return Stream_State
   is
      Next : Stream_State := Stream;
      Name : constant String := Bars.Symbol (Item);
      Time : constant Timestamp := Bars.Timestamp (Item);
   begin
      Require_Initialized (Stream);
      if Stream.Name_Length = 0 then
         Next.Name_Length := Name'Length;
         Next.Name (1 .. Name'Length) := Name;
         Next.Source := Bars.Source (Item);
         Next.Feed := Bars.Feed (Item);
         Next.Adjustment := Bars.Adjustment (Item);
      elsif Name /= Stream.Name (1 .. Stream.Name_Length)
        or else Bars.Source (Item) /= Stream.Source
        or else Bars.Feed (Item) /= Stream.Feed
        or else Bars.Adjustment (Item) /= Stream.Adjustment
      then
         raise Invalid_Stream with "indicator stream identity changed";
      elsif Time <= Stream.Last_Time then
         raise Invalid_Stream with "indicator timestamps must strictly increase";
      end if;
      Next.Last_Time := Time;
      return Next;
   end Next_Stream;

   function Checked_Period (Period : Integer) return Period_Type is
   begin
      if Period not in Period_Type then
         raise Invalid_Parameter with "indicator period must be 1..4096";
      end if;
      return Period;
   end Checked_Period;

   function Is_Finite (X : Value) return Boolean is
     (X >= Value'First and then X <= Value'Last);

   function Finite (X : Value) return Value is
   begin
      if not Is_Finite (X) then
         raise Numerical_Error with "non-finite indicator calculation";
      end if;
      return X;
   end Finite;
end Market.Indicators;