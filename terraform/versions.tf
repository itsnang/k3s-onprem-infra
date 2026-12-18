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

  # Recommended for team/production use so `tunnel_token` is encrypted remotely rather than in local tfstate.
  # Uncomment and pass `-backend-config="bucket=..."` + R2/S3 credentials on `terraform init`:
  # backend "s3" {
  #   key          = "k3s-onprem/terraform.tfstate"
  #   region       = "auto"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}

# Set CLOUDFLARE_API_TOKEN in your shell before running terraform plan / apply.
# Required token permissions:
#   - Account: Cloudflare Tunnel (Edit), Access: Apps and Policies (Edit), Workers R2 Storage (Edit)
#   - Zone: DNS (Edit)
provider "cloudflare" {}
