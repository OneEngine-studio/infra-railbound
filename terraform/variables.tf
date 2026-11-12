variable "region" {
  description = "AWS region. Mumbai is the closest to the players (UTC+5:30); Stockholm adds a lot of ping."
  type        = string
  default     = "ap-south-1"
}

variable "name" {
  description = "Name prefix of every resource."
  type        = string
  default     = "railbound"
}

variable "availability_zone_suffix" {
  description = "Availability zone letter inside the region (all nodes share one zone, so node traffic stays free)."
  type        = string
  default     = "a"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "subnet_cidr" {
  type    = string
  default = "10.20.1.0/24"
}

# ---- nodes ---------------------------------------------------------------------------------------------------------

variable "server_instance_type" {
  description = "k3s server (control plane + Nakama + Postgres + Agones controllers). Must be a Free Plan eligible type."
  type        = string
  default     = "c7i-flex.large"
}

variable "worker_instance_type" {
  description = "k3s agents that run the game servers. Must be a Free Plan eligible type and x86_64 (the Unity server build is x86)."
  type        = string
  default     = "c7i-flex.large"
}

variable "worker_count" {
  description = "Number of worker nodes. Every extra node costs credits whenever it is running."
  type        = number
  default     = 2
}

variable "root_volume_gb" {
  type    = number
  default = 30
}

# ---- kubernetes -----------------------------------------------------------------------------------------------

variable "k3s_channel" {
  description = "k3s release channel used when k3s_version is empty."
  type        = string
  default     = "stable"
}

variable "k3s_version" {
  description = "Pin an exact k3s version (for example v1.34.1+k3s1). Empty = latest of k3s_channel."
  type        = string
  default     = ""
}

# ---- game servers ---------------------------------------------------------------------------------------------

variable "game_port_min" {
  description = "First UDP port Agones may give to a game server. Agones defaults to 7000-8000; keep this range equal to the one in the GitOps repository."
  type        = number
  default     = 7000
}

variable "game_port_max" {
  description = "Last UDP port Agones may give to a game server."
  type        = number
  default     = 8000
}

# ---- access ----------------------------------------------------------------------------------------------------------

variable "ssh_public_key" {
  description = "Optional custom SSH public key. If empty, a new 4096-bit RSA key pair is automatically generated."
  type        = string
  default     = ""
}

variable "admin_cidrs" {
  description = "CIDR blocks that may reach the Kubernetes API (TCP 6443), for example [\"203.0.113.7/32\"]. Empty = nobody; use AWS Systems Manager (no SSH port is ever opened)."
  type        = list(string)
  default     = []
}
