# ==============================================================================
# Outputs for Railbound K3s 3-Node Cluster & AWS Infrastructure
# ==============================================================================

output "alb_dns_name" {
  description = "Public DNS hostname of the Application Load Balancer"
  value       = var.enable_alb ? aws_lb.k3s_alb[0].dns_name : "ALB disabled"
}

output "master_public_ip" {
  description = "Public IPv4 address of K3s Master (Control Plane) Node"
  value       = aws_instance.k3s_master.public_ip
}

output "master_private_ip" {
  description = "Private IPv4 address of K3s Master Node"
  value       = aws_instance.k3s_master.private_ip
}

output "worker_public_ips" {
  description = "Public IPv4 addresses of K3s Worker Nodes"
  value       = aws_instance.k3s_workers[*].public_ip
}

output "worker_private_ips" {
  description = "Private IPv4 addresses of K3s Worker Nodes"
  value       = aws_instance.k3s_workers[*].private_ip
}

output "ssh_master_command" {
  description = "SSH connection command for the K3s Master node"
  value       = "ssh -i k3s-cluster.pem ubuntu@${aws_instance.k3s_master.public_ip}"
}

output "ssh_worker_commands" {
  description = "SSH connection commands for K3s Worker nodes"
  value = [
    for idx, ip in aws_instance.k3s_workers[*].public_ip :
    "ssh -i k3s-cluster.pem ubuntu@${ip} # worker-${idx + 1}"
  ]
}

output "kubeconfig_command" {
  description = "Command to retrieve the K3s kubeconfig file to your local machine"
  value       = "scp -i k3s-cluster.pem ubuntu@${aws_instance.k3s_master.public_ip}:/home/ubuntu/.kube/config ./kubeconfig"
}

output "argocd_web_url" {
  description = "Direct HTTPS URL to access Argo CD Web UI via NodePort 30443"
  value       = "https://${aws_instance.k3s_master.public_ip}:30443"
}

output "argocd_admin_password_command" {
  description = "Command to retrieve initial Argo CD admin password"
  value       = "ssh -i k3s-cluster.pem ubuntu@${aws_instance.k3s_master.public_ip} 'sudo kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath=\"{.data.password}\" | base64 -d && echo'"
}

output "master_public_key" {
  description = "Master node SSH public key (OpenSSH format)"
  value       = tls_private_key.ssh.public_key_openssh
}

output "k3s_cluster_token" {
  description = "Pre-shared K3s cluster join token"
  value       = local.cluster_token
  sensitive   = true
}
