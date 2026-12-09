--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Ada.Strings.Unbounded;
with Alpaca.Pages;
with Alpaca.Requests;

package Alpaca.Datasets is
   --  v1 UTF-8 file bytes, including the trailing LF. See docs/storage.md.
   Max_Manifest_Bytes : constant := 48 * 1024;
   --  Reserve room for three symbol lists, per-symbol summaries, and all
   --  hashes plus the fixed envelope, even when the original request is full.
   pragma Compile_Time_Error
     (Requests.Max_Request_Bytes + Requests.Max_Symbols *
        (3 * (Requests.Max_Symbol_Length + 3) + Requests.Max_Symbol_Length + 112) +
        (Requests.Max_Pages + 1) * 96 + 1024 >
        Max_Manifest_Bytes,
      "v1 manifest byte budget exceeds the collector/importer limit");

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