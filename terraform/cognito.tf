resource "aws_cognito_user_pool" "main" {
  name = "${local.project}-users"

  # Nobody can sign themselves up: every user is created by an admin
  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  username_configuration {
    case_sensitive = false
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = false
    temporary_password_validity_days = 7
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  # Deleting the prod pool would delete every user and their group memberships
  deletion_protection = local.is_prod ? "ACTIVE" : "INACTIVE"
}

# The client the token endpoint signs users in through. Every API trusts tokens issued to it.
resource "aws_cognito_user_pool_client" "api" {
  name         = "${local.project}-api-client"
  user_pool_id = aws_cognito_user_pool.main.id

  generate_secret = false
  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]

  access_token_validity  = local.token_validity_minutes
  id_token_validity      = local.token_validity_minutes
  refresh_token_validity = local.refresh_validity_days

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }

  # A wrong username and a wrong password return the same error
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true
}
