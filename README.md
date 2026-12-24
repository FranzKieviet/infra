# franzkieviet-infra: shared auth

Shared sign-in for all of my APIs. It deploys a Cognito user pool, one group per API, and an
OAuth2 token endpoint. A user gets a 60 minute access token, and an API accepts the token only
if the user belongs to that API's group.

| Branch   | Environment | Region    |
|----------|-------------|-----------|
| `master` | prod        | us-west-2 |
| `dev`    | dev         | us-east-1 |

Pushing to either branch runs `.github/workflows/deploy.yml`, which applies `terraform/`.

`.github/workflows/infra.yml` is separate: it's a reusable template workflow that other repos
call. It doesn't deploy this repo, and the auth deploy doesn't use it.
State is stored in `s3://franzkieviet-infra-terraform/auth/<region>/terraform.tfstate`.

## How it works

```
client ──POST /oauth2/token──▶ API Gateway ──▶ token Lambda ──InitiateAuth──▶ Cognito
       ◀── access_token (60 min, includes cognito:groups) ──────────────────────┘

client ──Authorization: Bearer <access_token>──▶ busable API
                                                  checks signature, issuer, client_id,
                                                  and that cognito:groups contains "busable"
```

- **Nobody can sign up.** Self sign-up is disabled, so only users you create can get a token.
- **Groups are permissions.** Each API checks for its own group in the `cognito:groups` claim.
- **Tokens expire after 60 minutes.** The password grant also returns a refresh token (valid
  for 30 days) for getting new access tokens without the password.

## What gets created

| File | Resources |
|------|-----------|
| `terraform/cognito.tf`   | User pool (admin-only sign-up) and the app client (60 minute tokens) |
| `terraform/groups.tf`    | One group per API. **Edit this file to add an API.** |
| `terraform/token_api.tf` | `POST /oauth2/token` on API Gateway, backed by `src/token/handler.py` |
| `terraform/ssm.tf`       | SSM parameters under `/auth/*` that the API repos read |

## Adding an API

Add an entry to `api_groups` in `terraform/groups.tf` and push:

```hcl
api_groups = {
  busable  = "Can call the Busable API"
  template = "Can call the Template API"
  photos   = "Can call the Photo Highlight API"   # new
}
```

## Managing users

Users are created with the AWS CLI rather than Terraform, so passwords never end up in
Terraform state. Use `--region us-east-1` for dev.

```bash
REGION=us-west-2
POOL=$(aws ssm get-parameter --region $REGION --name /auth/user-pool-id --query Parameter.Value --output text)
EMAIL=someone@example.com

# Create the user, with no welcome email
aws cognito-idp admin-create-user --region $REGION --user-pool-id $POOL --username $EMAIL \
  --user-attributes Name=email,Value=$EMAIL Name=email_verified,Value=true \
  --message-action SUPPRESS

# Set a permanent password (12+ characters, with upper case, lower case and a number)
aws cognito-idp admin-set-user-password --region $REGION --user-pool-id $POOL --username $EMAIL \
  --password 'Choose-A-Strong-Passw0rd' --permanent

# Grant access to an API
aws cognito-idp admin-add-user-to-group --region $REGION --user-pool-id $POOL --username $EMAIL --group-name busable

# Revoke access
aws cognito-idp admin-remove-user-from-group --region $REGION --user-pool-id $POOL --username $EMAIL --group-name busable

# See who has access
aws cognito-idp list-users-in-group --region $REGION --user-pool-id $POOL --group-name busable
```

Group changes apply to the **next** token the user gets. A token already issued keeps its groups
until it expires (at most 60 minutes). To cut someone off immediately, also run
`aws cognito-idp admin-user-global-sign-out`, which revokes their refresh tokens, or
`admin-disable-user`.

## Getting a token

```bash
TOKEN_URL=$(aws ssm get-parameter --region us-west-2 --name /auth/token-url --query Parameter.Value --output text)

curl -s -X POST "$TOKEN_URL" \
  -d grant_type=password \
  --data-urlencode username=someone@example.com \
  --data-urlencode 'password=Choose-A-Strong-Passw0rd'
```

```json
{
  "access_token": "eyJ...",
  "id_token": "eyJ...",
  "refresh_token": "eyJ...",
  "token_type": "Bearer",
  "expires_in": 3600
}
```

The decoded access token looks like this:

```json
{
  "sub": "…",
  "cognito:groups": ["busable", "template"],
  "iss": "https://cognito-idp.us-west-2.amazonaws.com/us-west-2_XXXX",
  "client_id": "…",
  "token_use": "access",
  "exp": 1766530000
}
```

To refresh: `-d grant_type=refresh_token -d refresh_token=...`. JSON bodies work too.

Errors follow RFC 6749: `400 {"error": "invalid_grant"}` for bad credentials,
`unsupported_grant_type`, `invalid_request`. The endpoint is throttled to 5 requests per second.

## Protecting an API

An API must check four things on every request:

1. The signature is valid against the JWKS at `<issuer>/.well-known/jwks.json`.
2. `iss` is the issuer.
3. `token_use` is `access` and `client_id` is the app client ID.
4. `cognito:groups` contains the API's group.

**Terraform (API repo):** read the settings for the stack's region and pass them to the Lambda.

```hcl
data "aws_ssm_parameter" "auth_issuer"    { name = "/auth/issuer" }
data "aws_ssm_parameter" "auth_client_id" { name = "/auth/client-id" }

# in aws_lambda_function.api environment.variables:
Auth__Issuer   = data.aws_ssm_parameter.auth_issuer.value
Auth__ClientId = data.aws_ssm_parameter.auth_client_id.value
Auth__Group    = "busable"
```

**.NET** (`dotnet add package Microsoft.AspNetCore.Authentication.JwtBearer`):

```csharp
builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(o =>
    {
        o.Authority = builder.Configuration["Auth:Issuer"];   // fetches the JWKS
        o.MapInboundClaims = false;                           // keep "cognito:groups" as-is
        o.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateAudience = false, // Cognito access tokens have no "aud"; client_id is checked below
        };
    });

builder.Services.AddAuthorization(o =>
{
    // Every endpoint requires a valid token from my client with the API's group
    o.FallbackPolicy = new AuthorizationPolicyBuilder()
        .RequireAuthenticatedUser()
        .RequireClaim("token_use", "access")
        .RequireClaim("client_id", builder.Configuration["Auth:ClientId"]!)
        .RequireClaim("cognito:groups", builder.Configuration["Auth:Group"]!)
        .Build();
});

// ...
app.UseAuthentication();
app.UseAuthorization();
```

Mark any public endpoint, such as a health check, with `[AllowAnonymous]`.

## Deploy prerequisites

- Repository secrets `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`.
- That IAM user needs permissions for Cognito (`cognito-idp:*`), API Gateway, Lambda, IAM roles,
  CloudWatch Logs, SSM parameters, and the S3/DynamoDB state backend.
- The prod user pool has deletion protection on. To destroy it, first set
  `deletion_protection` to `INACTIVE` in `terraform/cognito.tf` and apply.
