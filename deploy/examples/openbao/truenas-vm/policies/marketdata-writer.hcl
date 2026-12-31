# SPDX-License-Identifier: Apache-2.0
#
# Example policy for the identity that writes new versions of one synthetic pair. It cannot
# read any version back, and it is not the identity that provisions the collector
# (../../policies/marketdata-provisioner.hcl). Without read access the writer passes the
# current version number as `cas`, and the reply gives the new one.

path "kv-synthetic/data/marketdata/alpaca/synthetic-paper" {
  capabilities = ["create", "update"]
}
