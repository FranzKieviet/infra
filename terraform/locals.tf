locals {
  # Must match the "project" used for the state key in .github/workflows/deploy.yml
  project = "auth"

  is_prod = var.aws_region == "us-west-2"

  # Each region holds exactly one stack (us-west-2 = prod, us-east-1 = dev), so regional
  # resources need no suffix. IAM names are global, so they carry the region.
  global_suffix = var.aws_region

  # Tokens last 60 minutes; the refresh token lets a client get new ones without the password
  token_validity_minutes = 60
  refresh_validity_days  = 30
}
