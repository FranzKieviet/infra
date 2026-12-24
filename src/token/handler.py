"""OAuth2-style token endpoint backed by Cognito.

POST /oauth2/token
  grant_type=password       username, password
  grant_type=refresh_token  refresh_token

The body may be form-encoded (the OAuth2 standard) or JSON. Cognito's own hosted
/oauth2/token endpoint does not support the password grant, so this Lambda exchanges
the credentials through InitiateAuth and returns the tokens in the standard OAuth2 shape.
The access token carries the user's groups in the "cognito:groups" claim.
"""

import base64
import json
import os
from urllib.parse import parse_qs

import boto3

CLIENT_ID = os.environ["COGNITO_CLIENT_ID"]

cognito = boto3.client("cognito-idp")


def handler(event, _context):
    try:
        params = _parse_body(event)
    except ValueError:
        return _error(400, "invalid_request", "Body must be form-encoded or JSON.")

    grant_type = params.get("grant_type")

    if grant_type == "password":
        username, password = params.get("username"), params.get("password")
        if not username or not password:
            return _error(400, "invalid_request", "username and password are required.")
        flow, auth_params = "USER_PASSWORD_AUTH", {"USERNAME": username, "PASSWORD": password}
    elif grant_type == "refresh_token":
        refresh_token = params.get("refresh_token")
        if not refresh_token:
            return _error(400, "invalid_request", "refresh_token is required.")
        flow, auth_params = "REFRESH_TOKEN_AUTH", {"REFRESH_TOKEN": refresh_token}
    else:
        return _error(400, "unsupported_grant_type", "grant_type must be password or refresh_token.")

    try:
        result = cognito.initiate_auth(ClientId=CLIENT_ID, AuthFlow=flow, AuthParameters=auth_params)
    except (cognito.exceptions.NotAuthorizedException, cognito.exceptions.UserNotFoundException):
        return _error(400, "invalid_grant", "Invalid credentials.")
    except cognito.exceptions.PasswordResetRequiredException:
        return _error(400, "invalid_grant", "Password reset required.")
    except cognito.exceptions.UserNotConfirmedException:
        return _error(400, "invalid_grant", "User is not confirmed.")
    except cognito.exceptions.TooManyRequestsException:
        return _error(429, "temporarily_unavailable", "Too many requests.")

    # A challenge (e.g. NEW_PASSWORD_REQUIRED for a user created without a permanent
    # password) means no tokens were issued. Set a permanent password with the CLI.
    if "ChallengeName" in result:
        return _error(400, "invalid_grant", f"Login requires challenge {result['ChallengeName']}.")

    tokens = result["AuthenticationResult"]
    body = {
        "access_token": tokens["AccessToken"],
        "id_token": tokens["IdToken"],
        "token_type": tokens["TokenType"],
        "expires_in": tokens["ExpiresIn"],
    }
    # Cognito returns a refresh token only for the password grant
    if "RefreshToken" in tokens:
        body["refresh_token"] = tokens["RefreshToken"]

    return _response(200, body)


def _parse_body(event):
    raw = event.get("body") or ""
    if event.get("isBase64Encoded"):
        raw = base64.b64decode(raw).decode("utf-8")
    if not raw:
        return {}

    headers = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    if "application/json" in headers.get("content-type", ""):
        parsed = json.loads(raw)
        if not isinstance(parsed, dict):
            raise ValueError("JSON body must be an object")
        return parsed

    return {k: v[0] for k, v in parse_qs(raw).items()}


def _error(status, error, description):
    return _response(status, {"error": error, "error_description": description})


def _response(status, body):
    return {
        "statusCode": status,
        # RFC 6749 section 5.1: token responses must not be cached
        "headers": {"Content-Type": "application/json", "Cache-Control": "no-store", "Pragma": "no-cache"},
        "body": json.dumps(body),
    }
