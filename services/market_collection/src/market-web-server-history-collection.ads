--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.History.Collection is
   --  The collection terminal composition of `market-collection-terminal`
   --  (`gpr/market_collection_terminal.gpr`, an application project): the
   --  history composition plus the `/api/v1/collection/` and
   --  `/api/v1/sync/` operation routes. Internal to that executable; not a
   --  supported library interface. See `docs/collection-terminal.md` and
   --  `docs/synchronization-terminal.md`.
   --
   --  Operation routes require a second bearer token, distinct from the
   --  history token. They run on the reactor and only exchange state with
   --  a `Market.Data_Access.Coordinator`; one separate task performs the
   --  admitted work (requests to the local market-data service and imports
   --  into the database). Requests are decoded strictly
   --  (`400 invalid_request`), and coordinator decisions map to `202`
   --  (admitted), `200` (duplicate or acknowledgement), `409` (conflict
   --  categories), `400 outside_calendar` and `503 stopping`.

   --  Dedicated process entry point. Call once, on the main task; returns
   --  after SIGINT or SIGTERM, after the work task has stopped.
   --  @param Database_Path SQLite database: read by the history routes and
   --    planning, written by imports.
   --  @param Token_Path History bearer token file.
   --  @param Collection_Token_Path Operation bearer token file; its token
   --    must differ from the history token.
   --  @param Socket_Path Absolute path, at most 107 bytes, of the local
   --    market-data service socket.
   --  @param Port Listening port on 127.0.0.1.
   --  @param Calendar_Path Private session calendar file for
   --    synchronization, or empty for none. An invalid calendar does not
   --    stop startup: synchronization planning is then unavailable and the
   --    status reports `calendar_error`.
   --  @param Batch_Seconds Time budget of one synchronization batch, 1 to
   --    3,600 seconds.
   --  @param Batch_Attempts Attempt budget of one batch, 10 to 640.
   --  @exception Startup_Failure A token, path or budget is rejected, the
   --    two tokens are equal, or the server cannot start.
   procedure Run (Database_Path, Token_Path, Collection_Token_Path, Socket_Path : String;
                  Port : Listening_Port := Default_Port; Calendar_Path : String := "";
                  Batch_Seconds : Positive := 3_600; Batch_Attempts : Positive := 640);
end Market.Web.Server.History.Collection;