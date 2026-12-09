--  SPDX-License-Identifier: Apache-2.0

package Market.Filesystem.Paths is
   --  Resolve a directory outside Git. Existing aliases are allowed, but
   --  both the supplied route and resolved ancestors are checked. If requested,
   --  validate the entire missing suffix before making owner-only directories.
   --  Callers must control the hierarchy and keep it stable during use.
   function Outside_Git_Directory
     (Path : String; Create : Boolean := False; Additional_Bytes : Natural := 0) return String;
   --  Additional_Bytes reserves space for caller-supplied suffixes (including
   --  separators) in the resolved path, before any creation takes place.

   --  Resolve the existing directory, not the file's final component.
   function Outside_Git_File (Path : String) return String;
end Market.Filesystem.Paths;