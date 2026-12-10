--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Protocol;

package Market.Data_Access.Client is
   Unavailable : exception;
   function Exchange (Item : Protocol.Request; Path : String := Default_Socket) return String;
   function Succeeded (Reply : String) return Boolean;
end Market.Data_Access.Client;