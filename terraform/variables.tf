variable "aws_region" {
  description = "AWS region to deploy into: us-west-2 (prod) or us-east-1 (dev)"
  type        = string

  validation {
    condition     = contains(["us-west-2", "us-east-1"], var.aws_region)
    error_message = "aws_region must be us-west-2 (prod) or us-east-1 (dev)."
  }
}
