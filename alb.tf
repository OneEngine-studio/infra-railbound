# ==============================================================================
# AWS Application Load Balancer (ALB) for Railbound K3s Cluster (Optional)
# ==============================================================================

resource "aws_lb" "k3s_alb" {
  count              = var.enable_alb ? 1 : 0
  name               = "${var.project_name}-${var.environment}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb[0].id]
  subnets            = aws_subnet.public[*].id

  idle_timeout = 300

  enable_deletion_protection = false

  tags = {
    Name = "${var.project_name}-${var.environment}-alb"
  }
}

resource "aws_lb_target_group" "k3s_http" {
  count       = var.enable_alb ? 1 : 0
  name        = "${var.project_name}-${var.environment}-tg"
  port        = var.alb_ingress_port
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    enabled             = true
    path                = var.alb_health_check_path
    port                = tostring(var.alb_ingress_port)
    protocol            = "HTTP"
    matcher             = "200-404"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Name = "${var.project_name}-${var.environment}-tg"
  }
}

resource "aws_lb_listener" "http" {
  count             = var.enable_alb ? 1 : 0
  load_balancer_arn = aws_lb.k3s_alb[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.k3s_http[0].arn
  }
}

# Attach Master node to ALB Target Group
resource "aws_lb_target_group_attachment" "master" {
  count            = var.enable_alb ? 1 : 0
  target_group_arn = aws_lb_target_group.k3s_http[0].arn
  target_id        = aws_instance.k3s_master.id
  port             = var.alb_ingress_port
}

# Attach Worker nodes to ALB Target Group
resource "aws_lb_target_group_attachment" "workers" {
  count            = var.enable_alb ? var.worker_count : 0
  target_group_arn = aws_lb_target_group.k3s_http[0].arn
  target_id        = aws_instance.k3s_workers[count.index].id
  port             = var.alb_ingress_port
}
