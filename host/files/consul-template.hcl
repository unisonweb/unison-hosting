template {
  source               = "/etc/caddy/caddy.template.json"
  destination          = "/etc/caddy/caddy.json"
  error_on_missing_key = true
  wait {
    min = "5s"
    max = "10s"
  }
  command = "/usr/local/bin/caddy reload --config /etc/caddy/caddy.json"
}
