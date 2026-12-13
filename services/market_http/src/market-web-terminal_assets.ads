--  SPDX-License-Identifier: Apache-2.0

private package Market.Web.Terminal_Assets is
   type Asset is (HTML, CSS, JavaScript, Notices);
   Max_Asset : constant := 393_216;
   Max_Total : constant := 524_288;
   type Profile is (Disabled, Synthetic, Historical, Collection, Research);
   function Embedded_Profile return Profile;
   function Content (Item : Asset) return String;
end Market.Web.Terminal_Assets;