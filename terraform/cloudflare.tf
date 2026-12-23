locals {
  name_prefix         = "${var.project}-${var.env}"
  admin_subdomain     = var.admin_subdomain != "" ? var.admin_subdomain : (var.env == "prod" ? "admin" : "${var.env}-admin")
  api_subdomain       = var.api_subdomain != "" ? var.api_subdomain : (var.env == "prod" ? "api" : "${var.env}-api")
  media_subdomain     = var.media_subdomain != "" ? var.media_subdomain : (var.env == "prod" ? "media" : "${var.env}-media")
  admin_fqdn          = "${local.admin_subdomain}.${var.domain}"
  api_fqdn            = "${local.api_subdomain}.${var.domain}"
  media_fqdn          = "${local.media_subdomain}.${var.domain}"
  email_domain        = var.allowed_email_domain != "" ? var.allowed_email_domain : var.domain
  gateway_service_url = var.gateway_service_url != "" ? var.gateway_service_url : "http://app-gateway-nginx.${local.name_prefix}.svc.cluster.local:80"
  expected_workspace  = var.expected_workspace != "" ? var.expected_workspace : var.env

  tunnel_hostnames = {
    admin = local.admin_fqdn
    api   = local.api_fqdn
    media = local.media_fqdn
  }
}

resource "random_id" "tunnel_secret" {
  byte_length = 32

  lifecycle {
    precondition {
      condition     = terraform.workspace == local.expected_workspace
      error_message = "Terraform workspace '${terraform.workspace}' does not match expected workspace '${local.expected_workspace}'. Run 'terraform workspace select ${local.expected_workspace}' first."
    }
  }
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "k3s" {
  account_id = var.cloudflare_account_id
  name       = "${local.name_prefix}-k3s"
  secret     = random_id.tunnel_secret.b64_std
  config_src = "cloudflare"
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "k3s" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.k3s.id

  config {
    ingress_rule {
      hostname = local.admin_fqdn
      service  = local.gateway_service_url
    }

    ingress_rule {
      hostname = local.api_fqdn
      path     = "^/api/v1/public(/.*)?$"
      service  = local.gateway_service_url
    }

    ingress_rule {
      hostname = local.media_fqdn
      path     = "^/${var.project}-(public|private)(/.*)?$"
      service  = local.gateway_service_url
    }

    ingress_rule {
      service = "http_status:404"
    }
  }
}

resource "cloudflare_record" "tunnel_dns" {
  for_each = local.tunnel_hostnames

  zone_id = var.cloudflare_zone_id
  name    = each.value
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.k3s.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
}

resource "cloudflare_zero_trust_access_application" "admin" {
  count = var.enable_zero_trust_access ? 1 : 0

  zone_id                   = var.cloudflare_zone_id
  name                      = "${local.name_prefix}-admin"
  domain                    = local.admin_fqdn
  type                      = "self_hosted"
  session_duration          = "24h"
  auto_redirect_to_identity = false
}

resource "cloudflare_zero_trust_access_policy" "admin_domain" {
  count = var.enable_zero_trust_access ? 1 : 0

  zone_id        = var.cloudflare_zone_id
  application_id = cloudflare_zero_trust_access_application.admin[0].id
  name           = "allow-${local.email_domain}"
  precedence     = 1
  decision       = "allow"

  include {
    email_domain = [local.email_domain]
  }
}

# 30-day object expiry is configured in Cloudflare Dashboard (provider v4 lacks cloudflare_r2_bucket_lifecycle).
resource "cloudflare_r2_bucket" "backups" {
  count = var.enable_r2_backup_bucket ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "${local.name_prefix}-backups"
  location   = var.r2_location

  lifecycle {
    prevent_destroy = true
  }
}
