--  SPDX-License-Identifier: Apache-2.0

package Market.Collection.Calendars is
   --  Decoder of version 1 session calendar files
   --  (`market_session_calendar.gpr`), shared by the sync command, the
   --  collection and research terminals and `market-backtest`. A calendar
   --  file is strict JSON: an object with exactly the members
   --  `schema_version` (the integer 1), `calendar_id`, `timezone`,
   --  `from_date`, `through_date` and `sessions`, an array of objects with
   --  exactly the members `date`, `label_utc` and `eligible_utc`. All of
   --  these members except `schema_version` and `sessions` are JSON
   --  strings. Duplicate and unknown members are rejected. The values must then satisfy
   --  `Market.Collection.Create_Calendar`. The format and how to choose the
   --  values are described in `docs/incremental-collection.md`. The
   --  timezone is recorded, not interpreted, and nothing is looked up
   --  outside the bytes.
   --
   --  Decoding uses the Sparrow 1.0.0 JSON reader (`sparrow_json`, pinned in
   --  `alire.toml`). The package keeps no state between calls.

   --  Raised for every rejected calendar: bytes that are empty, too large,
   --  not strict JSON or not in the format above; values that
   --  `Create_Calendar` rejects; more sessions than the limit; and, from
   --  `Read_Private`, a path or file that breaks the private file policy or
   --  cannot be read.
   Invalid_Calendar : exception;
   --  Largest calendar accepted, in bytes: 524,288 (512 KiB).
   Max_Bytes : constant := 512 * 1_024;

   --  A decoded calendar with the digest of the exact bytes it came from.
   type Snapshot is record
      --  The validated calendar; its `Exact_Byte_Digest` equals `SHA256`.
      Calendar : Session_Calendar;
      --  SHA-256 of the decoded bytes as 64 lowercase hexadecimal digits.
      --  Spaces in a default-initialized value.
      SHA256 : String (1 .. 64) := (others => ' ');
   end record;

   --  The digest describes exactly the bytes passed to the decoder.
   --  Decodes and validates one calendar. Equal bytes always give an equal
   --  result; any change to the bytes, including whitespace, changes the
   --  digest.
   --  @param Bytes Complete calendar file contents: 1 to `Max_Bytes` bytes
   --  of JSON.
   --  @param Session_Limit Most sessions accepted, at most
   --  `Market.Collection.Max_Sessions` (4,096).
   --  @return The calendar and the digest of Bytes.
   --  @exception Invalid_Calendar Bytes or Session_Limit is rejected.
   function Decode (Bytes : String; Session_Limit : Positive := Max_Sessions) return Snapshot;
   --  Trusted, absolute startup path with the same policy as token files.
   --  Reads and decodes a private calendar file with the default session
   --  limit. Path must be absolute; after its directory is resolved it must
   --  lie outside any Git worktree, the containing directory must be owned
   --  by the current user with mode 0700, and the file must be a regular
   --  file of at most `Max_Bytes` bytes, owned by that user, with one link
   --  and no group or other permissions. A symbolic link is refused, and a
   --  larger file is refused rather than truncated.
   --  @param Path Absolute path of the calendar file.
   --  @return As for `Decode` on the file's contents.
   --  @exception Invalid_Calendar The path, the file or its contents are
   --  rejected.
   function Read_Private (Path : String) return Snapshot;
end Market.Collection.Calendars;