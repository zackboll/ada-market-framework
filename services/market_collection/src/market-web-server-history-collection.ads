--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.History.Collection is
   procedure Run (Database_Path, Token_Path, Collection_Token_Path, Socket_Path : String;
                  Port : Listening_Port := Default_Port; Calendar_Path : String := "";
                  Batch_Seconds : Positive := 3_600; Batch_Attempts : Positive := 640);
end Market.Web.Server.History.Collection;