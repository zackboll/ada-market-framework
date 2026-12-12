--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;

package Replay_Test_Data is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package S renames Market.Storage;

   function Keys (Count : Positive) return R.Series_List;
   function Schedule (Count : Natural) return C.Session_Calendar;
   function Settings (Calendar : C.Session_Calendar) return R.Scope;
   function Bar (Key : S.Series; Label : C.Timestamp; Index : Positive) return B.Bar;
   procedure Generate
     (Target : in out R.Snapshot; Request : R.Scope; Calendar : C.Session_Calendar;
      Targets : R.Series_List; Limits : R.Bounds := (others => <>));
end Replay_Test_Data;