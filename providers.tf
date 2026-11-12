provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "Railbound"
      Environment = var.environment
      ManagedBy   = "Terraform"
      Repository  = "infra-railbound"
    }
  }
}
