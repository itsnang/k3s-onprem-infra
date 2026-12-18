terraform {
  required_version = ">= 1.10"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.49"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Optional remote state (R2/S3):
  # backend "s3" {
  #   key          = "k3s-onprem/terraform.tfstate"
  #   region       = "auto"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}

provider "cloudflare" {}
