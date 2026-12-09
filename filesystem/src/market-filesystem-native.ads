--  SPDX-License-Identifier: Apache-2.0

private package Market.Filesystem.Native is
   Max_Path : constant := 4095;
   Max_Name : constant := 255;
   procedure Validate (Path : String);

   type Kind is (Missing, Directory, Regular, Symbolic_Link, Other);
   type Mode is mod 2 ** 9;
   type Attributes is record
      Entry_Kind : Kind;
      Permissions : Mode;
      Owned, Single_Link : Boolean;
   end record;
   function Inspect (Path : String) return Attributes;
   function Canonical (Path : String) return String;
   procedure Make_Directory (Path : String);
   function Temporary_Directory (Template : String) return String;
   function Reserve (Path : String) return Boolean;
   procedure Rename (Source, Destination : String);
end Market.Filesystem.Native;