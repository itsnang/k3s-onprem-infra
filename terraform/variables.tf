variable "project" {
  description = "Short slug used for resource naming and storage bucket prefixes"
  type        = string
  default     = "app"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.project))
    error_message = "project must contain only lowercase letters, numbers, and hyphens."
  }
}

variable "env" {
  description = "Environment name (dev, uat, prod)"
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["dev", "uat", "prod"], var.env)
    error_message = "env must be one of: dev, uat, prod."
  }
}

variable "cloudflare_account_id" {
  description = "Cloudflare Account ID"
  type        = string

  validation {
    condition     = length(var.cloudflare_account_id) > 0 && var.cloudflare_account_id != "CHANGE_ME"
    error_message = "cloudflare_account_id must be set to a real Cloudflare Account ID."
  }
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID for var.domain"
  type        = string

  validation {
    condition     = length(var.cloudflare_zone_id) > 0 && var.cloudflare_zone_id != "CHANGE_ME"
    error_message = "cloudflare_zone_id must be set to a real Cloudflare Zone ID."
  }
}

variable "domain" {
  description = "Root domain managed in Cloudflare"
  type        = string

  validation {
    condition     = length(var.domain) > 0 && var.domain != "CHANGE_ME"
    error_message = "domain must be set to a valid domain name."
  }
}

variable "admin_subdomain" {
  description = "Subdomain for the web portal (defaults to admin in prod, <env>-admin otherwise)"
  type        = string
  default     = ""
}

variable "api_subdomain" {
  description = "Subdomain exposing /api/v1/public/* (defaults to api in prod, <env>-api otherwise)"
  type        = string
  default     = ""
}

variable "media_subdomain" {
  description = "Subdomain routed to MinIO object storage (defaults to media in prod, <env>-media otherwise)"
  type        = string
  default     = ""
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

  validation {
    condition     = contains(["WNAM", "ENAM", "WEUR", "EEUR", "APAC", "OC"], var.r2_location)
    error_message = "r2_location must be a valid Cloudflare R2 location hint (WNAM, ENAM, WEUR, EEUR, APAC, OC)."
  }
}

variable "expected_workspace" {
  description = "Expected Terraform workspace name (defaults to var.env)"
  type        = string
  default     = ""
}
