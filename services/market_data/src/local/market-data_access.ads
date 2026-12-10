--  SPDX-License-Identifier: Apache-2.0

package Market.Data_Access is
   Default_Socket : constant String := "/run/marketdata/request.sock";
   Max_Request : constant := 2_048;
   Max_Response : constant := 1_048_576;
   Max_Symbols : constant := 10;
   Max_Bars : constant := 3_000;
   Invalid_Message : exception;
end Market.Data_Access;