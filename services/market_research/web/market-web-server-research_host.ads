--  SPDX-License-Identifier: Apache-2.0

with Research_Jobs;
with Sparrow.Json.Builders;

private generic
   --  Validated settings of one run.
   type Settings (<>) is private;
   --  Published result of one run.
   type Result (<>) is limited private;
   --  Owner of a result, or null.
   type Result_Access is access Result;
   --  `schema_version` of every document of this mode.
   Version : Positive;
   --  Content identity of a result, 64 hexadecimal digits.
   with function Identity (Item : Result) return String;
   --  Frees a result; accepts null.
   with procedure Free (Item : in out Result_Access);
   --  Runs once on the research task, reporting each phase.
   with function Execute
     (Item : Settings; Progress : not null access procedure (Current : Research_Jobs.Phase))
      return Result_Access;
   --  Decodes a browser selection within the approved scope.
   with function Select_Scope (JSON : String) return Settings;
   --  Writes the configuration document for the given instance identifier.
   with procedure Write_Configuration (Json : in out Sparrow.Json.Builders.Builder; Instance : String);
   --  Writes the answer to an applied selection.
   with procedure Write_Applied (Json : in out Sparrow.Json.Builders.Builder; Item : Settings);
   --  Serves one result page. It must pass the requested run identifier to
   --  Check, which raises unless that run is the completed one, before it
   --  reads Data.
   with procedure Serve_Result
     (Route : Research_Route; Query : String; Data : Result_Access;
      Check : not null access procedure (ID : String); Reply : in out Sparrow.Http.Responses.Response);
   --  Adds whole-millisecond members to the elapsed times of a completed
   --  run, for work that the common phases do not have. None by default.
   with procedure Write_Times (Json : in out Sparrow.Json.Builders.Builder; Item : Result) is null;
package Market.Web.Server.Research_Host is
   --  Coordination that the daily and minute research modes share: bearer
   --  authorization, instance and revision fencing, admission, status,
   --  acknowledgement, the single research task and orderly shutdown.
   --  Handlers run on the reactor and never block. Instantiate at library
   --  level and call `Run` once, on the main task.

   --  Reads the token, draws the instance identifier, opens the database
   --  read-only once and serves until SIGINT or SIGTERM. An accepted run
   --  finishes before the call returns.
   --  @param Token_Path Bearer token file.
   --  @param Database Absolute path of the SQLite database.
   --  @param Port Listening port on 127.0.0.1.
   --  @param Minute Register the routes that only minute mode has.
   --  @exception Startup_Failure The token, database or listener failed;
   --    other exceptions propagate to the composition.
   procedure Run (Token_Path, Database : String; Port : Listening_Port; Minute : Boolean);

private
   --  Handles one research request.
   --  @param Route Requested route.
   --  @param Req Request that passed the common checks.
   --  @param Reply Response to fill.
   procedure Handle
     (Route : Research_Route; Req : Sparrow.Http.Requests.Request;
      Reply : in out Sparrow.Http.Responses.Response);

   --  `Handle` as a handler. A generic body may not take this access value.
   Handler : constant Research_Handler := Handle'Access;
end Market.Web.Server.Research_Host;
