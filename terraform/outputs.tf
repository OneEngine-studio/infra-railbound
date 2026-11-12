output "server_instance_id" {
  value = aws_instance.server.id
}

output "worker_instance_ids" {
  value = aws_instance.worker[*].id
}

output "server_public_ip" {
  description = "As of the last apply. It changes after a stop/start."
  value       = aws_instance.server.public_ip
}

output "worker_public_ips" {
  description = "As of the last apply. They change after a stop/start; the game address handed to players is read from the node on every start."
  value       = aws_instance.worker[*].public_ip
}

output "shell_into_server" {
  description = "Open a shell on the server without SSH (needs the AWS CLI and the Session Manager plugin)."
  value       = "aws ssm start-session --region ${var.region} --target ${aws_instance.server.id}"
}
