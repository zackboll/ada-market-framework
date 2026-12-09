--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Bounded;
with Market.Filesystem.Native;

package body Market.Filesystem.Paths is
   use Native;
   package Names is new Ada.Strings.Bounded.Generic_Bounded_Length (Max_Path);
   use Names;

   function Child (Parent, Name : String) return String is
     (Parent & (if Parent = "/" then "" else "/") & Name);

   function Parent (Path : String) return String is
     (Path (Path'First .. Integer'Max
        (Path'First, Ada.Strings.Fixed.Index (Path, "/", Going => Ada.Strings.Backward) - 1)));

   function Absolute (Path : String) return String is
   begin
      Validate (Path);
      if Path (Path'First) = '/' then
         return Path;
      end if;
      declare
         Full : constant String := Child (Ada.Directories.Current_Directory, Path);
      begin
         Validate (Full);
         return Full;
      end;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         raise Unavailable with "current_directory_unavailable";
   end Absolute;

   procedure Check_Component (Name : String) is
   begin
      if Name = ".git" then
         raise Unsafe_Path with "git_checkout";
      elsif Name'Length > Max_Name then
         raise Unsafe_Path with "invalid_path_component";
      end if;
   end Check_Component;

   procedure Check_Marker (Directory : String) is
   begin
      if Inspect (Child (Directory, ".git")).Entry_Kind /= Missing then
         raise Unsafe_Path with "git_checkout";
      end if;
   end Check_Marker;

   procedure Check_Resolved_Ancestors (Directory : String) is
      Ancestor : Bounded_String := To_Bounded_String (Directory);
   begin
      loop
         declare
            Path : constant String := To_String (Ancestor);
         begin
            Check_Component (Path (Ada.Strings.Fixed.Index (Path, "/", Going => Ada.Strings.Backward) + 1
                                    .. Path'Last));
            Check_Marker (Path);
            exit when Path = "/";
            Ancestor := To_Bounded_String (Parent (Path));
         end;
      end loop;
   end Check_Resolved_Ancestors;

   function Outside_Git_Directory
     (Path : String; Create : Boolean := False; Additional_Bytes : Natural := 0) return String
   is
      Input : constant String := Absolute (Path);
      Lexical, Resolved : Bounded_String := To_Bounded_String ("/");
      Existing : Bounded_String := Resolved;
      First : Integer := Input'First;
      Missing_Suffix : Boolean := False;
   begin
      Check_Marker ("/");
      while First <= Input'Last loop
         if Input (First) = '/' then
            First := First + 1;
         else
            declare
               Last : Integer := First;
            begin
               while Last < Input'Last and then Input (Last + 1) /= '/' loop
                  Last := Last + 1;
               end loop;
               declare
                  Name : constant String := Input (First .. Last);
                  Next_Path : constant String := Child (To_String (Resolved), Name);
               begin
                  Check_Component (Name);
                  if Missing_Suffix and then Name in "." | ".." then
                     raise Unsafe_Path with "traversal_after_missing_component";
                  end if;
                  if Name = ".." then
                     Lexical := To_Bounded_String (Parent (To_String (Lexical)));
                     Resolved := To_Bounded_String (Parent (To_String (Resolved)));
                  elsif Name /= "." then
                     Lexical := To_Bounded_String (Child (To_String (Lexical), Name));
                     Validate (Next_Path);
                     if Missing_Suffix then
                        Resolved := To_Bounded_String (Next_Path);
                     else
                        case Inspect (Next_Path).Entry_Kind is
                           when Missing =>
                              if not Create then
                                 raise Unavailable with "directory_missing";
                              end if;
                              Existing := Resolved;
                              Missing_Suffix := True;
                              Resolved := To_Bounded_String (Next_Path);
                           when Directory => Resolved := To_Bounded_String (Next_Path);
                           when Symbolic_Link =>
                              declare
                                 Target : constant String := Canonical (Next_Path);
                              begin
                                 if Inspect (Target).Entry_Kind /= Directory then
                                    raise Unsafe_Path with "not_a_directory";
                                 end if;
                                 Check_Resolved_Ancestors (Target);
                                 Resolved := To_Bounded_String (Target);
                              end;
                           when others => raise Unsafe_Path with "not_a_directory";
                        end case;
                     end if;
                  end if;

                  --  A link followed by '..' can put these walks on different
                  --  branches. Check lexical markers too, even for a missing
                  --  resolved suffix. Any ambiguous lookup fails closed.
                  if Lexical /= Resolved then
                     Check_Marker (To_String (Lexical));
                  end if;
                  if not Missing_Suffix then
                     Check_Marker (To_String (Resolved));
                  else
                     --  Bound also the marker path before creating anything.
                     Validate (Child (To_String (Resolved), ".git"));
                  end if;
               end;
               First := Last + 1;
            end;
         end if;
      end loop;
      declare
         Result : constant String := To_String (Resolved);
      begin
         if Additional_Bytes > Max_Path - Result'Length then
            raise Unsafe_Path with "path_suffix_too_long";
         end if;
         if Missing_Suffix then
            for I in Length (Existing) + 1 .. Result'Last loop
               if I = Result'Last or else Result (I + 1) = '/' then
                  Make_Directory (Result (1 .. I));
               end if;
            end loop;
         end if;
         return Result;
      end;
   exception
      when Ada.Strings.Length_Error => raise Unsafe_Path with "invalid_path";
   end Outside_Git_Directory;

   function Outside_Git_File (Path : String) return String is
      Full : constant String := Absolute (Path);
      Slash : constant Positive := Ada.Strings.Fixed.Index (Full, "/", Going => Ada.Strings.Backward);
      Name : constant String := Full (Slash + 1 .. Full'Last);
   begin
      Check_Component (Name);
      if Name in "" | "." | ".." then
         raise Unsafe_Path with "invalid_file_name";
      end if;
      declare
         Result : constant String := Child (Outside_Git_Directory (Parent (Full)), Name);
      begin
         Validate (Result);
         return Result;
      end;
   end Outside_Git_File;
end Market.Filesystem.Paths;