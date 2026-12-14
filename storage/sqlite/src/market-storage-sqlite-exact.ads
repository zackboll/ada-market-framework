--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Exact is
   --  Exact conversion between `Market.Bars` decimal values and the SQLite
   --  integer columns of schema version 1, which store prices and volumes
   --  as integer counts of 1e-8 units. Storing the coefficient, never a
   --  floating-point value, means a stored bar reads back exactly equal to
   --  the bar that was imported. A compile-time check in the body fails if
   --  the `Market.Bars` scale stops being eight decimal places.

   --  Largest stored coefficient, the limit of an 18-digit decimal type;
   --  equals `Schema.Max_Value`.
   Maximum : constant := 999_999_999_999_999_999;

   --  Converts a price to its stored coefficient.
   --  @param Value Price.
   --  @return Its exact coefficient on the 1e-8 grid.
   function Scaled (Value : Bars.Price) return Interfaces.Integer_64;

   --  Converts a volume to its stored coefficient.
   --  @param Value Volume.
   --  @return Its exact coefficient on the 1e-8 grid.
   function Scaled (Value : Bars.Volume) return Interfaces.Integer_64;

   --  Converts a stored coefficient back. Only the range is checked here;
   --  the bar is validated again when it is rebuilt with `Market.Bars`.
   --  @param Value Stored coefficient.
   --  @return The price.
   --  @exception Invalid_Database Value is outside +/- `Maximum` (message
   --    `price_out_of_range`).
   function Price (Value : Interfaces.Integer_64) return Bars.Price;

   --  Converts a stored coefficient back, like `Price`.
   --  @param Value Stored coefficient.
   --  @return The volume.
   --  @exception Invalid_Database Value is outside +/- `Maximum` (message
   --    `volume_out_of_range`).
   function Volume (Value : Interfaces.Integer_64) return Bars.Volume;
end Market.Storage.SQLite.Exact;