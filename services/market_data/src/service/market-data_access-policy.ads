--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Data_Access.Protocol;

--  Administrator policy for the `market-data-service` executable: the
--  strict configuration file, the hard ceilings it may tighten, and the
--  translation of a client's collect request into a bounded Alpaca
--  request. Internal to the service; not a supported library interface.
--  The policy keys and defaults are described in `docs/data-access.md`.
package Market.Data_Access.Policy is

   --  Configuration path used when the service starts without `--config`.
   Default_Config : constant String := "/etc/marketdata/policy.json";

   --  Collection limits. Each default is also the hard ceiling; the
   --  configuration can only lower them.
   --  @field Symbols Most symbols in one collect request.
   --  @field Days Most inclusive UTC label days in one collect request.
   --  @field Bars Most bars in one collection, also used as the provider
   --    page size.
   --  @field Attempts Most HTTP attempts per collection, across pages and
   --    retries (at most 3 per page).
   --  @field Per_Minute Most HTTP attempts in any rolling minute, across
   --    all clients (see `Market.Data_Access.Rate`).
   --  @field Page_Bytes Largest accepted response page, in bytes.
   --  @field Request_Seconds Deadline of one HTTP attempt.
   --  @field Collection_Seconds Deadline of one job including retries;
   --    also the worker watchdog.
   --  @field Archive_Bytes Space budget for the private archives.
   type Limits is record
      Symbols : Positive range 1 .. Max_Symbols := Max_Symbols;
      Days : Positive range 1 .. 366 := 366;
      Bars : Positive range 1 .. Max_Bars := Max_Bars;
      Attempts : Positive range 1 .. 10 := 10;
      Per_Minute : Positive range 1 .. 10 := 10;
      Page_Bytes : Positive range 1 .. 1_048_576 := 1_048_576;
      Request_Seconds : Positive range 1 .. 10 := 10;
      Collection_Seconds : Positive range 1 .. 120 := 120;
      Archive_Bytes : Positive range 1 .. 512 * 2 ** 20 := 512 * 2 ** 20;
   end record;

   --  A loaded service configuration.
   --  @field Socket Absolute path of the request socket.
   --  @field State Absolute path of the private state directory (lock,
   --    attempt ledger and archives).
   --  @field Export_Enabled Whether clients may export archived runs.
   --  @field Caps Collection limits.
   type Configuration is record
      Socket, State : Unbounded_String;
      Export_Enabled : Boolean := False;
      Caps : Limits;
   end record;

   --  Loads the administrator configuration: a JSON object of at most
   --  4 KiB with `"v": 1` and optionally `socket`, `state`, `export` and
   --  the limit keys. Duplicate or unknown keys are rejected. Each limit
   --  must lie between 1 and its ceiling. `socket` (at most 107 bytes)
   --  and `state` (at most 1,024 bytes) must be absolute, printable ASCII
   --  paths without empty, `.` or `..` components or a trailing slash.
   --  Omitted keys keep `Market.Data_Access.Default_Socket`,
   --  `/var/lib/marketdata`, no export and the ceilings. The file's
   --  ownership is not checked here: the operator owns the configuration.
   --  A missing or unreadable file raises the `Ada.IO_Exceptions` error.
   --  @param Path Configuration file.
   --  @return The configuration.
   --  @exception Invalid_Message The file is empty, too large or not a
   --    valid configuration.
   function Load (Path : String) return Configuration;

   --  Builds the provider request for a decoded collect request. The
   --  dates must be `YYYY-MM-DD` calendar dates, with Last not before
   --  First and spanning at most `Caps.Days` inclusive days; there must be
   --  1 to `Caps.Symbols` valid symbols. The request is fixed to daily,
   --  SIP, raw, USD, ascending bars from First at 00:00:00Z through Last
   --  at 23:59:59Z, with `asof` as the symbol-mapping date, and carries
   --  the bounds derived from Caps. Nothing from the client other than
   --  the symbols and dates reaches the provider request.
   --  @param Item Decoded collect request.
   --  @param Caps Limits to apply.
   --  @return The validated provider request.
   --  @exception Invalid_Message The request is outside the policy or not
   --    valid.
   function Provider_Request (Item : Protocol.Request; Caps : Limits) return Alpaca.Requests.Request;

   --  Archive space reserved before a collection starts: the worst-case
   --  raw pages, normalized CSV, manifest and staging overhead for Caps.
   --  @param Caps Limits of the collection.
   --  @return Bytes to reserve.
   function Collection_Reserve (Caps : Limits) return Natural;

   --  Directory of the published collection runs.
   --  @param Config Loaded configuration.
   --  @return `<state>/archives`.
   function Archives (Config : Configuration) return String is (To_String (Config.State) & "/archives");

   --  Private staging directory for the one active worker. It is
   --  discarded at startup, after each job and on shutdown.
   --  @param Config Loaded configuration.
   --  @return `<state>/archives/.work`.
   function Work (Config : Configuration) return String is (Archives (Config) & "/.work");
end Market.Data_Access.Policy;