--  SPDX-License-Identifier: Apache-2.0

package Market.Filesystem.Privacy is
   --  Operations below do not resolve paths or apply Git policy; use Paths
   --  first when needed. Keep containing directories trusted and stable.
   procedure Require_Private_Directory (Path : String);

   type File_Status is (Missing, Owner_Only_Regular, Unsafe);
   function Inspect_File (Path : String) return File_Status;
   --  Final symlinks (including dangling), extra hard links, other owners
   --  and group/other access all count as Unsafe. I/O failures raise Unavailable.

   --  Snapshot up to Buffer'Length bytes; Last is the number read. Refuse
   --  oversized files rather than truncate. Check policy on the opened fd.
   --  The caller must resolve the path and check the containing directory.
   procedure Read_Private_File (Path : String; Buffer : out String; Last : out Natural);

   function Reserve_Private_File (Path : String) return Boolean;
   --  True: created exactly 0600 and closed. False: already exists (untouched).

   procedure Create_Private_Directory (Path : String);
   function Create_Temporary_Directory (Template : String) return String;
   --  Template must end in XXXXXX. New directories have mode 0700.

   procedure Rename_No_Replace (Source, Destination : String);
   --  Atomic, within the filesystem. No check-then-rename fallback.
end Market.Filesystem.Privacy;