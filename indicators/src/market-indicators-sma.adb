--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.SMA is
   procedure Initialize (Self : in out State; Period : Integer) is
   begin
      Rolling.Configure (Self.Closes, Checked_Period (Period));
      Self.Stream := Empty_Stream;
      Self.Result := (Ready => False);
   end Initialize;

   procedure Update (Self : in out State; Item : Bars.Bar) is
      Stream : constant Stream_State := Next_Stream (Self.Stream, Item);
      X : constant Price_Units := Units (Bars.Close_Price (Item));
      N : constant Period_Type := Rolling.Capacity (Self.Closes);
      Sum : constant Rolling.Window_Sum := Rolling.Sum_After_Push (Self.Closes, X);
   begin
      if Rolling.Count_After_Push (Self.Closes) = N then
         Self.Result :=
           (True, Stream.Last_Time, Finite (Value (Sum) / (Value (N) * Units_Per_Price)));
      end if;
      Rolling.Push (Self.Closes, X, Sum);
      Self.Stream := Stream;
   end Update;

   function Current (Self : State) return Sample is (Self.Result);
   function Is_Ready (Self : State) return Boolean is (Self.Result.Ready);

   procedure Reset (Self : in out State) is
   begin
      Require_Initialized (Self.Stream);
      Rolling.Clear (Self.Closes);
      Self.Stream := Empty_Stream;
      Self.Result := (Ready => False);
   end Reset;
end Market.Indicators.SMA;