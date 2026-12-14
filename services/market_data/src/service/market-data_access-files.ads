--  SPDX-License-Identifier: Apache-2.0

--  Whole-file byte I/O for the `market-data-service` executable: its
--  configuration, attempt ledger, staged worker input and worker reply.
--  Internal to the service; not a supported library interface. These
--  calls apply no path or ownership policy: callers check paths with
--  `Market.Filesystem.Privacy` or use service-owned private directories.
package Market.Data_Access.Files is

   --  Reads a whole file as bytes, one character per byte. The file is
   --  opened by name, so links are followed.
   --  @param Path File to read.
   --  @param Limit Largest accepted size in bytes.
   --  @return The file content.
   --  @exception Invalid_Message The file is empty, larger than Limit, or
   --    did not read completely.
   function Read (Path : String; Limit : Positive) return String;

   --  Creates or truncates a file and writes Content as bytes. The write is
   --  not atomic or synced; the attempt ledger is made durable separately
   --  (see `Market.Data_Access.Native.Commit_Ledger`). New files get the
   --  owner-only mode left by the process umask set at startup.
   --  @param Path File to write.
   --  @param Content Bytes to write.
   procedure Write (Path, Content : String);
end Market.Data_Access.Files;