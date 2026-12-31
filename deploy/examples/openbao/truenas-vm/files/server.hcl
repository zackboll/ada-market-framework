# OpenBao server of a dedicated, single-node VM. Install as /etc/openbao/server.hcl.
# prepare.py fills in the double braces and refuses a result that weakens anything below.

ui           = false
api_addr     = "https://{{SERVER_NAME}}:8200"
cluster_addr = "https://127.0.0.1:8201"

storage "raft" {
  path                   = "/var/lib/openbao/raft"
  node_id                = "{{NODE_ID}}"
  performance_multiplier = 1
}

# One IPv4 address, never a wildcard. The cluster port has no peer, so it stays on loopback.
listener "tcp" {
  address         = "{{SERVER_IPV4}}:8200"
  cluster_address = "127.0.0.1:8201"
  tls_cert_file   = "/etc/openbao/tls/server.crt"
  tls_key_file    = "/etc/openbao/tls/server.key"
  tls_min_version = "tls13"
}

# Two destinations on different virtual disks: the audit disk, and the journal on the system
# disk. Both are on the same NAS, so they do not protect against losing it.
audit "file" "file" {
  options {
    file_path = "/var/log/openbao/audit.log"
  }
}

audit "syslog" "journal" {
  options {
    facility = "AUTH"
    tag      = "openbao-audit"
  }
}
