variable "cloudflare_account_id" {
  description = "Cloudflare Account ID (from Cloudflare Dashboard URL or Workers & Pages sidebar)"
  type        = string
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID for your company domain (from Domain Overview -> API)"
  type        = string
}

variable "domain" {
  description = "Root company domain managed in Cloudflare (e.g. yourcompany.com)"
  type        = string
}

variable "env" {
  description = "Environment name (prod or uat)"
  type        = string
  default     = "prod"
}

variable "admin_subdomain" {
  description = "Subdomain for the TA Admin Next.js portal (e.g. admin or uat-admin)"
  type        = string
  default     = "admin"
}

variable "api_subdomain" {
  description = "Subdomain exposing ONLY /api/v1/public/* for the Cloudflare Workers landing page"
  type        = string
  default     = "api"
}

variable "media_subdomain" {
  description = "Subdomain cached by Cloudflare CDN for public MinIO media assets"
  type        = string
  default     = "media"
}

variable "traefik_service_url" {
  description = "Internal K3s Traefik service URL that cloudflared forwards traffic to"
  type        = string
  default     = "http://traefik.kube-system.svc.cluster.local:80"
}

variable "enable_zero_trust_access" {
  description = "Protect admin.<domain> with Cloudflare Zero Trust Access (email OTP restricted to company domain)"
  type        = bool
  default     = true
}

variable "allowed_email_domain" {
  description = "Company email domain permitted by Cloudflare Zero Trust Access (defaults to var.domain)"
  type        = string
  default     = ""
}

variable "enable_r2_backup_bucket" {
  description = "Create a Cloudflare R2 bucket for nightly encrypted off-site Postgres & MinIO backups (10 GB/mo free)"
  type        = bool
  default     = true
}

variable "r2_location" {
  description = "Cloudflare R2 region hint (APAC keeps backups near Cambodia/Singapore)"
  type        = string
  default     = "APAC"
}
