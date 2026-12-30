--  SPDX-License-Identifier: Apache-2.0

private with Sparrow.Http.Requests;
private with Sparrow.Http.Responses;
private with Sparrow.Http.Servers;

package Market.Web.Server is
   --  The loopback HTTP server, built on Sparrow HTTP. `Run` serves the
   --  synthetic demo and chart composition (`market-server`,
   --  `market-terminal`); the child packages `History`, `History.Collection`
   --  and `Research` compose the private history, collection and research
   --  terminals through the private part.
   --
   --  Every composition binds only 127.0.0.1 and serves a fixed allowlist of
   --  exact paths. Before a handler runs, each request must carry exactly one
   --  `Host` of `127.0.0.1:<port>` (the port may be omitted at 80), at most
   --  one matching `Origin` (required for POST), a target of at most 512
   --  bytes, no unexpected body or framing, the route's method, a query only
   --  on routes that take one, and `application/json` for POST bodies. Rejections and failures are JSON
   --  errors `{"error":{"code":...,"message":...}}`; an unexpected exception
   --  or an over-budget response becomes `500 internal_error`. Every response
   --  closes the connection and carries `nosniff`, `X-Frame-Options: DENY`,
   --  `Cache-Control: no-store` and a same-origin content security policy.
   --  Routes, limits and lifecycle are described in
   --  `docs/web-architecture.md`.

   --  TCP port of the listener.
   type Listening_Port is range 1 .. 65_535;

   --  Port used when none is given.
   Default_Port : constant Listening_Port := 8080;

   --  The server could not start: the listener could not be opened (for
   --  example, the port is in use) or the composition is inconsistent. In
   --  the private compositions, also an unsafe or invalid token or path.
   --  The exception carries no details.
   Startup_Failure : exception;

   --  Owns the one process-wide HTTP server and its termination handlers.
   --  Binds only 127.0.0.1; blocks until shutdown and releases the listener.
   --  Invoke once, on the main task, in the standalone server process.
   --  Serves `/api/v1/health`, the synthetic demo and chart-data routes,
   --  the bundled demo page and, when the terminal assets are embedded,
   --  `/charts`. Returns after SIGINT or SIGTERM.
   --  @param Port Listening port on 127.0.0.1.
   --  @exception Startup_Failure The listener could not be opened.
   procedure Run (Port : Listening_Port := Default_Port);

