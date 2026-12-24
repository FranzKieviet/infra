terraform {
  # Same state bucket as the API repos. The key is supplied at init:
  #   terraform init -backend-config="key=auth/<aws_region>/terraform.tfstate"
  backend "s3" {
    bucket         = "franzkieviet-infra-terraform"
    region         = "us-west-2"
    dynamodb_table = "franzkieviet-infra-terraform"
    encrypt        = true
  }
}
