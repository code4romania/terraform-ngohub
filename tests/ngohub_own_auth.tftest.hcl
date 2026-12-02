# Plans the configuration with mocked providers (no AWS access, no state) and checks what the
# NGO Hub own-login switch (ngohub_own_auth_enabled, T1) and VIC's login with NGO Hub
# (vic_ngohub_login_enabled, T2) do. Runs on the same Terraform as the workspace (1.9.8; no
# override_during, which needs 1.11), e.g. in Docker:
#   terraform init -backend=false && terraform test

mock_provider "aws" {

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-west-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [
        { domain_name = "ngohub.test", resource_record_name = "_a.ngohub.test", resource_record_type = "CNAME", resource_record_value = "_a.acm" },
      ]
    }
  }
  mock_resource "aws_sesv2_email_identity" {
    defaults = {
      arn                     = "arn:aws:ses:eu-west-1:123456789012:identity/ngohub.test"
      dkim_signing_attributes = [{ tokens = ["t1", "t2", "t3"] }]
    }
  }

  mock_data "aws_availability_zones" {
    defaults = { names = ["eu-west-1a", "eu-west-1b", "eu-west-1c"], zone_ids = ["euw1-az1", "euw1-az2", "euw1-az3"] }
  }
  mock_data "aws_ecr_repository" {
    defaults = { repository_url = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/repo" }
  }
  mock_resource "aws_sesv2_configuration_set" {
    defaults = { arn = "arn:aws:ses:eu-west-1:123456789012:configuration-set/main" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_region" {
    defaults = { name = "eu-west-1", region = "eu-west-1" }
  }
}

mock_provider "aws" {
  alias = "acm"
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-west-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [
        { domain_name = "ngohub.test", resource_record_name = "_a.ngohub.test", resource_record_type = "CNAME", resource_record_value = "_a.acm" },
      ]
    }
  }
}

mock_provider "archive" {
}

override_resource {
  target = aws_sesv2_email_identity.main
  values = {
    arn                     = "arn:aws:ses:eu-west-1:123456789012:identity/ngohub.test"
    email_identity          = "ngohub.test"
    dkim_signing_attributes = [{ tokens = ["t1", "t2", "t3"] }]
  }
}

override_data {
  target = data.aws_iam_policy_document.ngohub_s3_private_policy
  values = { json = "{}" }
}

override_data {
  target = data.aws_iam_policy_document.ngohub_s3_public_policy
  values = { json = "{}" }
}

override_data {
  target = data.aws_iam_policy_document.vic_s3_private_policy
  values = { json = "{}" }
}

override_data {
  target = data.aws_iam_policy_document.vic_s3_public_policy
  values = { json = "{}" }
}

variables {
  environment                          = "production"
  root_domain                          = "ngohub.test"
  bastion_public_key                   = "ssh-ed25519 AAAA test"
  ngohub_hmac_api_key                  = "x"
  ngohub_hmac_secret_key               = "x"
  ngohub_hmac_encryption_key           = "x"
  github_access_token                  = "x"
  expo_push_notifications_access_token = "x"
  vic_jwt_private_key                  = "x"
  vic_jwt_public_key                   = "x"
  vic_jwt_key_id                       = "x"
  vic_auth_token_key                   = "x"
  vic_google_client_ids                = "x"
  vic_google_web_client_id             = "x"
  vic_apple_services_id                = "x"
  vic_apple_team_id                    = "x"
  vic_apple_key_id                     = "x"
  vic_apple_private_key                = "x"

  # The switch on with every key: production must still ignore it.
  ngohub_own_auth_enabled = true
  ngohub_jwt_private_key  = "k"
  ngohub_jwt_public_key   = "k"
  ngohub_jwt_key_id       = "k"
  ngohub_auth_token_key   = "k"
  ngohub_oidc_jwks        = "k"
  ngohub_oidc_cookie_keys = "k"

  vic_ngohub_login_enabled = true
  vic_ngohub_client_secret = "s"
}

run "production_ignores_the_switch" {
  command = plan

  plan_options {
    # Only what the switch touches: SES DKIM, ACM validation and S3 policies cannot be planned on mocks.
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  assert {
    condition     = !local.ngohub_own_auth && length(aws_secretsmanager_secret.ngohub_auth) == 0
    error_message = "the switch took effect in production"
  }
  assert {
    condition     = local.ngohub_own_auth_environment == [] && local.ngohub_own_auth_secrets == []
    error_message = "no own-auth settings in production"
  }
  assert {
    condition     = local.ngohub.backend.image.tag == "2.0.3"
    error_message = "production keeps the pinned NGO Hub image"
  }
  assert {
    condition     = !local.vic_ngohub_login && local.vic_ngohub_environment == [] && local.vic_ngohub_secrets == []
    error_message = "no NGO Hub login settings for VIC in production"
  }
  assert {
    condition     = !can(jsondecode(aws_secretsmanager_secret_version.vic_auth.secret_string).ngohub_oidc_client_secret)
    error_message = "production's vic_auth secret must not get the NGO Hub key"
  }
}

run "staging_with_the_switch_off_is_unchanged" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment              = "staging"
    ngohub_own_auth_enabled  = false
    vic_ngohub_login_enabled = false
  }

  assert {
    condition     = length(aws_secretsmanager_secret.ngohub_auth) == 0
    error_message = "an NGO Hub auth secret with the switch off"
  }
  assert {
    condition     = local.ngohub_own_auth_environment == [] && local.ngohub_own_auth_secrets == []
    error_message = "settings added with the switch off"
  }
  assert {
    condition     = local.vic_ngohub_environment == [] && local.vic_ngohub_secrets == []
    error_message = "VIC settings added with the switch off"
  }
}

