mock_provider "cloudflare" {}
mock_provider "random" {}

variables {
  project               = "app"
  cloudflare_account_id = "0123456789abcdef0123456789abcdef"
  cloudflare_zone_id    = "fedcba9876543210fedcba9876543210"
  domain                = "example.com"
}

run "reject_placeholder_account_id" {
  command = plan

  variables {
    env                   = "dev"
    expected_workspace    = "default"
    cloudflare_account_id = "CHANGE_ME"
  }

  expect_failures = [
    var.cloudflare_account_id,
  ]
}

run "reject_invalid_env" {
  command = plan

  variables {
    env                = "qa"
    expected_workspace = "default"
  }

  expect_failures = [
    var.env,
  ]
}

run "reject_workspace_env_mismatch" {
  command = plan

  variables {
    env = "prod"
  }

  expect_failures = [
    random_id.tunnel_secret,
  ]
}

run "dev_derived_hostnames_and_bucket_root_route" {
  command = plan

  variables {
    env                     = "dev"
    expected_workspace      = "default"
    enable_r2_backup_bucket = false
  }

  assert {
    condition     = local.admin_fqdn == "dev-admin.example.com"
    error_message = "Expected dev admin FQDN to derive as dev-admin.example.com"
  }

  assert {
    condition     = local.api_fqdn == "dev-api.example.com"
    error_message = "Expected dev api FQDN to derive as dev-api.example.com"
  }

  assert {
    condition     = local.media_fqdn == "dev-media.example.com"
    error_message = "Expected dev media FQDN to derive as dev-media.example.com"
  }

  assert {
    condition     = local.gateway_service_url == "http://app-gateway-nginx.app-dev.svc.cluster.local:80"
    error_message = "Expected Gateway service URL to match app-gateway-nginx in app-dev"
  }

  assert {
    condition     = cloudflare_zero_trust_tunnel_cloudflared_config.k3s.config[0].ingress_rule[2].path == "^/app-(public|private)(/.*)?$"
    error_message = "Media tunnel regex must accept both bucket root and object paths"
  }
}

run "prod_derived_hostnames_and_r2_bucket" {
  command = plan

  variables {
    env                     = "prod"
    expected_workspace      = "default"
    enable_r2_backup_bucket = true
  }

  assert {
    condition     = local.admin_fqdn == "admin.example.com"
    error_message = "Expected prod admin FQDN to derive as admin.example.com"
  }

  assert {
    condition     = local.api_fqdn == "api.example.com"
    error_message = "Expected prod api FQDN to derive as api.example.com"
  }

  assert {
    condition     = local.media_fqdn == "media.example.com"
    error_message = "Expected prod media FQDN to derive as media.example.com"
  }

  assert {
    condition     = cloudflare_r2_bucket.backups[0].name == "app-prod-backups"
    error_message = "Expected R2 backup bucket name to match app-prod-backups"
  }
}
