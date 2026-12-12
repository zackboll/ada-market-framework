--  SPDX-License-Identifier: Apache-2.0

package body Market.Web.Terminal_Assets is
   function Embedded_Profile return Profile is (Disabled);
   function Content (Item : Asset) return String is (raise Program_Error);
end Market.Web.Terminal_Assets;