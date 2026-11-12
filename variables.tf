variable "aws_region" {
  description = "AWS region for infrastructure deployment"
  type        = string
  default     = "ap-south-1"
}

variable "environment" {
  description = "Environment identifier (e.g. dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "project_name" {
  description = "Project name prefix used for resource naming"
  type        = string
  default     = "railbound"
}

variable "vpc_cidr" {
  description = "CIDR block for the custom VPC"
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "List of CIDR blocks for public subnets"
  type        = list(string)
  default     = ["10.20.1.0/24", "10.20.2.0/24"]
}

variable "master_instance_type" {
  description = "EC2 instance type for the K3s master"
  type        = string
  default     = "c7i-flex.large"
}

variable "worker_instance_type" {
  description = "EC2 instance type for K3s workers (2 vCPU, 8GB RAM)"
  type        = string
  default     = "m7i-flex.large"
}

variable "master_root_volume_size" {
  description = "Size of root EBS volume in GB for Master node"
  type        = number
  default     = 30
}

variable "worker_root_volume_size" {
  description = "Size of root EBS volume in GB per Worker node"
  type        = number
  default     = 30
}

variable "worker_count" {
  description = "Number of K3s worker agent nodes"
  type        = number
  default     = 2
}

variable "allowed_ssh_cidr" {
  description = "CIDR block permitted to connect via SSH (port 22)"
  type        = string
  default     = "0.0.0.0/0"
}

variable "allowed_k8s_api_cidr" {
  description = "CIDR block permitted to access K3s API Server (port 6443)"
  type        = string
  default     = "0.0.0.0/0"
}

variable "game_port_min" {
  description = "Start of Agones UDP game server port range"
  type        = number
  default     = 7000
}

variable "game_port_max" {
  description = "End of Agones UDP game server port range"
  type        = number
  default     = 8000
}

variable "enable_alb" {
  description = "Whether to create an AWS Application Load Balancer (ALB)"
  type        = bool
  default     = false
}

variable "alb_ingress_port" {
  description = "Port on K3s nodes targeted by ALB"
  type        = number
  default     = 80
}

variable "alb_health_check_path" {
  description = "Health check path probed by ALB target group"
  type        = string
  default     = "/"
}

variable "custom_k3s_token" {
  description = "Optional pre-shared K3s cluster join token. If blank, a secure random token will be generated."
  type        = string
  default     = ""
  sensitive   = true
}
