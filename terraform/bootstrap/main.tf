# One-time bootstrap. Run it ONCE from your own machine with an AWS admin login (not from the workflow):
#
#   cd terraform/bootstrap
#   terraform init
#   terraform apply -var="github_repo=OneEngine-studio/infra-railbound"
#
# It creates the S3 bucket that holds the Terraform state of the cluster, and an IAM role that the GitHub Actions
# workflow assumes through OpenID Connect (no AWS access keys are stored in GitHub). The state of this bootstrap
# itself stays in a local file (terraform.tfstate, ignored by git); keep it, or import the resources if you lose it.
#
# It does not use AWS Organizations, Control Tower or IAM Identity Center (those turn a Free Plan account into a paid one).

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "github_repo" {
  description = "owner/name of the repository that runs the workflow."
  type        = string
  default     = "OneEngine-studio/infra-railbound"
}

variable "name" {
  type    = string
  default = "railbound"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "railbound"
      ManagedBy = "terraform-bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}

# ---- Terraform state bucket ----------------------------------------------------------------------------------------

resource "aws_s3_bucket" "state" {
  bucket = "${var.name}-tfstate-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ---- GitHub Actions role (OIDC) ------------------------------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # only workflows of this repository
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repo}:*"]
    }
  }
}

resource "aws_iam_role" "github" {
  name                 = "${var.name}-github-deploy"
  assume_role_policy   = data.aws_iam_policy_document.github_trust.json
  max_session_duration = 7200
}

# Permissions of the workflow: build the VPC and EC2 nodes, the node role, and use the state bucket. If a "terraform apply" is refused with AccessDenied,
# add the missing action here and run this bootstrap again.
data "aws_iam_policy_document" "github_permissions" {
  statement {
    sid       = "Compute"
    actions   = ["ec2:*"]
    resources = ["*"]
  }

  statement {
    sid = "NodeRole"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole", "iam:UpdateAssumeRolePolicy",
      "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:ListAttachedRolePolicies",
      "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:GetRolePolicy", "iam:ListRolePolicies",
      "iam:CreateInstanceProfile", "iam:DeleteInstanceProfile", "iam:GetInstanceProfile", "iam:TagInstanceProfile",
      "iam:AddRoleToInstanceProfile", "iam:RemoveRoleFromInstanceProfile", "iam:ListInstanceProfilesForRole",
      "iam:PassRole",
    ]
    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.name}-node",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:instance-profile/${var.name}-node",
    ]
  }

  statement {
    sid       = "ReadManagedPolicy"
    actions   = ["iam:GetPolicy", "iam:GetPolicyVersion"]
    resources = ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]
  }

  statement {
    sid       = "AmiLookup"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${var.region}::parameter/aws/service/canonical/*"]
  }

  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "StateObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid       = "WhoAmI"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github" {
  name   = "railbound-deploy"
  role   = aws_iam_role.github.id
  policy = data.aws_iam_policy_document.github_permissions.json
}

# ---- what to put into GitHub ---------------------------------------------------------------------------------------

output "github_variables" {
  description = "Create these as repository VARIABLES (Settings > Secrets and variables > Actions > Variables)."
  value = {
    AWS_REGION      = var.region
    AWS_ROLE_ARN    = aws_iam_role.github.arn
    TF_STATE_BUCKET = aws_s3_bucket.state.id
  }
}
