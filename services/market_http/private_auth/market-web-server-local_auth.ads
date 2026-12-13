--  SPDX-License-Identifier: Apache-2.0

private package Market.Web.Server.Local_Auth is
   --  Bearer-token checks of the private history, collection and research
   --  compositions (`gpr/market_web_private.gpr`). The token is a local
   --  access key kept in an owner-only file; it is not a provider credential.

   --  A token: 64 hexadecimal digits.
   subtype Token_Text is String (1 .. 64);

   --  Read exactly 64 hexadecimal digits, with an optional trailing LF, from
   --  a trusted owner-only file outside Git. Reject with Startup_Failure.
   --  The file must pass `Market.Filesystem.Paths.Outside_Git_File`, its
   --  directory must be private, and the file must be a private regular
   --  file (`Market.Filesystem.Privacy.Read_Private_File`).
   --  @param Path Token file.
   --  @return The token, as written.
   --  @exception Startup_Failure The path or file is unsafe or unreadable,
   --    or the content is not a token.
   function Read_Token (Path : String) return Token_Text;

   --  Match one exactly spelled bearer header against the composition's key.
   --  The request must have exactly one `Authorization` field, of the form
   --  `Bearer ` followed by 64 hexadecimal digits that equal Key byte for
   --  byte (letter case included). All 64 bytes are compared whatever the
   --  first difference; this is not a timing guarantee for the HTTP stack.
   --  @param Req Parsed request.
   --  @param Key Token of the composition.
   --  @return True if the request is authorized.
   function Authorized (Req : Sparrow.Http.Requests.Request; Key : Token_Text) return Boolean;
end Market.Web.Server.Local_Auth;