# Published so the API repos can look up the auth settings for their region with
# data "aws_ssm_parameter" instead of hardcoding IDs. Prod and dev each live in their own region.
locals {
  issuer = "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.main.id}"

  ssm_parameters = {
    "user-pool-id" = aws_cognito_user_pool.main.id
    "client-id"    = aws_cognito_user_pool_client.api.id
    "issuer"       = local.issuer
    "jwks-url"     = "${local.issuer}/.well-known/jwks.json"
    "token-url"    = "${aws_apigatewayv2_api.auth.api_endpoint}/oauth2/token"
  }
}

resource "aws_ssm_parameter" "auth" {
  for_each = local.ssm_parameters

  name  = "/${local.project}/${each.key}"
  type  = "String"
  value = each.value
}
