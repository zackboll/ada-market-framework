--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Protocol;

package Market.Data_Access.Client is
   --  One request and one response per connection to the service.

   --  The service cannot be reached, or the exchange failed, was
   --  interrupted or timed out.
   Unavailable : exception;
   --  Sends one request and returns the response. Connecting may take 1
   --  second, sending 2 seconds, and receiving the whole response 130
   --  seconds, enough for a collection. The socket is always closed.
   --  @param Item Request to send.
   --  @param Path Unix socket of the service.
   --  @return The response JSON, 1 to `Max_Response` bytes, not yet
   --  validated.
   --  @exception Invalid_Message The encoded request exceeds `Max_Request`
   --  bytes, or the response frame is empty, too long or followed by more
   --  bytes.
   --  @exception Unavailable Any other failure.
   function Exchange (Item : Protocol.Request; Path : String := Default_Socket) return String;
   --  Tells whether a response reports success. Only the envelope is
   --  checked: a JSON object without duplicate member names, `v` equal to
   --  1, and a Boolean `ok`.
   --  @param Reply Response from `Exchange`.
   --  @return The value of `ok`.
   --  @exception Invalid_Message Reply is not such an object.
   function Succeeded (Reply : String) return Boolean;
end Market.Data_Access.Client;