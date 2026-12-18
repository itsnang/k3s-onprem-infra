output "tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.k3s.id
}

output "tunnel_token" {
  description = "Value for vault_cloudflare_tunnel_token in Ansible vault"
  value       = cloudflare_zero_trust_tunnel_cloudflared.k3s.tunnel_token
  sensitive   = true
}

output "admin_url" {
  value = "https://${local.admin_fqdn}"
}

output "public_api_url" {
  value = "https://${local.api_fqdn}/api/v1/public"
}

output "media_url" {
  value = "https://${local.media_fqdn}"
}

output "r2_backup_bucket" {
  value = var.enable_r2_backup_bucket ? cloudflare_r2_bucket.backups[0].name : ""
}
