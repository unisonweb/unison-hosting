# Session store for share and cloud-api (logins). Not durable data: losing it
# logs everyone out, nothing more.
#
# Share and cloud-api both use this for session storage. They find it through
# the Consul catalog (`service "redis"` in their templates). Nomad binds the
# static port on the host's private IP, not on the docker bridge.

job "redis" {
  datacenters = ["unison"]

  group "redis" {
    count = 1

    restart {
      delay = "10s"
    }

    network {
      port "redis" {
        static = 6379
        to     = 6379
      }
    }

    # Survives restarts and reboots. Without this the AOF lives in the alloc
    # dir and every restart logs every user out.
    volume "redis" {
      type      = "host"
      source    = "redis"
      read_only = false
    }

    # Lets Consul deregister before the process goes away.
    shutdown_delay = "5s"

    service {
      name = "redis"
      port = "redis"

      check {
        type     = "script"
        task     = "redis"
        command  = "redis-cli"
        args     = ["ping"]
        interval = "30s"
        timeout  = "5s"
      }
    }

    task "redis" {
      driver = "docker"

      volume_mount {
        volume      = "redis"
        destination = "/data"
        read_only   = false
      }

      config {
        # Pinned. Nothing here benefits from tracking releases.
        image = "redis:7.4-alpine"
        ports = ["redis"]
        args = [
          "redis-server",
          "--appendonly", "yes",
          "--dir", "/data",
          "--maxmemory", "768mb",
          # Sessions carry a TTL, so evict those first rather than failing
          # writes when the cap is reached.
          "--maxmemory-policy", "volatile-lru",
        ]
      }

      resources {
        cpu    = 500
        memory = 1024
      }
    }
  }
}
