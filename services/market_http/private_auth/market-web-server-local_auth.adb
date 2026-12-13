--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Interfaces; use type Interfaces.Unsigned_8;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with Sparrow.Http.Requests; use Sparrow.Http.Requests;
with Sparrow.Http.Requests.Market_Local;

package body Market.Web.Server.Local_Auth is
   function Is_Hex (Ch : Character) return Boolean is (Ch in '0' .. '9' | 'a' .. 'f' | 'A' .. 'F');

   function Read_Token (Path : String) return Token_Text is
   begin
      declare
         Resolved : constant String := Filesystem.Paths.Outside_Git_File (Path);
         Buffer : String (1 .. 65);
         Last : Natural;
      begin
         Filesystem.Privacy.Require_Private_Directory (Ada.Directories.Containing_Directory (Resolved));
         Filesystem.Privacy.Read_Private_File (Resolved, Buffer, Last);
         if (Last /= 64 and then (Last /= 65 or else Buffer (65) /= ASCII.LF))
           or else (for some Ch of Buffer (1 .. 64) => not Is_Hex (Ch))
         then
            raise Startup_Failure;
         end if;
         return Buffer (1 .. 64);
      end;
   exception
      when Filesystem.Unsafe_Path | Filesystem.Unavailable => raise Startup_Failure;
   end Read_Token;

   function Authorized (Req : Request; Key : Token_Text) return Boolean is
      use Sparrow.Http.Requests.Market_Local;
      Scheme : constant String := "Bearer ";
      Value : constant String := Header (Req, "Authorization");
      First : constant Positive := Value'First + Scheme'Length;
      Difference : Interfaces.Unsigned_8 := 0 with Volatile;
   begin
      if Header_Count (Req, "Authorization") /= 1 or else Value'Length /= Scheme'Length + Key'Length
        or else Value (Value'First .. First - 1) /= Scheme
        or else (for some Ch of Value (First .. Value'Last) => not Is_Hex (Ch))
      then
         return False;
      end if;
      --  Always compare all 64 bytes of well-formed credentials. This is
      --  not a claim about end-to-end timing of the HTTP stack or machine.
      for I in Key'Range loop
         Difference := Difference or
           (Character'Pos (Value (First + I - 1)) xor Character'Pos (Key (I)));
      end loop;
      return Difference = 0;
   end Authorized;

end Market.Web.Server.Local_Auth;
