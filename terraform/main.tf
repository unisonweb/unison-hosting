resource "digitalocean_project" "unison" {
  name        = "unison"
  description = "Share (api.unison-lang.org) and cloud-api (api.unison.cloud)"
  purpose     = "Service or API"
  environment = "Production"
}

resource "digitalocean_vpc" "unison" {
  name   = "unison"
  region = var.region
}

# ---------------------------------------------------------------------------
# The server
# ---------------------------------------------------------------------------

resource "digitalocean_droplet" "unison" {
  name       = "unison"
  region     = var.region
  size       = var.droplet_size
  image      = var.droplet_image
  vpc_uuid   = digitalocean_vpc.unison.id
  ipv6       = true
  monitoring = true # DO metrics agent: free, and lets DO alert on disk/memory

  # Only creates the login user and moves sshd, at first boot; everything else
  # (including later changes to host/authorized_keys) is host/provision.sh, run
  # with scripts/provision. Changes here are ignored on an existing droplet:
  # DigitalOcean would replace the droplet for them, and rebuilding it is a
  # deliberate step (docs/operations.md), not a side effect of adding a key.
  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", {
    ssh_port        = var.ssh_port
    authorized_keys = [for k in split("\n", file("${path.module}/../host/authorized_keys")) : k if trimspace(k) != "" && !startswith(trimspace(k), "#")]
  })

  lifecycle {
    ignore_changes = [image, user_data] # neither should rebuild the server
  }
}

# A stable address that survives rebuilding the droplet. DNS points here.
resource "digitalocean_reserved_ip" "unison" {
  region = var.region
}

resource "digitalocean_reserved_ip_assignment" "unison" {
  ip_address = digitalocean_reserved_ip.unison.ip_address
  droplet_id = digitalocean_droplet.unison.id
}

resource "digitalocean_firewall" "unison" {
  name        = "unison"
  droplet_ids = [digitalocean_droplet.unison.id]

  # HTTP only redirects to HTTPS.
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  # BYOC clusters connect to cloud-api over TLS here.
  inbound_rule {
    protocol         = "tcp"
    port_range       = "29183"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = tostring(var.ssh_port)
    source_addresses = var.admin_ssh_cidrs
  }
  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

# ---------------------------------------------------------------------------
# Database: every piece of persistent state for both services.
# ---------------------------------------------------------------------------

resource "digitalocean_database_cluster" "users" {
  name                 = "users"
  engine               = "pg"
  version              = var.db_version
  size                 = var.db_size
  region               = var.region
  node_count           = 1
  storage_size_mib     = var.db_storage_mib
  private_network_uuid = digitalocean_vpc.unison.id

  maintenance_window {
    day  = "sunday"
    hour = "10:00:00" # UTC; 2-3am Pacific
  }
}

# Server-level settings carried over from the original database. Both apps run
# every transaction SERIALIZABLE (set per-database, see docs/operations.md
# "Database settings"), and serializable isolation needs a large predicate
# lock table or long transactions fail with "out of shared memory".
resource "digitalocean_database_postgresql_config" "users" {
  cluster_id                     = digitalocean_database_cluster.users.id
  max_pred_locks_per_transaction = 1500
  work_mem                       = 32 # MB
}

resource "digitalocean_database_db" "users" {
  cluster_id = digitalocean_database_cluster.users.id
  name       = "users"
}

# Same role names as the original database, so a dump restores with its
# ownership and grants intact.
resource "digitalocean_database_user" "share" {
  cluster_id = digitalocean_database_cluster.users.id
  name       = "share"

  # The provider records an empty settings block on create and then fails
  # trying to remove it (DO API: "missing user_settings").
  lifecycle {
    ignore_changes = [settings]
  }
}

resource "digitalocean_database_user" "cloud" {
  cluster_id = digitalocean_database_cluster.users.id
  name       = "cloud"

  # The provider records an empty settings block on create and then fails
  # trying to remove it (DO API: "missing user_settings").
  lifecycle {
    ignore_changes = [settings]
  }
}

# Only the server may connect. To run psql from a laptop, go through the
# server (scripts/tunnel db) rather than widening this.
resource "digitalocean_database_firewall" "users" {
  cluster_id = digitalocean_database_cluster.users.id
  rule {
    type  = "droplet"
    value = digitalocean_droplet.unison.id
  }
}

# ---------------------------------------------------------------------------
# Container registry for the private images (cloud-api, the webhook proxy).
# share-api is public on ghcr.io.
# ---------------------------------------------------------------------------

resource "digitalocean_container_registry" "unison" {
  name                   = "unison"
  subscription_tier_slug = "basic"
  region                 = var.region
}

# ---------------------------------------------------------------------------
# Spaces: nightly Nomad snapshots (the only backup of the application
# secrets) and monthly database dumps. Both are secret; keep the bucket private.
# ---------------------------------------------------------------------------

resource "digitalocean_spaces_bucket" "backups" {
  name   = "unison-hosting-backups"
  region = var.region
  acl    = "private"

  versioning {
    enabled = true
  }

  # Spaces returns the rules sorted by id; keep them in that order here or
  # every plan shows them swapping.
  # Monthly pg_dump (host/files/pg-dump): about six months of them.
  lifecycle_rule {
    id      = "expire-old-dumps"
    enabled = true
    prefix  = "postgres/"
    expiration {
      days = 190
    }
    noncurrent_version_expiration {
      days = 7
    }
  }

  lifecycle_rule {
    id      = "expire-old-snapshots"
    enabled = true
    prefix  = "nomad/"
    expiration {
      days = 90
    }
    noncurrent_version_expiration {
      days = 30
    }
  }
}

resource "digitalocean_project_resources" "unison" {
  project = digitalocean_project.unison.id
  resources = [
    digitalocean_droplet.unison.urn,
    digitalocean_reserved_ip.unison.urn,
    digitalocean_database_cluster.users.urn,
    digitalocean_spaces_bucket.backups.urn,
  ]
}
