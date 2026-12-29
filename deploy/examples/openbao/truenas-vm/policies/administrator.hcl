# SPDX-License-Identifier: Apache-2.0
#
# Policy of a named administrator, so that the root token can be revoked. It reads no record
# directly, but whoever may write policies can grant that to themselves. Treat this login
# like root; the audit log shows its use.

path "sys/policies/acl/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "sys/auth" {
  capabilities = ["read"]
}

path "sys/mounts" {
  capabilities = ["read"]
}

path "sys/audit" {
  capabilities = ["read", "sudo"]
}

path "sys/storage/raft/configuration" {
  capabilities = ["read"]
}

path "sys/seal" {
  capabilities = ["update", "sudo"]
}

# Issues response-wrapped SecretIDs for the provisioning identity.
path "auth/approle/role/marketdata-provisioner/*" {
  capabilities = ["create", "read", "update", "list"]
}

# Creates the periodic token of the snapshot job and short-lived tokens for a writer.
path "auth/token/create-orphan" {
  capabilities = ["create", "update", "sudo"]
}

path "auth/token/revoke" {
  capabilities = ["update"]
}

path "auth/token/revoke-accessor" {
  capabilities = ["update"]
}

# Manages the named administrators, including the own password.
path "auth/userpass/users/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# Since OpenBao 2.6 these need a token as well as three unseal shares. Without them nobody could
# make a root token or new shares after the first root token is revoked.
path "sys/generate-root-token/*" {
  capabilities = ["create", "read", "update", "delete", "sudo"]
}

path "sys/rotate/root/*" {
  capabilities = ["create", "read", "update", "delete", "sudo"]
}
