--  SPDX-License-Identifier: Apache-2.0

package Market.Filesystem is
   --  Linux file policy (`market_filesystem.gpr`): directories resolved
   --  outside Git checkouts (`Paths`), owner-only files and directories, and
   --  publication without replacement (`Privacy`). It depends only on the
   --  core, the GNAT runtime and Linux/glibc, and is shared by the Alpaca
   --  collector and importer, SQLite storage, calendars, the research
   --  configuration, the market-data service and the private web
   --  authentication. `docs/filesystem.md` describes the policy and its
   --  limits. The checks are not race-proof: keep the directories involved
   --  trusted and stable. This is an internal component, not a supported
   --  library API.

   --  A path breaks the policy: it is empty, too long or contains NUL, is
   --  in or passes through a Git checkout, is not a directory where one is
   --  needed, or is not private. The message is a fixed category such as
   --  `git_checkout`, `invalid_path` or `directory_not_private`.
   Unsafe_Path : exception;
   --  A lookup or filesystem operation failed, or a needed directory is
   --  missing. The message is a fixed category such as
   --  `directory_missing` or `attributes_unavailable`.
   Unavailable : exception;
   --  The target of a creation or rename already exists.
   Destination_Exists : exception;
end Market.Filesystem;