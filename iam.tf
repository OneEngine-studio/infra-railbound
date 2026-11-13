# ==============================================================================
# Node IAM role: lets the cluster write its CockroachDB backups to S3 (no keys stored anywhere)
# ==============================================================================
# CockroachDB runs `BACKUP ... INTO 's3://...?AUTH=implicit'`; with AUTH=implicit it uses the credentials of the node it runs on.
#
# The bucket itself is NOT created here. The workflow creates it with the AWS CLI if it is missing (like the state bucket), so
# `terraform destroy` can never delete the backups, which are exactly what you need after a destroy. The nodes may write and
# read backups but not delete them, so a compromised node cannot wipe them (old backups expire through the bucket lifecycle rule).

data "aws_caller_identity" "current" {}

locals {
  backup_bucket_name = "${var.project_name}-backups-${data.aws_caller_identity.current.account_id}-${var.aws_region}"
}

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.project_name}-${var.environment}-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

data "aws_iam_policy_document" "node_backups" {
  statement {
    sid       = "ListBackupBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${local.backup_bucket_name}"]
  }

  statement {
    sid       = "WriteAndReadBackups"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["arn:aws:s3:::${local.backup_bucket_name}/*"]
  }
}

resource "aws_iam_role_policy" "node_backups" {
  name   = "cockroachdb-backups"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node_backups.json
}

resource "aws_iam_instance_profile" "node" {
  name = "${var.project_name}-${var.environment}-node"
  role = aws_iam_role.node.name
}
