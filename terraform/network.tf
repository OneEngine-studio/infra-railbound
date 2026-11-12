data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  az = "${var.region}${var.availability_zone_suffix}"
}

# One public subnet, no NAT gateway (a NAT gateway alone would cost more than the whole credit budget allows).
# The nodes get a public IPv4 address from AWS; it is only billed while the instance is running.

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.name}-vpc" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "${var.name}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = true

  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# ---- security group ------------------------------------------------------------------------------------------------

resource "aws_security_group" "nodes" {
  name        = "${var.name}-nodes"
  description = "Railbound k3s nodes"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "${var.name}-nodes" }
}

# Node to node: k3s API, flannel VXLAN, kubelet, Agones, everything between the three nodes.
resource "aws_vpc_security_group_ingress_rule" "self" {
  security_group_id            = aws_security_group.nodes.id
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
  description                  = "all traffic between the nodes"
}

# The players: UDP game ports of the Agones game servers (Agones picks a port from this range for every server).
resource "aws_vpc_security_group_ingress_rule" "game" {
  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = var.game_port_min
  to_port           = var.game_port_max
  description       = "Agones game servers (Netcode over UDP)"
}

# SSH Access (Port 22) to cluster nodes
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  description       = "SSH access to nodes"
}

# Argo CD Web UI NodePort (Port 30443)
resource "aws_vpc_security_group_ingress_rule" "argocd_https" {
  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 30443
  to_port           = 30443
  description       = "Argo CD HTTPS NodePort"
}

# Optional: kubectl from your own machine.
resource "aws_vpc_security_group_ingress_rule" "kube_api" {
  for_each = toset(var.admin_cidrs)

  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 6443
  to_port           = 6443
  description       = "Kubernetes API (admin)"
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "outbound: image pulls, package installs, Cloudflare tunnel, AWS APIs"
}
