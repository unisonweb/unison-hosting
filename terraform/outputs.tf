output "ip" {
  description = "The server's public address. DNS points here."
  value       = digitalocean_reserved_ip.unison.ip_address
}

output "droplet_ipv6" {
  value = digitalocean_droplet.unison.ipv6_address
}

output "db_private_host" {
  value = digitalocean_database_cluster.users.private_host
}

output "db_port" {
  value = digitalocean_database_cluster.users.port
}

output "db_share_password" {
  value     = digitalocean_database_user.share.password
  sensitive = true
}

output "db_cloud_password" {
  value     = digitalocean_database_user.cloud.password
  sensitive = true
}

# The cluster's admin user (doadmin), for migrations and maintenance only.
output "db_admin_uri" {
  value     = digitalocean_database_cluster.users.private_uri
  sensitive = true
}

output "registry_endpoint" {
  value = digitalocean_container_registry.unison.endpoint
}
