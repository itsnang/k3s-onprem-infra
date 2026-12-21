variable "project" {
  description = "Short slug used for resource naming and storage bucket prefixes"
  type        = string
  default     = "app"
}

variable "env" {
  description = "Environment name (e.g. prod, staging)"
  type        = string
  default     = "prod"
}

variable "cloudflare_account_id" {
  description = "Cloudflare Account ID"
  type        = string
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID for var.domain"
  type        = string
}

variable "domain" {
  description = "Root domain managed in Cloudflare"
  type        = string
}

variable "admin_subdomain" {
  description = "Subdomain for the web portal"
  type        = string
  default     = "admin"
}

variable "api_subdomain" {
  description = "Subdomain exposing /api/v1/public/*"
  type        = string
  default     = "api"
}

variable "media_subdomain" {
  description = "Subdomain routed to MinIO object storage"
  type        = string
  default     = "media"
}

variable "gateway_service_url" {
  description = "In-cluster NGINX Gateway HTTP service URL (defaults to app-gateway-nginx in <project>-<env>)"
  type        = string
  default     = ""
}

variable "enable_zero_trust_access" {
  description = "Gate admin_subdomain behind Cloudflare Access email domain policy"
  type        = bool
  default     = true
}

variable "allowed_email_domain" {
  description = "Email domain allowed by Cloudflare Access (defaults to var.domain)"
  type        = string
  default     = ""
}

variable "enable_r2_backup_bucket" {
  description = "Provision an R2 bucket for encrypted backups"
  type        = bool
  default     = true
}

variable "r2_location" {
  description = "R2 bucket location hint"
  type        = string
  default     = "APAC"
}