run "staging_own_auth" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment = "staging"
  }

  assert {
    condition     = length(aws_secretsmanager_secret.ngohub_auth) == 1 && length(local.ngohub_own_auth_secrets) == 5
    error_message = "the NGO Hub auth secret and its five keys"
  }
  assert {
    condition     = [for e in local.ngohub_own_auth_environment : e.value if e.name == "OIDC_ISSUER"][0] == "https://id-staging.ngohub.test"
    error_message = "the issuer is id-staging.<root>"
  }
  assert {
    condition     = [for e in local.ngohub_own_auth_environment : e.value if e.name == "OIDC_INTERACTION_URL"][0] == "https://app-staging.ngohub.test/interaction"
    error_message = "the interaction page is on the staging SPA"
  }
}

run "staging_own_auth_refuses_missing_keys" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment             = "staging"
    ngohub_oidc_cookie_keys = ""
  }

  expect_failures = [aws_secretsmanager_secret_version.ngohub_auth]
}

run "staging_vic_login_needs_own_auth" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment             = "staging"
    ngohub_own_auth_enabled = false
  }

  assert {
    condition     = !local.vic_ngohub_login && local.vic_ngohub_environment == []
    error_message = "VIC's NGO Hub login without NGO Hub's own login"
  }
}

run "staging_vic_login" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment = "staging"
  }

  assert {
    condition     = [for e in local.vic_ngohub_environment : e.value if e.name == "NGOHUB_ISSUER"][0] == "https://id-staging.ngohub.test"
    error_message = "VIC uses NGO Hub's staging issuer"
  }
  assert {
    condition     = [for e in local.vic_ngohub_environment : e.value if e.name == "NGOHUB_REDIRECT_URI"][0] == "https://vic-staging.ngohub.test/login/ngohub/callback"
    error_message = "VIC's redirect URI"
  }
  assert {
    condition     = [for e in local.vic_ngohub_environment : e.value if e.name == "NGOHUB_CLIENT_ID"][0] == "vic"
    error_message = "VIC's client id"
  }
  assert {
    condition     = length(local.vic_ngohub_secrets) == 1 && local.vic_ngohub_secrets[0].name == "NGOHUB_CLIENT_SECRET"
    error_message = "the client secret reaches VIC's task"
  }
}

run "staging_vic_login_refuses_missing_secret" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment              = "staging"
    vic_ngohub_client_secret = ""
  }

  expect_failures = [aws_secretsmanager_secret_version.vic_auth]
}

run "production_own_auth_refuses_the_cognito_only_release" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    ngohub_production_own_auth_enabled = true
  }

  # production still runs 2.0.3 in locals.tf
  expect_failures = [aws_secretsmanager_secret_version.ngohub_auth]
}

run "production_vic_login_refuses_vic_1" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    ngohub_production_own_auth_enabled  = true
    vic_production_ngohub_login_enabled = true
  }

  # production runs NGO Hub 2.0.3 and VIC 1.1.0
  expect_failures = [aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth]
}

run "staging_auth_token_key_rotation" {
  command = plan

  plan_options {
    target = [
      aws_secretsmanager_secret_version.ngohub_auth, aws_secretsmanager_secret_version.vic_auth,
      module.ngohub_frontend, module.ngohub_backend, module.vic_frontend, module.vic_backend,
    ]
  }

  variables {
    environment                    = "staging"
    ngohub_auth_token_key_previous = "old"
  }

  assert {
    condition     = length(local.ngohub_own_auth_secrets) == 6 && contains([for e in local.ngohub_own_auth_secrets : e.name], "AUTH_TOKEN_KEY_PREVIOUS")
    error_message = "AUTH_TOKEN_KEY_PREVIOUS while rotating"
  }
  assert {
    condition     = [for e in local.ngohub_own_auth_environment : e.value if e.name == "OIDC_ALLOW_LOCALHOST_REDIRECTS"][0] == "true"
    error_message = "staging allows VIC's local development client"
  }
}
