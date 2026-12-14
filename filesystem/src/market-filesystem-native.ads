--  SPDX-License-Identifier: Apache-2.0

private package Market.Filesystem.Native is
   --  Linux system calls behind `Market.Filesystem.Paths` and
   --  `Market.Filesystem.Privacy`, implemented in `filesystem_linux.c`.
   --  This package only reports and performs single operations; which paths
   --  are acceptable, private or allowed is decided by the callers.
   --
   --  `Inspect`, `Reserve` and `Rename` act on a final symbolic link itself;
   --  only `Canonical` resolves links. The operations are not atomic with
   --  each other, so a caller that inspects and then acts must tolerate a
   --  concurrent change in between: the creating operations fail with
   --  `Destination_Exists` rather than reuse or replace an existing entry.
   --  Failures raise the parent's exceptions with fixed messages and never
   --  include `errno` text or the path, which may itself be private.

   --  Longest accepted path in bytes: Linux `PATH_MAX` (4096) less the
   --  terminating NUL. A C static assertion keeps both bounds in step
   --  with the platform headers.
   Max_Path : constant := 4095;

   --  Longest path component in bytes (Linux `NAME_MAX`); checked by
   --  `Market.Filesystem.Paths`.
   Max_Name : constant := 255;

   --  Rejects a path that cannot be passed to C unchanged.
   --  @param Path Path to check.
   --  @exception Unsafe_Path Path is empty, longer than `Max_Path` or
   --    contains NUL (message `invalid_path`).
   procedure Validate (Path : String);

   --  What a path names, without following a final symbolic link.
   --  @enum Missing Nothing exists (only `ENOENT`; permission and
   --    not-a-directory errors are failures, so they cannot be mistaken
   --    for absence).
   --  @enum Directory A directory.
   --  @enum Regular A regular file.
   --  @enum Symbolic_Link A symbolic link.
   --  @enum Other A device, FIFO, socket or other file type.
   type Kind is (Missing, Directory, Regular, Symbolic_Link, Other);

   --  The nine permission bits (`st_mode & 0777`).
   type Mode is mod 2 ** 9;

   --  Result of `Inspect`; the other components are 0 or False when
   --  `Entry_Kind` is `Missing`.
   --  @field Entry_Kind What the path names.
   --  @field Permissions Permission bits.
   --  @field Owned The owner is the effective user.
   --  @field Single_Link The entry has exactly one hard link.
   type Attributes is record
      Entry_Kind : Kind;
      Permissions : Mode;
      Owned, Single_Link : Boolean;
   end record;

   --  Reads the attributes of a path with `lstat`.
   --  @param Path Path to inspect.
   --  @return Its attributes.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Unavailable The path cannot be inspected (message
   --    `attributes_unavailable`).
   function Inspect (Path : String) return Attributes;

   --  Resolves every symbolic link and `.` or `..` component with
   --  `realpath`.
   --  @param Path Existing path.
   --  @return The absolute canonical path.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Unavailable Resolution fails, for example because a
   --    component is missing (message `resolution_failed`).
   function Canonical (Path : String) return String;

   --  Creates one directory with mode 0700. If the mode cannot be set
   --  afterwards (the umask is left unchanged), the new directory is
   --  removed again.
   --  @param Path Directory to create; its parent must exist.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Destination_Exists Any entry, even a dangling symbolic
   --    link, already exists at Path.
   --  @exception Unavailable Any other failure.
   procedure Make_Directory (Path : String);

   --  Creates a new directory with `mkdtemp` and mode 0700, like
   --  `Make_Directory`.
   --  @param Template Path ending in `XXXXXX`, which `mkdtemp` replaces.
   --  @return The created path, as long as Template.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Destination_Exists Every name `mkdtemp` tried exists.
   --  @exception Unavailable The template is invalid or creation fails.
   function Temporary_Directory (Template : String) return String;

   --  Creates an empty file with mode 0600 (`O_CREAT | O_EXCL |
   --  O_NOFOLLOW`) and closes it. If the mode cannot be set or the close
   --  fails, the file just created is unlinked, best effort.
   --  @param Path File to create.
   --  @return False if an entry already exists at Path, True if created.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Unavailable Any other failure.
   function Reserve (Path : String) return Boolean;

   --  Renames without replacing (`renameat2` with `RENAME_NOREPLACE`), so
   --  publication can never overwrite an existing destination. Needs a
   --  filesystem and kernel that support the flag; otherwise the rename
   --  fails.
   --  @param Source Existing entry.
   --  @param Destination New name on the same filesystem.
   --  @exception Unsafe_Path See `Validate`.
   --  @exception Destination_Exists Destination exists.
   --  @exception Unavailable Any other failure.
   procedure Rename (Source, Destination : String);
end Market.Filesystem.Native;