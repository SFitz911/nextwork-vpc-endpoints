terraform {
  required_version = ">= 1.5"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.70" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
    archive = { source = "hashicorp/archive", version = "~> 2.6" }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

# When set (e.g. http://127.0.0.1:5005), every AWS API call goes to a local moto mock
# instead of real AWS. Leave empty to deploy to a real account.
# Every resource is tagged Project=<this> so it can be found (and proven gone) after teardown.
variable "project_tag" {
  type    = string
  default = "nextwork-vpc-endpoints"
}

variable "mock_endpoint" {
  type    = string
  default = ""
}

locals {
  mock = var.mock_endpoint != ""
  services = ["ec2", "s3", "iam", "sts", "logs", "cloudwatch", "dynamodb", "lambda", "apigateway",
  "cloudfront", "rds", "sns", "budgets", "lexv2models", "kms"]
}

provider "aws" {
  region                      = var.region
  access_key                  = local.mock ? "mock" : null
  secret_key                  = local.mock ? "mock" : null
  skip_credentials_validation = local.mock
  skip_requesting_account_id  = local.mock
  skip_metadata_api_check     = local.mock
  s3_use_path_style           = local.mock

  dynamic "endpoints" {
    for_each = local.mock ? [1] : []
    content {
      ec2         = var.mock_endpoint
      s3          = var.mock_endpoint
      iam         = var.mock_endpoint
      sts         = var.mock_endpoint
      cloudwatch  = var.mock_endpoint
      logs        = var.mock_endpoint
      dynamodb    = var.mock_endpoint
      lambda      = var.mock_endpoint
      apigateway  = var.mock_endpoint
      cloudfront  = var.mock_endpoint
      rds         = var.mock_endpoint
      sns         = var.mock_endpoint
      budgets     = var.mock_endpoint
      lexv2models = var.mock_endpoint
      kms         = var.mock_endpoint
    }
  }

  default_tags {
    tags = { Project = var.project_tag }
  }
}
