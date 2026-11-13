#!/bin/bash
# One-time migration for a cluster that was built BEFORE Elastic IPs existed (eip.tf).
#
# The k3s configuration of the running nodes still holds their old, auto-assigned public IPs. After the Elastic IPs are
# associated those addresses are gone, so Agones would hand players a dead address. This sets node-external-ip on every node
# to its Elastic IP and restarts k3s (running pods keep running during a restart).
#
# Run it from this directory, with the SSH key the Terraform run created (k3s-cluster.pem) and `terraform output` working:
#     bash scripts/set_node_external_ips.sh
#
# Afterwards recreate the IDLE game servers once so they pick up the new address (allocated ones are not touched):
#     kubectl -n platform get gameservers --no-headers | awk '$2=="Ready"{print $1}' | xargs -r kubectl -n platform delete gameserver
set -euo pipefail

KEY="${KEY:-k3s-cluster.pem}"
SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20)

MASTER_IP=$(terraform output -raw master_public_ip)
mapfile -t WORKER_IPS < <(terraform output -json worker_public_ips | python3 -c 'import json,sys; print("\n".join(json.load(sys.stdin)))')

set_ip() { # <ssh target ip> <k3s service name>
  local ip="$1" service="$2"
  echo "== $ip ($service): node-external-ip -> $ip"
  # drop any old line (also fixes duplicated lines), then add the Elastic IP
  ssh "${SSH_OPTS[@]}" "ubuntu@$ip" \
    "sudo sed -i '/^node-external-ip:/d' /etc/rancher/k3s/config.yaml && echo 'node-external-ip: $ip' | sudo tee -a /etc/rancher/k3s/config.yaml >/dev/null && sudo systemctl restart $service"
}

set_ip "$MASTER_IP" k3s
for ip in "${WORKER_IPS[@]}"; do
  set_ip "$ip" k3s-agent
done

echo
echo "Done. Check on the master:  kubectl get nodes -o wide   (EXTERNAL-IP must equal each node's Elastic IP)"
