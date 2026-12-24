output "token_url" {
  description = "POST here to get a token"
  value       = local.ssm_parameters["token-url"]
}

output "user_pool_id" {
  value = aws_cognito_user_pool.main.id
}

output "client_id" {
  description = "APIs accept only access tokens whose client_id claim matches this"
  value       = aws_cognito_user_pool_client.api.id
}

output "issuer" {
  description = "APIs validate tokens against this issuer (its JWKS is at <issuer>/.well-known/jwks.json)"
  value       = local.issuer
}

output "groups" {
  value = keys(local.api_groups)
}
