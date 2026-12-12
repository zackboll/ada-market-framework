--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.History.Collection is
   procedure Run (Database_Path, Token_Path, Collection_Token_Path, Socket_Path : String;
                  Port : Listening_Port := Default_Port);
end Market.Web.Server.History.Collection;