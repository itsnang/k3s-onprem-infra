output "tunnel_id" {
  description = "Cloudflare Named Tunnel ID"
  value       = cloudflare_zero_trust_tunnel_cloudflared.k3s.id
}

output "tunnel_token" {
  description = "Secret token passed to Ansible Vault (`cloudflare_tunnel_token`) for K3s cloudflared pods"
  value       = cloudflare_zero_trust_tunnel_cloudflared.k3s.tunnel_token
  sensitive   = true
}

output "admin_url" {
  description = "HTTPS URL for the TA Admin Next.js portal"
  value       = "https://${local.admin_fqdn}"
}

output "public_api_url" {
  description = "Public HTTPS API base URL for the Cloudflare Workers landing page (/api/v1/public/* only)"
  value       = "https://${local.api_fqdn}/api/v1/public"
}

output "public_media_url" {
  description = "Cloudflare-cached HTTPS base URL for public MinIO media assets"
  value       = "https://${local.media_fqdn}"
}

output "r2_backup_bucket" {
  description = "Cloudflare R2 bucket name for nightly encrypted backups"
  value       = var.enable_r2_backup_bucket ? cloudflare_r2_bucket.backups[0].name : ""
}
