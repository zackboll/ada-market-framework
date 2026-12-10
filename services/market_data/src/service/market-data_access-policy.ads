--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Data_Access.Protocol;

package Market.Data_Access.Policy is
   Default_Config : constant String := "/etc/marketdata/policy.json";
   type Limits is record
      Symbols : Positive range 1 .. Max_Symbols := Max_Symbols;
      Days : Positive range 1 .. 366 := 366;
      Bars : Positive range 1 .. Max_Bars := Max_Bars;
      Attempts : Positive range 1 .. 10 := 10;
      Per_Minute : Positive range 1 .. 10 := 10;
      Page_Bytes : Positive range 1 .. 1_048_576 := 1_048_576;
      Request_Seconds : Positive range 1 .. 10 := 10;
      Collection_Seconds : Positive range 1 .. 120 := 120;
      Archive_Bytes : Positive range 1 .. 512 * 2 ** 20 := 512 * 2 ** 20;
   end record;

   type Configuration is record
      Socket, State : Unbounded_String;
      Export_Enabled : Boolean := False;
      Caps : Limits;
   end record;

   function Load (Path : String) return Configuration;
   function Provider_Request (Item : Protocol.Request; Caps : Limits) return Alpaca.Requests.Request;
   function Collection_Reserve (Caps : Limits) return Natural;
   function Archives (Config : Configuration) return String is (To_String (Config.State) & "/archives");
   function Work (Config : Configuration) return String is (Archives (Config) & "/.work");
end Market.Data_Access.Policy;