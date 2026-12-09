--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Ada.Strings.Unbounded;
with Alpaca.Pages;
with Alpaca.Requests;

package Alpaca.Datasets is
   type Run (Before_Write : access procedure (Path : String)) is
     limited new Ada.Finalization.Limited_Controlled with private;
   procedure Start (Writer : in out Run; Output_Dir : String);
   procedure Page (Writer : in out Run; Content : String);
   function Page_Path (N : Positive) return String;
   procedure Finish
     (Writer : in out Run; Config : Requests.Request; Rows : Pages.Symbol_Bars.Map;
      Total : Positive; Started, Retrieved : String; Currency_Reported : Boolean;
      Missing : out Strings.Vector);
   function Final_Path (Writer : Run) return String;
   procedure Publish (Writer : in out Run);

private
   use Ada.Strings.Unbounded;
   type Run (Before_Write : access procedure (Path : String)) is
     limited new Ada.Finalization.Limited_Controlled with record
      Temporary, Final_Name : Unbounded_String;
      Hashes : Strings.Vector;
   end record;
   overriding procedure Finalize (Writer : in out Run);
end Alpaca.Datasets;