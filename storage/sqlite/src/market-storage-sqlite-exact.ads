--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Exact is
   Maximum : constant := 999_999_999_999_999_999;
   function Scaled (Value : Bars.Price) return Interfaces.Integer_64;
   function Scaled (Value : Bars.Volume) return Interfaces.Integer_64;
   function Price (Value : Interfaces.Integer_64) return Bars.Price;
   function Volume (Value : Interfaces.Integer_64) return Bars.Volume;
end Market.Storage.SQLite.Exact;