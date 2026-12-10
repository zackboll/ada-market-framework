--  SPDX-License-Identifier: Apache-2.0

package Market.Data_Access.Files is
   function Read (Path : String; Limit : Positive) return String;
   procedure Write (Path, Content : String);
end Market.Data_Access.Files;