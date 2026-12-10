--  SPDX-License-Identifier: Apache-2.0

private package Alpaca.HTTPS_Credentials is
   type Snapshot is limited private;
   procedure Load (Credentials : in out Snapshot);
   procedure Bind_Values (Credentials : in out Snapshot; Key, Secret : String);
   procedure Check_Key_Logging;
   function Contains (Credentials : Snapshot; Text : String) return Boolean;
   function Safe_Query (Credentials : Snapshot; Query : String) return Boolean;
   function Key_Header (Credentials : Snapshot) return String;
   function Secret_Header (Credentials : Snapshot) return String;
private
   Max_Length : constant := 255;
   subtype Value_Length is Natural range 0 .. Max_Length;
   type Snapshot is limited record
      Key, Secret : String (1 .. Max_Length) := (others => ASCII.NUL);
      Key_Length, Secret_Length : Value_Length := 0;
   end record;
end Alpaca.HTTPS_Credentials;