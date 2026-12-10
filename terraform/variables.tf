variable "region" {
  description = "DigitalOcean region for everything. sfo3 is closest to where the service ran before."
  type        = string
  default     = "sfo3"
}

variable "droplet_size" {
  # Memory, not CPU, is what matters: share-api has a slow memory leak and is
  # allowed up to 14 GB before docker restarts it, plus cloud-api (8 GB cap),
  # redis and the agents. List current slugs with `doctl compute size list`.
  description = "Droplet size slug: Memory-Optimized, 4 vCPU / 32 GB."
  type        = string
  default     = "m-4vcpu-32gb"
}

variable "droplet_image" {
  description = "Base image slug. `doctl compute image list-distribution`."
  type        = string
  default     = "debian-13-x64"
}

variable "db_size" {
  description = "Managed Postgres size slug: 2 vCPU / 4 GB. `doctl databases options slugs --engine pg`."
  type        = string
  default     = "db-s-2vcpu-4gb"
}

variable "db_version" {
  # Major upgrades are an in-place operation on DigitalOcean (change this and
  # apply), but test on a fork first -- see docs/operations.md.
  description = "PostgreSQL major version."
  type        = string
  default     = "17"
}

variable "db_storage_mib" {
  # ~77 GB was in use at migration time (Dec 2026).
  description = "Database disk size in MiB."
  type        = number
  default     = 122880 # 120 GiB
}

variable "ssh_port" {
  description = "sshd listens here, not 22. Must match host/provision.sh."
  type        = number
  default     = 4122
}

variable "admin_ssh_cidrs" {
  # Key-only auth is the real control; this is here so access can be narrowed
  # later without touching anything else.
  description = "Source addresses allowed to reach sshd."
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}
