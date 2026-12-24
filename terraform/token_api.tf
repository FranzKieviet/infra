# POST /oauth2/token: exchanges a username and password (or a refresh token) for a 60 minute token
data "archive_file" "token" {
  type        = "zip"
  source_dir  = "${path.module}/../src/token"
  output_path = "${path.module}/.build/token.zip"
  excludes    = ["__pycache__"]
}

resource "aws_lambda_function" "token" {
  function_name = "${local.project}-token"
  role          = aws_iam_role.token_lambda_role.arn

  runtime          = "python3.12"
  handler          = "handler.handler"
  filename         = data.archive_file.token.output_path
  source_code_hash = data.archive_file.token.output_base64sha256

  timeout     = 10
  memory_size = 256

  environment {
    variables = {
      COGNITO_CLIENT_ID = aws_cognito_user_pool_client.api.id
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.token_lambda_basic,
    aws_cloudwatch_log_group.token_logs,
  ]
}

resource "aws_cloudwatch_log_group" "token_logs" {
  name              = "/aws/lambda/${local.project}-token"
  retention_in_days = 7
}

# InitiateAuth is an unauthenticated Cognito API, so the Lambda needs only logging permissions
resource "aws_iam_role" "token_lambda_role" {
  name = "${local.project}-token-lambda-role-${local.global_suffix}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "token_lambda_basic" {
  role       = aws_iam_role.token_lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_apigatewayv2_api" "auth" {
  name          = "${local.project}-api"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = ["*"]
    allow_methods = ["POST"]
    allow_headers = ["content-type"]
  }
}

resource "aws_apigatewayv2_integration" "token" {
  api_id                 = aws_apigatewayv2_api.auth.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.token.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "token" {
  api_id    = aws_apigatewayv2_api.auth.id
  route_key = "POST /oauth2/token"
  target    = "integrations/${aws_apigatewayv2_integration.token.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.auth.id
  name        = "$default"
  auto_deploy = true

  # Slows down password guessing, on top of Cognito's own lockout
  default_route_settings {
    throttling_rate_limit  = 5
    throttling_burst_limit = 10
  }
}

resource "aws_lambda_permission" "allow_api_gateway" {
  statement_id  = "AllowApiGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.token.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.auth.execution_arn}/*/*"
}
