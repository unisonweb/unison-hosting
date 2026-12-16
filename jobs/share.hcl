#!/usr/bin/env -S nomad plan

variable "share_docker_image_tag" {
  type = string
  description = "The tag of the share-api docker image that should be deployed"
  # change this to deploy a new version.
  # Use any valid tag from https://github.com/unisonweb/share-api/pkgs/container/share-api
  #
  # Builds before 2026-08-27 stored webhook URLs in Vault, which no longer
  # exists; don't deploy anything older than this tag.
  default = "main_2026-11-22-05-04_gitref-450a066"
}

variable "memory_soft_limit" {
  type = string
  description = "Limit given to the haskell runtime"
  # change this to deploy a new version
  default = 4096 # MB -- scheduling reservation; see SIZING
}

variable "memory_hard_limit" {
  type = string
  description = "Hard memory limit when the process will be killed"
  # change this to deploy a new version
  default = 10240 # MB
}

variable check_restart_grace {
  type = string
  description = "Don't perform health checks for this long when share-api first comes up. You might want to bump this up higher for migrations, but make sure that you lower it again afterwards so failures trigger restarts."
  default = "1m"
}

variable "webhook_proxy_docker_image_tag" {
  type = string
  description = "The tag of the docker image that should be deployed for the webhook proxy. This doesn't change often."
  default = "23.0.2_2024-09-03_18-54-29"
}


  # SIZING: one 2 vCPU / 16 GiB server, shared with cloud-api, redis, the
  # webhook proxy and the agents (~1.5 GiB). `memory` is the scheduling
  # reservation and memory_hard_limit the docker cap; they are far apart so a
  # canary deploy (two share allocations for a minute) still fits.
  #
  # share-api recycles its docs runtime once GHC holds more than
  # SHARE_RUNTIME_RECYCLE_MEMORY_MB (default 5 GiB; share-api PR #181), which
  # is what keeps it well under the cap. Measured before that fix it grew
  # ~1.4 GiB/day until killed -- if memory climbs again, that's the first
  # thing to check.
