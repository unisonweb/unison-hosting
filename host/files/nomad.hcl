# Nomad: server and client in one process, on one machine.
# PRIVATE_IP / PRIVATE_IFACE are filled in by provision.sh.
datacenter = "unison"
data_dir   = "/var/lib/nomad"

# The HTTP API (and UI) only on loopback: reach it with scripts/tunnel.
addresses {
  http = "127.0.0.1"
}
advertise {
  http = "127.0.0.1:4646" # required when http is bound to loopback
  rpc  = "PRIVATE_IP"
  serf = "PRIVATE_IP"
}

server {
  enabled          = true
  bootstrap_expect = 1
}

client {
  enabled = true
  # Allocations get addresses on the private (VPC) interface. Without this
  # Nomad picks eth0, the public IP, and static ports such as redis's 6379
  # would be published on the internet side (the cloud firewall would still
  # block them, but nothing should depend on that alone).
  network_interface = "PRIVATE_IFACE"
  max_kill_timeout  = "600s"

  host_volume "redis" {
    path      = "/var/lib/redis-data"
    read_only = false
  }
}

plugin "docker" {
  config {
    auth {
      config = "/root/.docker/config.json" # registry pull token, from provision
    }
  }
}

consul {
  address = "127.0.0.1:8500"
}

# One operator, no tenants, API on loopback only.
acl {
  enabled = false
}
