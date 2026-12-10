--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Alpaca.Times;

package Alpaca.Requests is
   type Request is private;
   function Parse (Text : String) return Request;
   function Load (Path : String) return Request;

   type Limits is record
      Pages, Bars, Response_Bytes, Attempts, Timeout_Seconds, Run_Seconds : Positive;
      Interval_MS : Natural;
   end record;
   Max_Request_Bytes : constant := 16_384;
   Max_Symbols : constant := 100;
   Max_Symbol_Length : constant := 32;
   Max_Pages : constant := 20;
   Max_Page_Bytes : constant := 1_048_576;
   function Bounds (Config : Request) return Limits;
   function Symbols (Config : Request) return Strings.Vector;
   function Start_At (Config : Request) return Times.Timestamp;
   function End_At (Config : Request) return Times.Timestamp;
   function Mapping_Date (Config : Request) return String;
   function Page_Limit (Config : Request) return Positive;
   function Provenance (Config : Request) return String;
   function Query (Config : Request; Token : String) return String;

private
   use Ada.Strings.Unbounded;
   type Request is record
      Selected : Strings.Vector;
      First, Last : Times.Timestamp;
      Mapping : String (1 .. 10);
      Caps : Limits;
      Limit : Positive;
      Original, Parameters : Unbounded_String;
   end record;
end Alpaca.Requests;