private

   --  History routes, dispatched to a `History_Handler`.
   --  @enum Symbols `GET /api/v1/history/symbols`.
   --  @enum Series `GET /api/v1/history/series`.
   --  @enum Observations `GET /api/v1/history/bars`.
   --  @enum Availability `GET /api/v1/history/availability`.
   --  @enum Analyze `GET /api/v1/history/analysis`.
   --  @enum Minute_Observations `GET /api/v1/history/minute-bars`.
   --  @enum Minute_Availability `GET /api/v1/history/minute-availability`.
   --  @enum Minute_Analyze `GET /api/v1/history/minute-analysis`.
   type History_Route is (Symbols, Series, Observations, Availability, Analyze,
                          Minute_Observations, Minute_Availability, Minute_Analyze);

   --  Handles one history request after the common checks. Runs on the
   --  server's single worker task, so blocking database reads do not stall
   --  the reactor. Successful bodies may be up to 256 KiB (4 KiB for
   --  availability and minute availability, 1 MiB for both analysis routes).
   --  The minute routes always exist with a history handler, which refuses
   --  them unless its composition enabled them.
   type History_Handler is access procedure
     (Route : History_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);

   --  Collection and synchronization routes, dispatched to an
   --  `Operation_Handler`. POST routes require a JSON body.
   --  @enum Status `GET /api/v1/collection/status`.
   --  @enum Job `GET /api/v1/collection/job`.
   --  @enum Submit `POST /api/v1/collection/jobs`.
   --  @enum Import_Data `POST /api/v1/collection/import`.
   --  @enum Acknowledge `POST /api/v1/collection/acknowledge`.
   --  @enum Check_Service `POST /api/v1/collection/check-service`.
   --  @enum Sync_Status `GET /api/v1/sync/status`.
   --  @enum Sync_Windows `GET /api/v1/sync/windows` (takes a query).
   --  @enum Sync_Plan `POST /api/v1/sync/plan`.
   --  @enum Sync_Execute `POST /api/v1/sync/execute`.
   --  @enum Sync_Stop `POST /api/v1/sync/stop`.
   --  @enum Sync_Retry `POST /api/v1/sync/retry-import`.
   --  @enum Sync_Ack `POST /api/v1/sync/acknowledge`.
   type Operation_Route is (Status, Job, Submit, Import_Data, Acknowledge, Check_Service,
                            Sync_Status, Sync_Windows, Sync_Plan, Sync_Execute, Sync_Stop, Sync_Retry, Sync_Ack);

   --  Handles one collection or synchronization request after the common
   --  checks. Runs on the reactor task, so it must not block; successful
   --  bodies are limited to 4 KiB.
   type Operation_Handler is access procedure
     (Route : Operation_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);

   --  Research routes, dispatched to a `Research_Handler`.
   --  @enum Configuration `GET /api/v1/research/configuration`.
   --  @enum Run_Status `GET /api/v1/research/status`.
   --  @enum Apply `POST /api/v1/research/apply`.
   --  @enum Runs `POST /api/v1/research/runs?idle=<revision>`: starts a run.
   --  @enum Acknowledge_Run `POST /api/v1/research/acknowledge`.
   --  @enum Result_Summary `GET /api/v1/research/result/summary`.
   --  @enum Result_Equity `GET /api/v1/research/result/equity`.
   --  @enum Result_Bars `GET /api/v1/research/result/bars`.
   --  @enum Result_Events `GET /api/v1/research/result/events`.
   --  @enum Result_Decisions `GET /api/v1/research/result/decisions`.
   --  @enum Result_Sessions `GET /api/v1/research/result/sessions`, only in
   --    the minute mode, like the comparison routes.
   --  @enum Result_Comparison `GET /api/v1/research/result/comparison`.
   --  @enum Result_Paired_Releases
   --    `GET /api/v1/research/result/comparison-releases`.
   --  @enum Result_Paired_Sessions
   --    `GET /api/v1/research/result/comparison-sessions`.
   type Research_Route is (Configuration, Run_Status, Apply, Runs, Acknowledge_Run,
                           Result_Summary, Result_Equity, Result_Bars, Result_Events, Result_Decisions, Result_Sessions,
                           Result_Comparison, Result_Paired_Releases, Result_Paired_Sessions);

   --  Handles one research request after the common checks. Runs on the
   --  reactor task, so it must not block; successful bodies may be up to
   --  64 KiB (128 KiB for equity, sessions, bars and paired observations).
   type Research_Handler is access procedure
     (Route : Research_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);

   --  Largest accepted POST body, in bytes. Compositions without POST
   --  routes accept no body.
   Max_Operation_Body : constant := 2_048;

   --  Program name in the readiness line of the history compositions.
   --  @return `market-history-terminal` when the historical terminal
   --    assets are embedded, otherwise `market-history-server`.
   function History_Program_Name return String;

   --  Runs a composition until SIGINT or SIGTERM, like `Run`. The
   --  handlers select the routes: health always; the demo routes only
   --  without History and Research; the history routes with History; the
   --  collection and synchronization routes with Operations (which also
   --  needs History and the collection assets); the research routes with
   --  Research (alone, with the research assets). The terminal asset
   --  routes are served only when the embedded asset profile matches the
   --  composition. Prints `<program>: ready` once listening.
   --  @param Port Listening port on 127.0.0.1.
   --  @param History History handler, or null.
   --  @param Hooks Start and stop hooks of the worker task, for example to
   --    open and close a per-worker database connection.
   --  @param Operations Collection and synchronization handler, or null.
   --  @param Research Research handler, or null.
   --  @param Minute Also register the research routes of the minute mode.
   --  @exception Startup_Failure The handlers and the embedded asset
   --    profile do not form a valid composition, or the listener could
   --    not be opened.
   procedure Run_Server
     (Port : Listening_Port; History : History_Handler;
      Hooks : Sparrow.Http.Servers.Worker_Hooks; Operations : Operation_Handler := null;
      Research : Research_Handler := null; Minute : Boolean := False);
end Market.Web.Server;