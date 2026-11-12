# ==============================================================================
# Security Groups & Firewall Rules for Railbound AWS K3s Cluster
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Application Load Balancer (ALB) Security Group (Optional)
# ------------------------------------------------------------------------------
resource "aws_security_group" "alb" {
  count       = var.enable_alb ? 1 : 0
  name        = "${var.project_name}-${var.environment}-alb-sg"
  description = "Security group for external Application Load Balancer"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Allow inbound HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Allow inbound HTTPS from internet"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound traffic from ALB to backend nodes"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-${var.environment}-alb-sg"
  }
}

# ------------------------------------------------------------------------------
# 2. K3s Cluster Nodes Security Group (Master & Workers)
# ------------------------------------------------------------------------------
resource "aws_security_group" "k3s_nodes" {
  name        = "${var.project_name}-${var.environment}-k3s-nodes-sg"
  description = "Security group for K3s 3-node cluster instances"
  vpc_id      = aws_vpc.main.id

  # Admin SSH Access
  ingress {
    description = "SSH administrative access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }

  # K3s Kubernetes API Server (port 6443)
  ingress {
    description = "Kubernetes API Server access"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = [var.allowed_k8s_api_cidr]
  }

  # Argo CD Web UI HTTPS NodePort (port 30443)
  ingress {
    description = "Argo CD Web UI HTTPS NodePort"
    from_port   = 30443
    to_port     = 30443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Agones UDP Game Server Ports (ports 7000-8000)
  ingress {
    description = "Agones UDP game servers"
    from_port   = var.game_port_min
    to_port     = var.game_port_max
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Ingress Traffic from ALB to K3s Traefik Ingress Controller (Port 80)
  dynamic "ingress" {
    for_each = var.enable_alb ? [1] : []
    content {
      description     = "HTTP traffic routed from ALB"
      from_port       = var.alb_ingress_port
      to_port         = var.alb_ingress_port
      protocol        = "tcp"
      security_groups = [aws_security_group.alb[0].id]
    }
  }

  # Ingress Traffic from ALB to NodePort Services (30000 - 32767)
  dynamic "ingress" {
    for_each = var.enable_alb ? [1] : []
    content {
      description     = "NodePort range forwarded from ALB"
      from_port       = 30000
      to_port         = 32767
      protocol        = "tcp"
      security_groups = [aws_security_group.alb[0].id]
    }
  }

  # Intra-Cluster Communication (All traffic between nodes in this SG & VPC)
  # Covers Flannel VXLAN (UDP 8472), Kubelet API (TCP 10250), SQLite/K3s server synchronization, API (TCP 6443)
  ingress {
    description = "Intra-cluster communication for pod overlay, flannel, and kubelet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
    cidr_blocks = [var.vpc_cidr]
  }

  # Allow all outbound traffic (updates, packages, image pulls)
  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-${var.environment}-k3s-nodes-sg"
  }
}
