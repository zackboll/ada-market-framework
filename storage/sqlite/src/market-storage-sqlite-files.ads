--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Files is
   function Prepare (Path : String; Create : Boolean; Created : out Boolean) return String;
end Market.Storage.SQLite.Files;