--  SPDX-License-Identifier: Apache-2.0

with Ada.Environment_Variables;
with Ada.Strings.Fixed;

package body Alpaca.HTTPS_Credentials is
   package Env renames Ada.Environment_Variables;

   function Unreserved (Ch : Character) return Boolean is
     (Ch in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~');

   function Valid (Value : String) return Boolean is
     (Value'Length in 1 .. Max_Length and then (for all Ch of Value => Unreserved (Ch)));

   procedure Check_Key_Logging is
   begin
      Require (not Env.Exists ("SSLKEYLOGFILE"), "unset SSLKEYLOGFILE before collecting");
   end Check_Key_Logging;

   procedure Bind_Values (Credentials : in out Snapshot; Key, Secret : String) is
   begin
      Require (Credentials.Key_Length = 0 and then Valid (Key) and then Valid (Secret),
               "invalid credential snapshot");
      Credentials.Key (1 .. Key'Length) := Key;
      Credentials.Secret (1 .. Secret'Length) := Secret;
      Credentials.Key_Length := Key'Length;
      Credentials.Secret_Length := Secret'Length;
   end Bind_Values;

   procedure Load (Credentials : in out Snapshot) is
   begin
      Check_Key_Logging;
      if Credentials.Key_Length = 0 then
         declare
            Key : constant String := Env.Value ("APCA_API_KEY_ID", "");
            Secret : constant String := Env.Value ("APCA_API_SECRET_KEY", "");
         begin
            Require (Valid (Key) and then Valid (Secret),
                     "configure valid APCA_API_KEY_ID and APCA_API_SECRET_KEY environment variables");
            Bind_Values (Credentials, Key, Secret);
         end;
      end if;
   end Load;

   function Contains (Credentials : Snapshot; Text : String) return Boolean is
     (Credentials.Key_Length /= 0 and then
        (Ada.Strings.Fixed.Index (Text, Credentials.Key (1 .. Credentials.Key_Length)) /= 0 or else
         Ada.Strings.Fixed.Index (Text, Credentials.Secret (1 .. Credentials.Secret_Length)) /= 0));

   function Hex (Ch : Character) return Integer is
     (case Ch is
         when '0' .. '9' => Character'Pos (Ch) - Character'Pos ('0'),
         when 'A' .. 'F' => Character'Pos (Ch) - Character'Pos ('A') + 10,
         when 'a' .. 'f' => Character'Pos (Ch) - Character'Pos ('a') + 10,
         when others => -1);

   function Safe_Query (Credentials : Snapshot; Query : String) return Boolean is
      First_Escape : constant Natural := Ada.Strings.Fixed.Index (Query, "%");
   begin
      if Contains (Credentials, Query) or else
        (for some Ch of Query => Ch <= ' ' or else Ch >= ASCII.DEL or else Ch = '#')
      then
         return False;
      end if;
      if First_Escape = 0 then
         return True;
      end if;
      --  The request encoder never escapes unreserved bytes, but direct callers
      --  can supply an encoded query. Look for credentials after one decode too.
      declare
         Decoded : String (1 .. Query'Length);
         Position : Integer := Query'First;
         Last : Natural := 0;
      begin
         while Position <= Query'Last loop
            Last := Last + 1;
            if Query (Position) = '%' then
               if Query'Last - Position < 2 then
                  return False;
               end if;
               declare
                  High : constant Integer := Hex (Query (Position + 1));
                  Low : constant Integer := Hex (Query (Position + 2));
               begin
                  if High < 0 or else Low < 0 then
                     return False;
                  end if;
                  Decoded (Last) := Character'Val (High * 16 + Low);
               end;
               Position := Position + 3;
            else
               Decoded (Last) := Query (Position);
               Position := Position + 1;
            end if;
         end loop;
         return not Contains (Credentials, Decoded (1 .. Last));
      end;
   end Safe_Query;

   function Key_Header (Credentials : Snapshot) return String is
     ("APCA-API-KEY-ID: " & Credentials.Key (1 .. Credentials.Key_Length));

   function Secret_Header (Credentials : Snapshot) return String is
     ("APCA-API-SECRET-KEY: " & Credentials.Secret (1 .. Credentials.Secret_Length));
end Alpaca.HTTPS_Credentials;