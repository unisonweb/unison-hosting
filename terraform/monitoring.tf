# Alerts, by email to var.alert_emails. Nothing else watches this server, so
# these are how anyone finds out something is wrong:
#   - a site is down (checked from several regions; ignores one-region blips)
#   - a certificate is close to expiring: Caddy renews 30 days ahead, so this
#     firing means renewal is failing, usually a revoked DNS token
#     (docs/operations.md, "Certificates")
#   - the server or database is running out of memory or disk

variable "alert_emails" {
  # DigitalOcean only accepts addresses of members of the DO team who have
  # verified them; anything else fails with "invalid email" / "email is not
  # verified". Kept out of this public repo: set in terraform/alerts.auto.tfvars
  # (git-ignored), e.g.  alert_emails = ["a@example.com", "b@example.com"]
  # The current list is in the alert settings in the DO control panel
  # (Monitoring -> Uptime), if that file is lost.
  description = "Who gets alert emails."
  type        = list(string)
}

locals {
  uptime_checks = {
    share-api = { url = "https://api.unison-lang.org/health", ssl = true }
    share-ui  = { url = "https://share.unison-lang.org/", ssl = false } # Netlify's certificate, not ours
    cloud-api = { url = "https://api.unison.cloud/.well-known/jwks.json", ssl = true }
    apt-repo  = { url = "https://debian.unison-lang.org/", ssl = true }
  }
}

resource "digitalocean_uptime_check" "site" {
  for_each = local.uptime_checks
  name     = each.key
  type     = "https"
  target   = each.value.url
  regions  = ["us_east", "us_west", "eu_west"]
}

resource "digitalocean_uptime_alert" "down" {
  for_each = local.uptime_checks
  name     = "${each.key} is down"
  check_id = digitalocean_uptime_check.site[each.key].id
  type     = "down_global"
  period   = "5m"
  notifications {
    email = var.alert_emails
  }
}

resource "digitalocean_uptime_alert" "ssl_expiry" {
  for_each   = { for k, v in local.uptime_checks : k => v if v.ssl }
  name       = "${each.key} certificate expires soon"
  check_id   = digitalocean_uptime_check.site[each.key].id
  type       = "ssl_expiry"
  threshold  = 14 # days
  comparison = "less_than"
  period     = "5m"
  notifications {
    email = var.alert_emails
  }
}

resource "digitalocean_monitor_alert" "droplet" {
  for_each = {
    memory = { type = "v1/insights/droplet/memory_utilization_percent", value = 90, window = "10m" }
    disk   = { type = "v1/insights/droplet/disk_utilization_percent", value = 80, window = "30m" }
  }
  description = "Server ${each.key} above ${each.value.value}%"
  type        = each.value.type
  compare     = "GreaterThan"
  value       = each.value.value
  window      = each.value.window
  enabled     = true
  entities    = [digitalocean_droplet.unison.id]
  alerts {
    email = var.alert_emails
  }
}

resource "digitalocean_monitor_alert" "database" {
  for_each = {
    disk   = { type = "v1/dbaas/alerts/disk_utilization_alerts", value = 85 }
    memory = { type = "v1/dbaas/alerts/memory_utilization_alerts", value = 90 }
  }
  description = "Database ${each.key} above ${each.value.value}%"
  type        = each.value.type
  compare     = "GreaterThan"
  value       = each.value.value
  window      = "30m"
  enabled     = true
  entities    = [digitalocean_database_cluster.users.id]
  alerts {
    email = var.alert_emails
  }
}
