--  SPDX-License-Identifier: Apache-2.0

private with Sparrow.Http.Requests;

package Market.Web.Server.History is
   --  The authenticated, read-only history composition of
   --  `market-history-server` and `market-history-terminal`
   --  (`gpr/market_history_server.gpr`, an application project): health,
   --  the `/api/v1/history/` routes over one SQLite database and, when
   --  embedded, the history terminal assets. Internal to those
   --  executables; not a supported library interface. The HTTP contract is
   --  described in `docs/historical-api.md`.
   --
   --  Every history route requires the bearer token (`401 unauthorized`
   --  with `WWW-Authenticate: Bearer` otherwise). The one Sparrow worker
   --  opens a read-only connection in its start hook and serves all
   --  history reads; the reactor never touches the database. Store and
   --  analysis failures map to fixed error codes (`database_busy`,
   --  `database_failure`, `history_limit`, `result_limit`,
   --  `unsupported_series`, `numerical_error`, `invalid_query`).
   --
   --  One-minute bars and their indicators are a separate disclosure with
   --  separate routes, disabled unless `Run` is told otherwise. While
   --  disabled, an authorized minute request is refused with `403
   --  minute_history_disabled` before its query is read. While enabled,
   --  successful symbol pages carry two headers:
   --  `Market-History-Capabilities: minute-bars-v1` and
   --  `Market-History-Analysis-Capabilities: minute-analysis-v1`.

   --  Program name for the readiness line and diagnostics.
   --  @return `market-history-terminal` or `market-history-server`,
   --    according to the embedded assets.
   function Program_Name return String;

   --  Dedicated process entry point. Both paths must be absolute, private,
   --  outside Git, and trusted/stable. Startup_Failure reports no details.
   --  Call once, on the main task; returns after SIGINT or SIGTERM.
   --  @param Database_Path SQLite database to serve, opened read-only.
   --  @param Token_Path Bearer token file (see
   --    `Market.Web.Server.Local_Auth.Read_Token`).
   --  @param Port Listening port on 127.0.0.1.
   --  @param Minute_History Whether token holders may also read stored
   --    `1Min` series through the minute routes.
   --  @exception Startup_Failure A path is not absolute, the token is
   --    rejected, or the server cannot start.
   procedure Run (Database_Path, Token_Path : String; Port : Listening_Port := Default_Port;
                  Minute_History : Boolean := False);
private
   --  A bearer token (`Market.Web.Server.Local_Auth.Token_Text`).
   subtype Token_Text is String (1 .. 64);

   --  Renames `Market.Web.Server.Local_Auth.Read_Token`.
   --  @param Path Token file.
   --  @return The token.
   --  @exception Startup_Failure The file or its content is rejected.
   function Read_Token (Path : String) return Token_Text;

   --  Renames `Market.Web.Server.Local_Auth.Authorized`.
   --  @param Req Parsed request.
   --  @param Key Expected token.
   --  @return True if the request carries exactly that bearer token.
   function Authorized (Req : Sparrow.Http.Requests.Request; Key : Token_Text) return Boolean;

   --  Runs the history composition with additional operation routes, for
   --  `History.Collection`. The history routes use Key; Operations checks
   --  its own token.
   --  @param Database_Path SQLite database to serve, opened read-only.
   --  @param Key History bearer token.
   --  @param Port Listening port on 127.0.0.1.
   --  @param Operations Collection and synchronization handler, or null.
   --  @param Minute_History Whether to serve the minute routes;
   --    `History.Collection` leaves this off.
   --  @exception Startup_Failure The path is not absolute, the composition
   --    is inconsistent with the embedded assets, or the server cannot
   --    start.
   procedure Run_With_Operations
     (Database_Path : String; Key : Token_Text; Port : Listening_Port; Operations : Operation_Handler;
      Minute_History : Boolean := False);
end Market.Web.Server.History;