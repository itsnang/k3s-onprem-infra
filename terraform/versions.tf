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
}

# Set CLOUDFLARE_API_TOKEN in your shell before running terraform plan / apply.
# Required token permissions:
#   - Account: Cloudflare Tunnel (Edit), Access: Apps and Policies (Edit), Workers R2 Storage (Edit)
#   - Zone: DNS (Edit)
provider "cloudflare" {}
