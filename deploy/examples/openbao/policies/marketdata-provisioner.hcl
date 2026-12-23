# SPDX-License-Identifier: Apache-2.0
#
# Example policy for the identity that provisions one synthetic provider pair.
# The mount, provider and environment names are invented. See ../README.md.
#
# The path is exact: no "*" or "+". KV v2 serves values under data/, so this
# grants nothing under metadata/, delete/, undelete/ or destroy/. Policies deny
# by default, so no other rule is needed. Issue the token without the built-in
# "default" policy, or its rules apply as well.
#
# "read" covers every readable version of this one record, not only the latest.

path "kv-synthetic/data/marketdata/alpaca/synthetic-paper" {
  capabilities = ["read"]
}
