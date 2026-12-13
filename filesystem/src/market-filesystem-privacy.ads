--  SPDX-License-Identifier: Apache-2.0

package Market.Filesystem.Privacy is
   --  Operations below do not resolve paths or apply Git policy; use Paths
   --  first when needed. Keep containing directories trusted and stable.
   --
   --  Owner-only files and directories, and renaming without replacement.
   --  A private directory is owned by the effective user and has mode
   --  exactly 0700; a private file is a regular file owned by the effective
   --  user, with one link and no group or other permissions. Final symbolic
   --  links are never followed. Every operation raises `Unsafe_Path`
   --  (`invalid_path`) for a path that is empty, longer than 4,095 bytes or
   --  contains NUL.

   --  Checks that Path is a private directory.
   --  @param Path Directory to check.
   --  @exception Unsafe_Path It is missing, not a directory or not private
   --  (`directory_not_private`).
   --  @exception Unavailable Its attributes cannot be read.
   procedure Require_Private_Directory (Path : String);

   --  Result of `Inspect_File`.
   type File_Status is (
      --  Nothing exists at the path.
      Missing,
      --  A private file.
      Owner_Only_Regular,
      --  Anything else.
      Unsafe);
   --  Final symlinks (including dangling), extra hard links, other owners
   --  and group/other access all count as Unsafe. I/O failures raise Unavailable.
   --  @param Path Entry to classify.
   --  @return Its status.
   --  @exception Unavailable Its attributes cannot be read.
   function Inspect_File (Path : String) return File_Status;

   --  Snapshot up to Buffer'Length bytes; Last is the number read. Refuse
   --  oversized files rather than truncate. Check policy on the opened fd.
   --  The caller must resolve the path and check the containing directory.
   --  The file is classified by `Inspect_File`, opened without following a
   --  symbolic link, and checked again on the descriptor before reading.
   --  @param Path Private file to read.
   --  @param Buffer Receives the contents; the rest is filled with NUL.
   --  @param Last Number of bytes read.
   --  @exception Unsafe_Path The file is missing or not private
   --  (`file_not_private`), or it is not private on the descriptor or
   --  larger than Buffer (`invalid_private_file`).
   --  @exception Unavailable The file cannot be opened or read.
   procedure Read_Private_File (Path : String; Buffer : out String; Last : out Natural);

   --  Creates an empty private file and closes it. If setting the mode or
   --  closing fails, the new file is removed (best effort).
   --  True: created exactly 0600 and closed. False: already exists (untouched).
   --  @param Path File to create; a symbolic link there counts as
   --  existing.
   --  @return Whether the file was created.
   --  @exception Unavailable The file cannot be created.
   function Reserve_Private_File (Path : String) return Boolean;

   --  Creates one directory with mode exactly 0700, whatever the umask.
   --  @param Path Directory to create; its parent must exist.
   --  @exception Destination_Exists Something already exists at Path.
   --  @exception Unavailable The directory cannot be created.
   procedure Create_Private_Directory (Path : String);
   --  Template must end in XXXXXX. New directories have mode 0700.
   --  Creates a directory with a unique name, as `mkdtemp` does.
   --  @param Template Path whose last six characters are `XXXXXX`.
   --  @return Template with those characters replaced.
   --  @exception Unsafe_Path Template does not end in `XXXXXX`
   --  (`invalid_temporary_template`).
   --  @exception Unavailable The directory cannot be created.
   function Create_Temporary_Directory (Template : String) return String;

   --  Atomic, within the filesystem. No check-then-rename fallback.
   --  It uses `renameat2` with `RENAME_NOREPLACE`, so an existing
   --  destination, even an empty directory, is never replaced.
   --  @param Source Existing entry.
   --  @param Destination New name on the same filesystem.
   --  @exception Destination_Exists Destination exists.
   --  @exception Unavailable The rename fails, including on a filesystem
   --  without `RENAME_NOREPLACE`.
   procedure Rename_No_Replace (Source, Destination : String);
end Market.Filesystem.Privacy;