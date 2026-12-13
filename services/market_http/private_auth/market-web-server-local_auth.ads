--  SPDX-License-Identifier: Apache-2.0

private package Market.Web.Server.Local_Auth is
   subtype Token_Text is String (1 .. 64);

   --  Read exactly 64 hexadecimal digits, with an optional trailing LF, from
   --  a trusted owner-only file outside Git. Reject with Startup_Failure.
   function Read_Token (Path : String) return Token_Text;

   --  Match one exactly spelled bearer header against the composition's key.
   function Authorized (Req : Sparrow.Http.Requests.Request; Key : Token_Text) return Boolean;
end Market.Web.Server.Local_Auth;