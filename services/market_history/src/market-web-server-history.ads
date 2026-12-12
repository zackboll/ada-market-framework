--  SPDX-License-Identifier: Apache-2.0

private with Sparrow.Http.Requests;

package Market.Web.Server.History is
   function Program_Name return String;
   --  Dedicated process entry point. Both paths must be absolute, private,
   --  outside Git, and trusted/stable. Startup_Failure reports no details.
   procedure Run (Database_Path, Token_Path : String; Port : Listening_Port := Default_Port);
private
   subtype Token_Text is String (1 .. 64);
   function Read_Token (Path : String) return Token_Text;
   function Authorized (Req : Sparrow.Http.Requests.Request; Key : Token_Text) return Boolean;
   procedure Run_With_Operations
     (Database_Path : String; Key : Token_Text; Port : Listening_Port; Operations : Operation_Handler);
end Market.Web.Server.History;