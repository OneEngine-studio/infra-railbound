# ==============================================================================
# Compute Resources: Railbound K3s 3-Node Cluster (1 Master + 2 Workers)
# Ubuntu 22.04 LTS; instance sizes set by master_instance_type / worker_instance_type
# ==============================================================================

# 1. Fetch Official Ubuntu 22.04 LTS AMI
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# 2. Automated TLS SSH Key Pair Generation
resource "tls_private_key" "ssh" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "generated_key" {
  key_name   = "${var.project_name}-${var.environment}-k3s-key"
  public_key = tls_private_key.ssh.public_key_openssh

  lifecycle {
    ignore_changes = [public_key]
  }
}

resource "local_file" "private_key" {
  content         = tls_private_key.ssh.private_key_pem
  filename        = "${path.module}/k3s-cluster.pem"
  file_permission = "0400"
}

resource "local_file" "public_key" {
  content         = tls_private_key.ssh.public_key_openssh
  filename        = "${path.module}/k3s-cluster.pub"
  file_permission = "0644"
}

# 3. K3s Pre-shared Cluster Join Token
resource "random_password" "k3s_token" {
  length  = 32
  special = false
}

locals {
  cluster_token = var.custom_k3s_token != "" ? var.custom_k3s_token : random_password.k3s_token.result
  alb_dns       = var.enable_alb ? aws_lb.k3s_alb[0].dns_name : ""
}

# ------------------------------------------------------------------------------
# 4. Master (Control Plane) Node - EC2 Instance
# ------------------------------------------------------------------------------
resource "aws_instance" "k3s_master" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.master_instance_type
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.k3s_nodes.id]
  key_name               = aws_key_pair.generated_key.key_name

  root_block_device {
    volume_size           = var.master_root_volume_size
    volume_type           = "gp3"
    delete_on_termination = true
    tags = {
      Name = "${var.project_name}-${var.environment}-master-root"
    }
  }

  user_data = templatefile("${path.module}/scripts/install_master.sh.tftpl", {
    k3s_token     = local.cluster_token
    alb_dns_name  = local.alb_dns
    instance_type = var.master_instance_type
    public_ip     = aws_eip.master.public_ip
  })

  user_data_replace_on_change = true

  # Pods reach the instance metadata (and so the IAM role credentials for the S3 backups) through one more network hop than the
  # node itself; with the default hop limit of 1 their requests are dropped.
  iam_instance_profile = aws_iam_instance_profile.node.name

  metadata_options {
    http_put_response_hop_limit = 2
  }

  # A running node must never be replaced by an ordinary apply: replacing it rebuilds k3s from scratch and loses everything
  # stored in the cluster (CockroachDB / Nakama data). A newer Ubuntu image or an edit of the bootstrap script would otherwise
  # trigger exactly that. To roll out a changed script or image on purpose, replace the node explicitly:
  #   terraform apply -replace=aws_instance.k3s_master
  lifecycle {
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "${var.project_name}-${var.environment}-master"
    Role = "k3s-master"
  }
}

# ------------------------------------------------------------------------------
# 5. Worker (Agent) Nodes - EC2 Instances (Multi-AZ Spread)
# ------------------------------------------------------------------------------
resource "aws_instance" "k3s_workers" {
  count                  = var.worker_count
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.worker_instance_type
  subnet_id              = aws_subnet.public[(count.index + 1) % length(aws_subnet.public)].id
  vpc_security_group_ids = [aws_security_group.k3s_nodes.id]
  key_name               = aws_key_pair.generated_key.key_name

  root_block_device {
    volume_size           = var.worker_root_volume_size
    volume_type           = "gp3"
    delete_on_termination = true
    tags = {
      Name = "${var.project_name}-${var.environment}-worker-${count.index + 1}-root"
    }
  }

  user_data = templatefile("${path.module}/scripts/install_worker.sh.tftpl", {
    master_private_ip = aws_instance.k3s_master.private_ip
    k3s_token         = local.cluster_token
    worker_index      = count.index + 1
    instance_type     = var.worker_instance_type
    public_ip         = aws_eip.workers[count.index].public_ip
  })

  user_data_replace_on_change = true

  # Pods reach the instance metadata (and so the IAM role credentials for the S3 backups) through one more network hop than the
  # node itself; with the default hop limit of 1 their requests are dropped.
  iam_instance_profile = aws_iam_instance_profile.node.name

  metadata_options {
    http_put_response_hop_limit = 2
  }

  # see the master: ordinary applies must not replace a running worker
  #   terraform apply -replace='aws_instance.k3s_workers[0]'
  lifecycle {
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "${var.project_name}-${var.environment}-worker-${count.index + 1}"
    Role = "k3s-worker"
  }

  depends_on = [aws_instance.k3s_master]
}
