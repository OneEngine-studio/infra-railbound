output "server_instance_id" {
  description = "EC2 Instance ID of the k3s master node."
  value       = aws_instance.server.id
}

output "worker_instance_ids" {
  description = "EC2 Instance IDs of the k3s worker nodes."
  value       = aws_instance.worker[*].id
}

output "master_public_ip" {
  description = "Public IPv4 address of the k3s master node."
  value       = aws_instance.server.public_ip
}

output "server_public_ip" {
  description = "Alias for master_public_ip."
  value       = aws_instance.server.public_ip
}

output "master_private_ip" {
  description = "Private IPv4 address of the k3s master node."
  value       = aws_instance.server.private_ip
}

output "worker_public_ips" {
  description = "Public IPv4 addresses of the k3s worker nodes."
  value       = aws_instance.worker[*].public_ip
}

output "worker_private_ips" {
  description = "Private IPv4 addresses of the k3s worker nodes."
  value       = aws_instance.worker[*].private_ip
}

# ---- SSH Keys and Commands ------------------------------------------------------------------------------------------

output "master_public_key" {
  description = "SSH public key (OpenSSH format) used on the cluster nodes."
  value       = var.ssh_public_key != "" ? var.ssh_public_key : tls_private_key.ssh[0].public_key_openssh
}

output "ssh_private_key_pem" {
  description = "Generated SSH private key (PEM format) for connecting to cluster nodes."
  value       = var.ssh_public_key == "" ? tls_private_key.ssh[0].private_key_pem : "Custom public key provided; private key not managed by Terraform"
  sensitive   = true
}

output "ssh_command_master" {
  description = "SSH command to connect to the k3s master node."
  value       = "ssh -i id_rsa ubuntu@${aws_instance.server.public_ip}"
}

output "ssh_commands_workers" {
  description = "SSH commands to connect to the k3s worker nodes."
  value = [
    for idx, ip in aws_instance.worker[*].public_ip :
    "ssh -i id_rsa ubuntu@${ip} # worker-${idx + 1}"
  ]
}

# ---- Argo CD Access --------------------------------------------------------------------------------------------------

output "argocd_web_url" {
  description = "Direct HTTPS URL to access the Argo CD Web UI via NodePort 30443."
  value       = "https://${aws_instance.server.public_ip}:30443"
}

output "argocd_port_forward_command" {
  description = "SSH command to forward Argo CD Web UI to http://localhost:8080."
  value       = "ssh -L 8080:localhost:8080 -i id_rsa ubuntu@${aws_instance.server.public_ip} 'kubectl port-forward svc/argocd-server -n argocd 8080:443'"
}

output "argocd_admin_password_command" {
  description = "Command to retrieve the initial Argo CD admin password."
  value       = "ssh -i id_rsa ubuntu@${aws_instance.server.public_ip} 'sudo kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath=\"{.data.password}\" | base64 -d && echo'"
}

output "shell_into_server" {
  description = "Open a shell on the server without SSH using AWS Systems Manager Session Manager."
  value       = "aws ssm start-session --region ${var.region} --target ${aws_instance.server.id}"
}
