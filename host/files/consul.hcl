# Consul: one node, its own server. Used for service discovery (Caddy finds
# share and cloud-api through it) and KV (Caddy's site list; cloud-api reads
# it too). PRIVATE_IP is filled in by provision.sh.
datacenter       = "unison"
data_dir         = "/var/lib/consul"
server           = true
bootstrap_expect = 1
ui_config {
  enabled = true
}
bind_addr = "PRIVATE_IP"
# cloud-api reaches Consul at the private IP (CONSUL_HOST in jobs/cloud-api.hcl).
client_addr = "127.0.0.1 PRIVATE_IP"
