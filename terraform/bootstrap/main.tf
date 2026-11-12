# One-time bootstrap. Run it ONCE from your own machine with an AWS admin login (not from the workflow):
#
#   cd terraform/bootstrap
#   terraform init
#   terraform apply -var="github_repo=OneEngine-studio/infra-railbound"
#
# It creates the S3 bucket that holds the Terraform state of the cluster, and two IAM roles that the GitHub Actions
# workflow assumes through OpenID Connect (no AWS access keys are stored in GitHub): a read-only role for pull request
# plans and a role that may apply changes, which only workflows on the main branch can assume. The state of this bootstrap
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

variable "apply_branch" {
  description = "The only branch whose workflows may change the infrastructure (apply, destroy, stop, start)."
  type        = string
  default     = "main"
}

locals {
  # Plan role: pull requests and any branch (read-only, so it is safe to hand out).
  plan_subjects = [
    "repo:${var.github_repo}:pull_request",
    "repo:${var.github_repo}:ref:refs/heads/*",
  ]

  # Apply role: only workflows that run on the apply branch.
  apply_subjects = ["repo:${var.github_repo}:ref:refs/heads/${var.apply_branch}"]
}

data "aws_iam_policy_document" "plan_trust" {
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

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.plan_subjects
    }
  }
}

data "aws_iam_policy_document" "apply_trust" {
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

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.apply_subjects
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = "${var.name}-github-plan"
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role" "apply" {
  name                 = "${var.name}-github-apply"
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

# ---- plan role: read-only ------------------------------------------------------------------------------------------
# `terraform plan` refreshes the existing resources, so it needs to read them; it cannot change anything.
data "aws_iam_policy_document" "plan_permissions" {
  statement {
    sid = "ReadInfrastructure"
    actions = [
      "ec2:Describe*",
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListRoleTags",
      "iam:GetInstanceProfile", "iam:ListInstanceProfilesForRole", "iam:ListInstanceProfileTags",
      "iam:GetPolicy", "iam:GetPolicyVersion",
    ]
    resources = ["*"]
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
    sid       = "StateRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "railbound-plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_permissions.json
}

# ---- apply role: builds and changes the infrastructure ---------------------------------------------------------------
# Build the VPC and EC2 nodes, the node role, and use the state bucket. If a "terraform apply" is refused with
# AccessDenied, add the missing action here and run this bootstrap again.
data "aws_iam_policy_document" "apply_permissions" {
  statement {
    sid       = "Compute"
    actions   = ["ec2:*"]
    resources = ["*"]
  }

  statement {
    sid = "NodeRole"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole", "iam:ListRoleTags",
      "iam:UpdateAssumeRolePolicy",
      "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:ListAttachedRolePolicies",
      "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:GetRolePolicy", "iam:ListRolePolicies",
      "iam:CreateInstanceProfile", "iam:DeleteInstanceProfile", "iam:GetInstanceProfile",
      "iam:TagInstanceProfile", "iam:UntagInstanceProfile", "iam:ListInstanceProfileTags",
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
}

resource "aws_iam_role_policy" "apply" {
  name   = "railbound-apply"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply_permissions.json
}

# ---- what to put into GitHub ---------------------------------------------------------------------------------------

output "github_variables" {
  description = "Create these as repository VARIABLES (Settings > Secrets and variables > Actions > Variables)."
  value = {
    AWS_REGION         = var.region
    AWS_PLAN_ROLE_ARN  = aws_iam_role.plan.arn
    AWS_APPLY_ROLE_ARN = aws_iam_role.apply.arn
    TF_STATE_BUCKET    = aws_s3_bucket.state.id
  }
}
