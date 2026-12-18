#!/usr/bin/env -S nomad plan

variable "cloud_docker_image_tag" {
  type = string
  description = "The tag of the cloud-api docker image that should be deployed"
  # change this to deploy a new version
  default = "cloud_nimbus_releases_44_1_5_35583"
}

variable "memory_soft_limit" {
  type = string
  description = "Limit given to the haskell runtime"
  # change this to deploy a new version
  default = 1024 # MB -- scheduling reservation; see SIZING
}

variable "memory_hard_limit" {
  type = string
  description = "Hard memory limit when the process will be killed"
  # change this to deploy a new version
  default = 3072 # MB
}

variable check_restart_grace {
  type = string
  description = "Don't perform health checks for this long when the app first comes up. You might want to bump this up higher for migrations, but make sure that you lower it again afterwards so failures trigger restarts."
  default = "1m"
}

  # SIZING: one 2 vCPU / 16 GiB server, shared with share-api (see the note
  # in share.hcl). Measured: ~700 MiB after a month of uptime.
job "cloud-api" {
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

  group "cloud-api" {
    count = 1

    restart {
      delay = "10s"
    }

    network {
      port "cloud_tcp" {}
      port "cloud_http" {}
    }

    shutdown_delay = "32s"

    service {
      name = "cloud-api-tcp"
      port = "cloud_tcp"

      check {
        type = "tcp"
        port = "cloud_tcp"
        interval = "5s"
        timeout = "3s"
      }
    }
    service {
      name = "cloud-api-http"
      port = "cloud_http"

      meta {
        metrics_path = "/metrics"
      }

      check {
        type = "tcp"
        port = "cloud_http"
        interval = "5s"
        timeout = "3s"
      }

      # If the same check fails `limit` consecutive times, restart the task.
      # But don't perform health checks for `grace` amount of time once it comes back up.
      check_restart {
        limit = 3
        grace = var.check_restart_grace
      }
    }


    task "cloud-api" {
      # See SIZING at the top of the job.
      resources {
        cpu = 500 # MHz -- a reservation, not a cap; docker cpu shares let it burst
        # This should act as a soft limit since we are also specifying `memory_hard_limit` below.
        memory = "${var.memory_soft_limit}"
      }

      driver = "docker"

      kill_signal = "SIGINT"
      kill_timeout = "30s"

      env {
        CLOUD_API_SUFFIX="byoc.unison.cloud"
        CLOUD_API_ORIGIN="https://api.unison.cloud"
        SHARE_API_ORIGIN="https://api.unison-lang.org"
        CLOUD_COOKIE_DOMAIN="api.unison.cloud"
        CLOUD_EMAIL_SERVICE_URL="https://rlmark.unison-services.cloud/s/email-service"
        CLOUD_SHARE_UI_ORIGIN="https://share.unison-lang.org"
        CLOUD_CLOUD_UI_ORIGIN="https://app.unison.cloud"
        CLOUD_CLOUD_HOMEPAGE_ORIGIN="https://www.unison.cloud"
        CLOUD_CLOUD_SERVICE_BUCKET="unison-cloud-services"
        CLOUD_POSTGRES_CONN_MAX=50
        CLOUD_POSTGRES_CONN_TTL=60
        CLOUD_PRIV_KEY="/etc/ssl/private/enlil.key"
        CLOUD_DEPLOYMENT="production"
        CLOUD_ENVIRONMENTS_MOUNT="environments"
        CONSUL_HOST="http://${NOMAD_IP_cloud_http}:8500/"
        CLOUD_CURRENT_CODEBASE_SCHEMA_VERSION="14"
        CLOUD_MIGRATE_ON_STARTUP="false"
        # cloud-api still requires these at startup (`fromEnv` in app/Env.hs
        # exits if unset), but only the old public-cloud "environments" feature
        # uses them and it opens no connection until called. There is no Vault.
        # Remove these when cloud-api makes them optional.
        VAULT_HOST="http://127.0.0.1:8200/v1"
        VAULT_TOKEN="unused-there-is-no-vault"
        # cloud-api builds an AWS S3 client at startup (amazonka's `discover`)
        # and exits if it finds no credentials. S3 is only used by the old
        # public-cloud deployment endpoints, which nothing calls any more, so
        # placeholders are enough. Remove when cloud-api drops the S3 client.
        AWS_REGION="us-west-2"
        AWS_ACCESS_KEY_ID="unused"
        AWS_SECRET_ACCESS_KEY="unused"
        # Stripe likewise: required at startup, used only by the old paid tier.
        CLOUD_STRIPE_API_SECRET_KEY="unused"
        CLOUD_STRIPE_WEBHOOK_SECRET_KEY="unused"
        GHCRTS="-N -qb -qn1 -s -M2500M -Iw30 -A32M" # under memory_hard_limit, so GHC collects before docker kills it
      }

      template {
        change_mode="restart"
        env=true
        error_on_missing_key = true
        destination="${NOMAD_SECRETS_DIR}/cloud"
        data = <<END
# Redis is the `redis` job on this server, found through Consul.
{{ range service "redis" }}
CLOUD_REDIS=redis://{{ .Address }}:{{ .Port }}
{{ end }}

{{ with nomadVar "nomad/jobs/cloud-api" }}
CLOUD_EMAIL_SERVICE_TOKEN="Bearer {{ .email_service_token }}"

# hmac and eddsa are shared with share-next, which signs the tokens this
# verifies. A job can only read its own nomad/jobs/<name> path, so the same
# values are stored under both jobs rather than in one shared path.
CLOUD_HMAC_KEY={{ .hmac }}
SHARE_EDDSA_KEY={{ .share_eddsa }}
CLOUD_EDDSA_KEY={{ .cloud_eddsa }}

CLOUD_POSTGRES=postgresql://{{ .postgres_username }}:{{ .postgres_password }}@{{ .postgres_hostname }}:{{ .postgres_port }}/users?sslmode=require

CLOUD_SHARE_OAUTH_CLIENT_ID={{ .oauth_client_id }}
CLOUD_SHARE_OAUTH_CLIENT_SECRET={{ .oauth_client_secret }}

CLOUD_ZENDESK_API_USER={{ .zendesk_api_user }}
CLOUD_ZENDESK_API_TOKEN={{ .zendesk_api_token }}
{{ end }}

END
      }
      config {
        ports = ["cloud_http", "cloud_tcp"]

        image = "registry.digitalocean.com/unison/cloud:${var.cloud_docker_image_tag}"

        memory_hard_limit = "${var.memory_hard_limit}"
      }
    }
  }
}