job "share-next" {
  datacenters = ["unison"]

  update {
    canary            = 1
    auto_revert       = true
    auto_promote      = true
    max_parallel      = 1
    health_check      = "checks"
    min_healthy_time  = "10s"
    healthy_deadline  = "2h"
    progress_deadline = "3h"
    stagger           = "30s"
  }

  group "share-next" {
    count = 1

    restart {
      delay = "10s"
    }

    network {
      port "enlil_http" {}
      port "webhook_proxy" {
        to = 3128
      }
    }

    shutdown_delay = "32s"

    service {
      name = "share-next-http"
      port = "enlil_http"

      meta {
        metrics_path = "/metrics"
      }

      # If the same check fails `limit` consecutive times, restart the task.
      # But don't perform health checks for `grace` amount of time once it comes back up.
      check_restart {
        limit = 3
        grace = var.check_restart_grace
      }

      check {
        type = "tcp"
        port = "enlil_http"
        interval = "15s"
        timeout = "10s"
      }

      check {
        name = "david-costa-exists"
        type = "http"
        port = "enlil_http"
        interval = "15s"
        timeout = "10s"
        path = "/users/zarelit"
        header {
          X-NO-CACHE = ["true"]
        }
      }

      check {
        name = "optional-map-exists"
        type = "script"
        command = "/bin/bash"
        task = "share-next"
        args = [
          "-c",
          <<-EOF
          curl -A 'Consul Health Check' \
            -G 'http://localhost:${NOMAD_PORT_enlil_http}/users/unison/projects/base/releases/2.0.0/definitions/by-name/Optional.map' \
            -H 'X-NO-CACHE: true' |
            grep -o '"bestTermName":"Optional.map"' || (echo 'Optional.map does not appear to exist' && exit 2)
          EOF
        ]
        interval = "15s"
        timeout = "10s"
      }
    }

    task "share-next" {
      # See SIZING at the top of the job.
      resources {
        cpu = 1000 # MHz -- a reservation, not a cap; docker cpu shares let it burst
        # This should act as a soft limit since we are also specifying `memory_hard_limit` below.
        memory = "${var.memory_soft_limit}"
      }

      driver = "docker"

      kill_signal = "SIGINT"
      kill_timeout = "30s"

      env {
        # Note that UCM already parallelizes by making multiple concurrent requests,
        # At time of writing it makes 5 concurrent requests, so make sure that this number
        # times 5 is less than the number of CPUs on the machine.
        SHARE_MAX_PARALLELISM_PER_DOWNLOAD_REQUEST="6"
        # Currently UCM does NOT parallelize upload requests, so this number can be
        # higher than the number for downloads.
        SHARE_MAX_PARALLELISM_PER_UPLOAD_REQUEST="8"
        # This should be false except during the sqlite->pg migration
        SHARE_UPDATE_KNOWN_HASH_MISMATCHES="false"
        SHARE_API_ORIGIN="https://api.unison-lang.org"
        SHARE_CLOUD_API_ORIGIN="https://api.unison.cloud"
        SHARE_CLOUD_API_JWKS_ENDPOINT="https://api.unison.cloud/.well-known/jwks.json"
        SHARE_COOKIE_DOMAIN="api.unison-lang.org"
        SHARE_SHARE_UI_ORIGIN="https://share.unison-lang.org"
        SHARE_CLOUD_UI_ORIGIN="https://app.unison.cloud"
        SHARE_HOMEPAGE_ORIGIN="https://www.unison-lang.org"
        SHARE_CLOUD_HOMEPAGE_ORIGIN="https://www.unison.cloud"
        SHARE_PROXY_HOST="${NOMAD_IP_webhook_proxy}" 
        SHARE_PROXY_PORT="${NOMAD_HOST_PORT_webhook_proxy}"
        SHARE_POSTGRES_CONN_MAX=50
        SHARE_POSTGRES_CONN_TTL=60
        SHARE_DEPLOYMENT="production"
        # Sentry: off. Set SHARE_SENTRY_DSN (from a Nomad variable) to turn it on.
        SHARE_CURRENT_CODEBASE_SCHEMA_VERSION="15"
        SHARE_MIGRATE_ON_STARTUP="false"
        GHCRTS="-N -qb -qn1 -s -M9000M -Iw30 -A32M" # -M under memory_hard_limit so GHC GCs before docker OOM-kills

        # Open telemetry configuration.
        OTEL_SERVICE_NAME="share-api"

        OTEL_EXPORTER_OTLP_PROTOCOL="http/protobuf"
        # Always sample all children of a sampled parent.
        OTEL_TRACES_SAMPLER="parentbased_traceidratio"
        # 5% of traces will be sampled.
        OTEL_TRACES_SAMPLER_ARG="0.05"
        # Standard propagators
        OTEL_PROPAGATORS="tracecontext,baggage"
      }

      template {
        change_mode="restart"
        env=true
        error_on_missing_key = true
        destination="${NOMAD_SECRETS_DIR}/enlil"
        data = <<END
# Redis is the `redis` job on this server, found through Consul.
{{ range service "redis" }}
SHARE_REDIS=redis://{{ .Address }}:{{ .Port }}
{{ end }}

{{ with nomadVar "nomad/jobs/share-next" }}
OTEL_EXPORTER_OTLP_ENDPOINT="https://api.honeycomb.io"
OTEL_EXPORTER_OTLP_HEADERS="x-honeycomb-team={{ .honeycomb_api_key }}"

# Shared with cloud-api, which verifies what this signs. Stored under both
# jobs because a job can only read its own nomad/jobs/<name> path.
SHARE_HMAC_KEY={{ .hmac }}
SHARE_EDDSA_KEY={{ .eddsa }}

SHARE_POSTGRES=postgresql://{{ .postgres_username }}:{{ .postgres_password }}@{{ .postgres_hostname }}:{{ .postgres_port }}/users?sslmode=require

SHARE_GITHUB_CLIENTID={{ .github_client_id }}
SHARE_GITHUB_CLIENT_SECRET={{ .github_secret }}

# Discord webhook that support tickets are posted to. The URL is the credential.
SHARE_SUPPORT_TICKET_WEBHOOK_URI={{ .support_webhook_url }}

{{ end }}

END
      }
      config {
        ports = ["enlil_http"]

        image = "ghcr.io/unisonweb/share-api:${var.share_docker_image_tag}"

        memory_hard_limit = "${var.memory_hard_limit}"
      }
    }

    task "share-prod-wait-for-webhook-proxy" {
      driver = "docker"

      config {
        image = "willwill/wait-for-it@sha256:533d2b75b0d24cd55577e8ce2bc478bcdf96b7338f68f2cbbf242a1539647bb0"
        args  = ["${NOMAD_HOST_IP_webhook_proxy}:${NOMAD_HOST_PORT_webhook_proxy}", "-t", "180"]
      }

      lifecycle {
        hook = "prestart"
        sidecar = "false"
      }
    }

    task "share-prod-webhook-proxy" {
      lifecycle {
        hook = "prestart"
        sidecar = "true"
      }

      driver = "docker"

      config {
        image = "registry.digitalocean.com/unison/nimbus-outbound-proxy:${var.webhook_proxy_docker_image_tag}"
        ports = ["webhook_proxy"]
        memory_hard_limit = 1024
        volumes = [ "local/squid:/etc/squid/overrides" ]
        # Squid sizes its fd table from this limit; Debian's Docker default is
        # ~1e9, so without it squid dies at startup failing to allocate 400+ GB.
        ulimit {
          nofile = "65536:65536"
        }
      }

      resources {
        cpu = 200
        memory = 256 # measured ~20 MiB
      }

      template {
        destination = "local/squid/domain-deny-list.txt"
        change_mode = "signal"
        change_signal = "SIGHUP"
        data = <<EOF
${file("webhook-proxy-deny-list.txt")}
        EOF
      }

      service {
        name = "share-prod-webhook-proxy-proxy"
        port = "webhook_proxy"

        check {
          name = "can connect to unblocked domains"
          type = "script"
          command = "/bin/bash"
          args = [
            "-c",
            <<-EOF
            res=$(curl -s \
              -A 'Consul Health Check' \
              -o /dev/null \
              -w "%%{http_connect}" \
              --proxy ${NOMAD_HOST_IP_webhook_proxy}:${NOMAD_HOST_PORT_webhook_proxy} \
              'https://www.unison-lang.org');
            echo $res |
              (grep -q '^200$' && echo $res) ||
                (echo "non-200 response: ${res}" && exit 2)
            EOF
          ]
          interval = "30s"
          timeout = "3s"
        }

        check {
          name = "can't connect to https domains that are on the deny list"
          type = "script"
          command = "/bin/bash"
          args = [
            "-c",
            <<-EOF
            res=$(curl -s \
              -A 'Consul Health Check' \
              -o /dev/null \
              -w "%%{http_connect}" \
              --http1.1 \
              --proxy ${NOMAD_HOST_IP_webhook_proxy}:${NOMAD_HOST_PORT_webhook_proxy} \
              'https://totally-a-bad-site-8712.ru');
            echo $res |
              (grep -q '^403$' && echo $res) ||
                (echo "non-403 response: ${res}" && exit 2)
            EOF
          ]
          interval = "30s"
          timeout = "3s"
        }

        check {
          name = "can't HTTP GET for domains that are on the deny list"
          type = "script"
          command = "/bin/bash"
          args = [
            "-c",
            <<-EOF
            res=$(curl -s \
              -A 'Consul Health Check' \
              -o /dev/null \
              -w "%%{http_code}" \
              --http1.1 \
              --proxy ${NOMAD_HOST_IP_webhook_proxy}:${NOMAD_HOST_PORT_webhook_proxy} \
              'http://totally-a-bad-site-8712.ru');
            echo $res |
              (grep -q '^403$' && echo $res) ||
                (echo "non-403 response: ${res}" && exit 2)
            EOF
          ]
          interval = "30s"
          timeout = "3s"
        }
      }
    }
  }
}
