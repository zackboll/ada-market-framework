--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Files is
   --  Path and file checks that run before SQLite opens a database. The
   --  database must be an owner-only regular file in a private directory
   --  outside any Git work tree, and must not be in WAL mode: no `-wal` or
   --  `-shm` file may exist, and the header must not announce WAL. A
   --  `-journal` file (rollback journal) is allowed only if it is private
   --  and the database exists; SQLite uses it to roll back an interrupted
   --  transaction.
   --
   --  The header is read in a forked child: under POSIX record locking,
   --  closing any descriptor of a file in this process would release the
   --  locks SQLite holds on it through another descriptor.

   --  Resolves and checks Path, creating an empty private file if allowed.
   --  When two processes create the same database at once, the one that
   --  loses the exclusive create checks the other's file as an existing
   --  database and never initializes or removes it.
   --  @param Path Database path.
   --  @param Create Whether a missing file may be created (initialization).
   --  @param Created Set to True only if this call created the file, which
   --    then still needs the schema.
   --  @return The resolved path to open.
   --  @exception Unsafe_Path The path, its directory, the file or a
   --    sidecar file fails the privacy rules, a `-wal` or `-shm` file
   --    exists, or (when creating) a journal exists without its database.
   --  @exception Database_Failure The file is missing and Create is False,
   --    or the path or header cannot be read.
   --  @exception Invalid_Database The header announces WAL mode.
   function Prepare (Path : String; Create : Boolean; Created : out Boolean) return String;
end Market.Storage.SQLite.Files;