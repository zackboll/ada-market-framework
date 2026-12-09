--  SPDX-License-Identifier: Apache-2.0

with Interfaces.C;
with System;

package body Market.Filesystem.Native is
   package C renames Interfaces.C;
   use type C.int;

   function Inspect_C (Path, Data : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_inspect";
   function Canonical_C (Path, Resolved : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_canonical";
   function Mkdir_C (Path : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_mkdir";
   function Temporary_C (Template : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_temporary";
   function Reserve_C (Path : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_reserve";
   function Rename_C (Source, Destination : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_fs_rename";

   procedure Validate (Path : String) is
   begin
      if Path'Length not in 1 .. Max_Path or else (for some Ch of Path => Ch = ASCII.NUL) then
         raise Unsafe_Path with "invalid_path";
      end if;
   end Validate;

   function Inspect (Path : String) return Attributes is
      type Metadata is record
         Permissions, Owned, Single_Link : C.int;
      end record with Convention => C;
      Data : aliased Metadata := (others => 0);
   begin
      Validate (Path);
      declare
         Name : constant C.char_array := C.To_C (Path);
         Status : constant C.int := Inspect_C (Name'Address, Data'Address);
      begin
         case Status is
            when 0 .. 4 =>
               return (Kind'Val (Status), Mode (Data.Permissions),
                       Data.Owned /= 0, Data.Single_Link /= 0);
            when others => raise Unavailable with "attributes_unavailable";
         end case;
      end;
   end Inspect;

   function Canonical (Path : String) return String is
      Resolved : aliased C.char_array (0 .. Max_Path);
   begin
      Validate (Path);
      declare
         Name : constant C.char_array := C.To_C (Path);
      begin
         if Canonical_C (Name'Address, Resolved'Address) /= 0 then
            raise Unavailable with "resolution_failed";
         end if;
         return C.To_Ada (Resolved);
      end;
   end Canonical;

   procedure Check (Status : C.int) is
   begin
      case Status is
         when 0 => null;
         when 1 => raise Destination_Exists with "destination_exists";
         when others => raise Unavailable with "filesystem_operation_failed";
      end case;
   end Check;

   procedure Make_Directory (Path : String) is
   begin
      Validate (Path);
      declare
         Name : constant C.char_array := C.To_C (Path);
      begin
         Check (Mkdir_C (Name'Address));
      end;
   end Make_Directory;

   function Temporary_Directory (Template : String) return String is
   begin
      Validate (Template);
      declare
         Name : aliased C.char_array := C.To_C (Template);
      begin
         return Result : String (1 .. Template'Length) do
            Check (Temporary_C (Name'Address));
            for I in Result'Range loop
               Result (I) := C.To_Ada (Name (C.size_t (I - 1)));
            end loop;
         end return;
      end;
   end Temporary_Directory;

   function Reserve (Path : String) return Boolean is
   begin
      Validate (Path);
      declare
         Name : constant C.char_array := C.To_C (Path);
         Status : constant C.int := Reserve_C (Name'Address);
      begin
         if Status = 1 then
            return False;
         end if;
         Check (Status);
         return True;
      end;
   end Reserve;

   procedure Rename (Source, Destination : String) is
   begin
      Validate (Source);
      Validate (Destination);
      declare
         From : constant C.char_array := C.To_C (Source);
         Target : constant C.char_array := C.To_C (Destination);
      begin
         Check (Rename_C (From'Address, Target'Address));
      end;
   end Rename;
end Market.Filesystem.Native;