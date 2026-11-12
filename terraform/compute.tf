# Ubuntu 24.04 LTS, x86_64 (the Unity dedicated server build is x86_64, so no Graviton / t4g here).
data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# Shared secret the workers use to join the server. It lives in the (encrypted) Terraform state and in the instance
# user data of the nodes, never in the repository.
resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

locals {
  # fixed private address of the server, so the workers can be configured at plan time
  server_private_ip = cidrhost(var.subnet_cidr, 10)

  prelude = templatefile("${path.module}/templates/prelude.sh.tftpl", {})

  template_vars = {
    prelude           = local.prelude
    k3s_token         = random_password.k3s_token.result
    k3s_channel       = var.k3s_channel
    k3s_version       = var.k3s_version
    server_private_ip = local.server_private_ip
  }
}

resource "aws_instance" "server" {
  ami                         = nonsensitive(data.aws_ssm_parameter.ubuntu_ami.value)
  instance_type               = var.server_instance_type
  subnet_id                   = aws_subnet.public.id
  private_ip                  = local.server_private_ip
  vpc_security_group_ids      = [aws_security_group.nodes.id]
  iam_instance_profile        = aws_iam_instance_profile.node.name
  associate_public_ip_address = true

  user_data                   = templatefile("${path.module}/templates/server.sh.tftpl", local.template_vars)
  user_data_replace_on_change = false # editing the bootstrap script must never rebuild a running node

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  tags = {
    Name = "${var.name}-server"
    Role = "server"
  }

  lifecycle {
    ignore_changes = [ami, user_data] # keep the cluster stable; replace nodes on purpose (taint), not by accident
  }
}

resource "aws_instance" "worker" {
  count = var.worker_count

  ami                         = nonsensitive(data.aws_ssm_parameter.ubuntu_ami.value)
  instance_type               = var.worker_instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.nodes.id]
  iam_instance_profile        = aws_iam_instance_profile.node.name
  associate_public_ip_address = true

  user_data                   = templatefile("${path.module}/templates/agent.sh.tftpl", local.template_vars)
  user_data_replace_on_change = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  tags = {
    Name = "${var.name}-worker-${count.index + 1}"
    Role = "worker"
  }

  lifecycle {
    ignore_changes = [ami, user_data]
  }

  depends_on = [aws_instance.server]
}
