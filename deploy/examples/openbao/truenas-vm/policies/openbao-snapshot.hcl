# SPDX-License-Identifier: Apache-2.0
#
# Policy of the snapshot job. It cannot restore a snapshot or read a record. A snapshot is
# encrypted, but with enough unseal shares it discloses everything, so protect the files.

path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}

path "auth/token/renew-self" {
  capabilities = ["update"]
}
