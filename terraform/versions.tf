terraform {
  required_version = ">= 1.6"

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.0"
    }
  }

  # State lives in a Spaces bucket (S3-compatible) created by hand once, before
  # the first `tofu init` -- Terraform cannot keep its own state in a bucket it
  # manages. Credentials come from AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY set
  # to a Spaces key. See docs/operations.md, "First-time setup".
  backend "s3" {
    bucket = "unison-hosting-tfstate"
    key    = "unison-hosting.tfstate"
    region = "us-east-1" # ignored by Spaces, required by the backend

    endpoints = {
      s3 = "https://sfo3.digitaloceanspaces.com"
    }
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = false
  }
}

# Reads DIGITALOCEAN_TOKEN, and SPACES_ACCESS_KEY_ID / SPACES_SECRET_ACCESS_KEY
# for the Spaces bucket resources.
provider "digitalocean" {}
