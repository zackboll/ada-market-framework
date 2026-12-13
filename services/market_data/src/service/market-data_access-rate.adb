--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Interfaces.C;
with Market.Data_Access.Files;
with Market.Data_Access.Native;
with Market.Filesystem.Privacy;

package body Market.Data_Access.Rate is
   use type Interfaces.C.int;
   use type Interfaces.Integer_64;
   use type Market.Filesystem.Privacy.File_Status;
   package Privacy renames Market.Filesystem.Privacy;
   Window : constant Tick := 60_001;
   Name : constant String := "/attempts.v1";
   type Stamps is array (Positive range 1 .. 10) of Tick;
   type Ledger is record
      Times : Stamps := (others => 0);
      Count : Natural := 0;
   end record;

   function Boot return String is
      File : Ada.Text_IO.File_Type;
      Text : String (1 .. 37);
      Last : Natural;
   begin
      --  procfs reports a size of zero even for this nonempty file.
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, "/proc/sys/kernel/random/boot_id");
      Ada.Text_IO.Get_Line (File, Text, Last);
      Ada.Text_IO.Close (File);
      if Last /= 36 or else (for some Ch of Text (1 .. 36) => Ch not in '0' .. '9' | 'a' .. 'f' | '-') then
         raise Invalid_Message;
      end if;
      return Text (1 .. 36);
   end Boot;

   function Now return Tick is
      Value : constant Tick := Native.Monotonic_MS;
   begin
      if Value < 0 then
         raise Invalid_Message;
      end if;
      return Value;
   end Now;

   function Load (State : String; Prune : Boolean) return Ledger is
      Seen : constant Tick := Now;
      Result : Ledger;
      Path : constant String := State & Name;
   begin
      case Privacy.Inspect_File (Path) is
         when Privacy.Missing => return Result;
         when Privacy.Unsafe => raise Invalid_Message;
         when Privacy.Owner_Only_Regular => null;
      end case;
      declare
         --  Procfs boot_id is read separately; the on-disk ledger has fixed
         --  hexadecimal boot identity and one positive decimal tick per line.
         Text : constant String := Files.Read (Path, 256);
         First : Positive := 38;
         Total : Natural := 0;
      begin
         if Text'Length < 37 or else Text (37) /= ASCII.LF or else
           (for some Ch of Text (1 .. 36) => Ch not in '0' .. '9' | 'a' .. 'f' | '-')
         then
            raise Invalid_Message;
         end if;
         if Text (1 .. 36) /= Boot then
            if Seen < Window then
               raise Limited_Rate;
            end if;
            return Result;
         end if;
         for I in 38 .. Text'Last loop
            if Text (I) = ASCII.LF then
               Total := Total + 1;
               if Total > 10 or else I = First or else
                 (for some Ch of Text (First .. I - 1) => Ch not in '0' .. '9')
               then
                  raise Invalid_Message;
               end if;
               declare
                  Stamp : constant Tick := Tick'Value (Text (First .. I - 1));
               begin
                  --  A worker stamps a reservation at most 120_001 ms ahead
                  --  (Hard_End, with Collection_Seconds <= 120). A stamp
                  --  further ahead cannot come from this boot, and it would
                  --  hold a slot long after any real attempt, so the ledger
                  --  is rejected as malformed.
                  if Stamp > Seen + 121_000 then
                     raise Invalid_Message;
                  end if;
                  if not Prune or else Stamp > Seen - Window then
                     Result.Count := Result.Count + 1;
                     Result.Times (Result.Count) := Stamp;
                  end if;
               end;
               First := I + 1;
            end if;
         end loop;
         if First /= Text'Last + 1 then
            raise Invalid_Message;
         end if;
      end;
      return Result;
   end Load;

   procedure Save (State : String; Value : Ledger) is
      package C renames Interfaces.C;
      Text : Unbounded_String := To_Unbounded_String (Boot & ASCII.LF);
      Path : constant String := State & Name;
      Temp : constant String := Path & ".new";
   begin
      for I in 1 .. Value.Count loop
         declare
            Stamp : constant String := Value.Times (I)'Image;
         begin
            Append (Text, Stamp (2 .. Stamp'Last) & ASCII.LF);
         end;
      end loop;
      if Privacy.Inspect_File (Temp) = Privacy.Unsafe then
         raise Invalid_Message;
      end if;
      Files.Write (Temp, To_String (Text));
      if Native.Commit_Ledger (C.To_C (Temp), C.To_C (Path), C.To_C (State)) /= 1 then
         raise Invalid_Message;
      end if;
   end Save;

   function Available (State : String; Limit : Positive) return Boolean is
     (Load (State, True).Count < Limit);

   procedure Reserve (State : String; Limit : Positive; Until_Tick : Tick) is
      Value : Ledger := Load (State, True);
   begin
      if Value.Count >= Limit then
         raise Limited_Rate;
      end if;
      Value.Count := Value.Count + 1;
      Value.Times (Value.Count) := Until_Tick;
      Save (State, Value);
   end Reserve;

   procedure Finish (State : String) is
      Value : Ledger := Load (State, False);
   begin
      Value.Times (Value.Count) := Now;
      Save (State, Value);
   end Finish;
end Market.Data_Access.Rate;