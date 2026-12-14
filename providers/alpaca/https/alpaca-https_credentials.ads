--  SPDX-License-Identifier: Apache-2.0

private package Alpaca.HTTPS_Credentials is
   --  The credential snapshot of one `Alpaca.HTTPS.Client` and the checks
   --  that keep credential text out of requests, URLs and reported hints.
   --  A snapshot is bound once, from the environment (`Load`) or from
   --  files read by `Alpaca.HTTPS.Load_Files` (`Bind_Values`), and never
   --  changes afterwards, so one client sends the same identity for a whole
   --  operation; credential rotation needs a new client.
   --
   --  All checks are exact, case-sensitive substring checks for the two
   --  values (after at most one percent-decoding in `Safe_Query`); they do
   --  not detect other encodings or partial values. The snapshot is limited,
   --  so it cannot be copied, but its buffers are not erased when it goes
   --  out of scope. Failures raise `Alpaca.Error` with fixed messages that
   --  never contain a credential.

   --  Key and secret of one client; empty until bound.
   type Snapshot is limited private;

   --  Binds the environment credentials (`APCA_API_KEY_ID` and
   --  `APCA_API_SECRET_KEY`) unless the snapshot is already bound. Checks
   --  `Check_Key_Logging` on every call, bound or not.
   --  @param Credentials Snapshot to bind.
   --  @exception Error `SSLKEYLOGFILE` is set, or a variable is missing or
   --    not 1 to 255 unreserved URI characters (`A-Z a-z 0-9 - . _ ~`).
   procedure Load (Credentials : in out Snapshot);

   --  Binds explicit values once.
   --  @param Credentials Snapshot to bind; must be empty.
   --  @param Key Key identifier.
   --  @param Secret Secret key.
   --  @exception Error The snapshot is already bound, or a value is not 1
   --    to 255 unreserved URI characters.
   procedure Bind_Values (Credentials : in out Snapshot; Key, Secret : String);

   --  Refuses to run with TLS key logging enabled: libcurl's TLS backend
   --  may write session secrets to the file `SSLKEYLOGFILE` names.
   --  @exception Error The variable `SSLKEYLOGFILE` exists, even if empty.
   procedure Check_Key_Logging;

   --  Searches Text for either credential, literally.
   --  @param Credentials Snapshot.
   --  @param Text Text to search.
   --  @return True if Text contains the key or the secret; always False
   --    for an empty snapshot.
   function Contains (Credentials : Snapshot; Text : String) return Boolean;

   --  Checks a query string before it is appended to the request URL.
   --  @param Credentials Bound snapshot.
   --  @param Query Encoded query string.
   --  @return False if Query contains a credential, a space, a control or
   --    non-ASCII byte or `#`, or a malformed percent escape, or if its
   --    percent-decoded form contains a credential. (The request encoder
   --    never escapes unreserved characters, but direct callers may pass
   --    any encoded query.)
   function Safe_Query (Credentials : Snapshot; Query : String) return Boolean;

   --  Builds the key header for libcurl.
   --  @param Credentials Bound snapshot.
   --  @return The header line `APCA-API-KEY-ID: <key>`.
   function Key_Header (Credentials : Snapshot) return String;

   --  Builds the secret header for libcurl.
   --  @param Credentials Bound snapshot.
   --  @return The header line `APCA-API-SECRET-KEY: <secret>`.
   function Secret_Header (Credentials : Snapshot) return String;
private
   --  Longest accepted value, in bytes.
   Max_Length : constant := 255;

   --  Length of a bound value; 0 means unbound.
   subtype Value_Length is Natural range 0 .. Max_Length;

   --  Fixed buffers, so binding never allocates.
   --  @field Key Key identifier, in `Key (1 .. Key_Length)`.
   --  @field Secret Secret key, in `Secret (1 .. Secret_Length)`.
   --  @field Key_Length Length of the key; 0 while unbound.
   --  @field Secret_Length Length of the secret.
   type Snapshot is limited record
      Key, Secret : String (1 .. Max_Length) := (others => ASCII.NUL);
      Key_Length, Secret_Length : Value_Length := 0;
   end record;
end Alpaca.HTTPS_Credentials;