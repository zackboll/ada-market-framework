--  SPDX-License-Identifier: Apache-2.0

package Market.Filesystem.Paths is
   --  Resolution of paths outside Git checkouts. A relative path is taken
   --  from the current directory. Every existing ancestor of both the
   --  supplied route and the resolved route, symbolic link targets
   --  included, is checked for a `.git` entry of any kind, and a literal
   --  `.git` component is rejected. Paths are at most 4,095 bytes, with
   --  components of at most 255 bytes and no NUL.

   --  Resolve a directory outside Git. Existing aliases are allowed, but
   --  both the supplied route and resolved ancestors are checked. If requested,
   --  validate the entire missing suffix before making owner-only directories.
   --  Callers must control the hierarchy and keep it stable during use.
   --
   --  `.` and `..` through existing directories keep their filesystem
   --  meaning. A missing suffix may contain only ordinary names; it is
   --  created outermost first, each directory with mode 0700. Creation is
   --  not transactional: a later failure can leave created parents.
   --  @param Path Directory, absolute or relative.
   --  @param Create Create missing directories instead of failing.
   --  @param Additional_Bytes Additional_Bytes reserves space for
   --  caller-supplied suffixes (including separators) in the resolved path,
   --  before any creation takes place.
   --  @return The absolute directory, with the symbolic links of its
   --  existing components resolved.
   --  @exception Unsafe_Path A checked route passes through a Git checkout,
   --  an existing component is not a directory, `.` or `..` follows a
   --  missing component, or the result with Additional_Bytes is too long.
   --  @exception Unavailable A directory is missing and Create is false, the
   --  current directory is unavailable, or a lookup or creation fails.
   --  @exception Destination_Exists A missing directory appeared while it
   --  was being created.
   function Outside_Git_Directory
     (Path : String; Create : Boolean := False; Additional_Bytes : Natural := 0) return String;

   --  Resolve the existing directory, not the file's final component.
   --  The directory is resolved as by `Outside_Git_Directory`, without
   --  creating anything, and the final component is not inspected.
   --  @param Path File path, absolute or relative.
   --  @return The resolved directory, `/` and the file name.
   --  @exception Unsafe_Path The file name is empty, `.`, `..`, `.git` or
   --  longer than 255 bytes, or the directory fails the checks of
   --  `Outside_Git_Directory`.
   --  @exception Unavailable The directory is missing or cannot be
   --  inspected.
   function Outside_Git_File (Path : String) return String;
end Market.Filesystem.Paths;