locals {
  name_prefix  = "ta-admin-${var.env}"
  admin_fqdn   = "${var.admin_subdomain}.${var.domain}"
  api_fqdn     = "${var.api_subdomain}.${var.domain}"
  media_fqdn   = "${var.media_subdomain}.${var.domain}"
  email_domain = var.allowed_email_domain != "" ? var.allowed_email_domain : var.domain

  tunnel_hostnames = {
    admin = local.admin_fqdn
    api   = local.api_fqdn
    media = local.media_fqdn
  }
}

# Random 32-byte base64 secret for the Cloudflare Named Tunnel
resource "random_id" "tunnel_secret" {
  byte_length = 32
}

# 1. Cloudflare Named Tunnel (connects outbound from K3s cloudflared pods; zero open router ports)
resource "cloudflare_zero_trust_tunnel_cloudflared" "k3s" {
  account_id = var.cloudflare_account_id
  name       = "${local.name_prefix}-k3s"
  secret     = random_id.tunnel_secret.b64_std
  config_src = "cloudflare"
}

# 2. Tunnel Ingress Rules: forward admin.*, api.* (public only), and media.* straight to K3s Traefik
resource "cloudflare_zero_trust_tunnel_cloudflared_config" "k3s" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.k3s.id

  config {
    ingress_rule {
      hostname = local.admin_fqdn
      service  = var.traefik_service_url
    }

    ingress_rule {
      hostname = local.api_fqdn
      path     = "^/api/v1/public(/.*)?$"
      service  = var.traefik_service_url
    }

    ingress_rule {
      hostname = local.media_fqdn
      path     = "^/ta-admin-(public|private)/.+$"
      service  = var.traefik_service_url
    }

    # Catch-all 404 prevents exposing any non-public API path on api.<domain>
    ingress_rule {
      service = "http_status:404"
    }
  }
}

# 3. Proxied Cloudflare DNS CNAME records pointing to the Named Tunnel
resource "cloudflare_record" "tunnel_dns" {
  for_each = local.tunnel_hostnames

  zone_id = var.cloudflare_zone_id
  name    = each.value
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.k3s.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1 # Auto
}

# 4. Optional Zero Trust Access gate: only @company.com emails can even reach admin.<domain>/login
resource "cloudflare_zero_trust_access_application" "admin" {
  count = var.enable_zero_trust_access ? 1 : 0

  zone_id                   = var.cloudflare_zone_id
  name                      = "TA Admin (${upper(var.env)})"
  domain                    = local.admin_fqdn
  type                      = "self_hosted"
  session_duration          = "24h"
  auto_redirect_to_identity = false
}

resource "cloudflare_zero_trust_access_policy" "admin_company_emails" {
  count = var.enable_zero_trust_access ? 1 : 0

  zone_id        = var.cloudflare_zone_id
  application_id = cloudflare_zero_trust_access_application.admin[0].id
  name           = "Allow @${local.email_domain} staff"
  precedence     = 1
  decision       = "allow"

  include {
    email_domain = [local.email_domain]
  }
}

# 5. Optional Cloudflare R2 Bucket for nightly encrypted off-site Postgres & MinIO backups
resource "cloudflare_r2_bucket" "backups" {
  count = var.enable_r2_backup_bucket ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "${local.name_prefix}-backups"
  location   = var.r2_location
}
