# ==============================================================================
# Elastic IPs: a public address per node that survives stop/start and instance restarts
# ==============================================================================
# Without these, every stop/start gives the nodes new public IPs. Agones hands the node's external IP to the players as the
# game server address, so a changed IP breaks every match until k3s is told the new address by hand.
#
# Cost: an Elastic IP costs the same $0.005/h as the auto-assigned public IPv4 while the instance runs. While an instance is
# STOPPED the Elastic IP is still billed (about $0.12/day per node), the auto-assigned address was not.
#
# The addresses are allocated on their own and associated afterwards, so the bootstrap scripts can be given the final address
# when they build the k3s configuration (node-external-ip, TLS SAN).

resource "aws_eip" "master" {
  domain = "vpc"

  tags = {
    Name = "${var.project_name}-${var.environment}-master-eip"
  }
}

resource "aws_eip" "workers" {
  count  = var.worker_count
  domain = "vpc"

  tags = {
    Name = "${var.project_name}-${var.environment}-worker-${count.index + 1}-eip"
  }
}

resource "aws_eip_association" "master" {
  instance_id   = aws_instance.k3s_master.id
  allocation_id = aws_eip.master.id
}

resource "aws_eip_association" "workers" {
  count         = var.worker_count
  instance_id   = aws_instance.k3s_workers[count.index].id
  allocation_id = aws_eip.workers[count.index].id
}
