# One Cognito group per API. A user can call an API only if they belong to its group,
# which shows up in the "cognito:groups" claim of their access token.
#
# To add an API: add an entry here and push. To grant a user access, add them to the
# group (see README.md). The key is the group name the API checks for.
locals {
  api_groups = {
    busable         = "Can call the Busable API"
    "busable-admin" = "Can call the Busable API's admin endpoints (also needs busable)"
    template        = "Can call the Template API"
  }
}

resource "aws_cognito_user_group" "api" {
  for_each = local.api_groups

  user_pool_id = aws_cognito_user_pool.main.id
  name         = each.key
  description  = each.value
}
