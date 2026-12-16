variable "region" {
  description = "DigitalOcean region for everything. sfo3 is closest to where the service ran before."
  type        = string
  default     = "sfo3"
}

variable "droplet_size" {
  # 16 GiB holds share-api (~5 GiB steady state), cloud-api (<1 GiB), redis
  # and the agents, with room for a canary deploy. Droplets resize upward in
  # place if that changes. `doctl compute size list`.
  description = "Droplet size slug: General Purpose, 2 vCPU / 16 GB / 80 GB disk."
  type        = string
  default     = "g5-2vcpu-16gb-80gb"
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

variable "serve_from_droplet" {
  # false: the public API names point at the AWS survival box.
  # true:  they point at the droplet. Flipping this is the cutover.
  description = "Point api.unison-lang.org / api.unison.cloud / *.byoc at the droplet."
  type        = bool
  default     = true # since the cutover, 2026-12-16
}

variable "debian_from_droplet" {
  # false: debian.unison-lang.org points at AWS CloudFront. true: at the server.
  description = "Serve the apt repo from the droplet (migration only)."
  type        = bool
  default     = true # since 2026-12-16
}
