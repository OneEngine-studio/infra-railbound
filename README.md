# 🚂 Railbound - AWS K3s Infrastructure Pipeline

Automated Terraform configuration and GitHub Actions CI/CD pipeline to deploy a production-ready, 3-node **K3s Kubernetes cluster** (1 Master + 2 Workers) with automated **Argo CD** bootstrap on AWS.

---

## 🏗️ Architecture Overview

- **3 EC2 Nodes**: 1 Master (Control Plane + Argo CD) + 2 Workers (Game Server Agents).
- **Instance Sizing**: `c7i-flex.large` (2 vCPU / 4 GB RAM) for dedicated game server performance.
- **Storage**: 30 GB gp3 EBS root volume per node.
- **Network**: Custom VPC across public subnets with zero costly NAT Gateways.
- **Argo CD**: Automated installation during cloud-init, exposed directly via NodePort 30443.
- **Agones Game Ports**: UDP 7000–8000 allowed for multiplayer Netcode game servers.
- **Kernel & IPTables**: Automated `br_netfilter`, `overlay`, `net.ipv4.ip_forward=1`, swapfile creation, and pod CIDR forwarding.

---

## 📁 Repository Structure

```
.
├── .github/
│   └── workflows/
│       └── workflow.yaml         # CI/CD pipeline for validate, plan, apply, destroy, stop, start & reconcile
├── scripts/
│   ├── install_master.sh.tftpl   # Master node bootstrap (K3s server + Argo CD)
│   ├── install_worker.sh.tftpl   # Worker node bootstrap (K3s agent join)
│   └── reconcile_aws.sh          # Cleanup script for untracked/orphaned resources
├── versions.tf                   # Terraform version & S3 backend configuration
├── providers.tf                  # AWS provider declaration & tags
├── variables.tf                  # Input variables (region, instance types, CIDRs, ports)
├── vpc.tf                        # VPC, subnets, IGW, and route tables
├── security_groups.tf            # Security group rules (SSH, K3s API, Argo CD, Agones UDP)
├── alb.tf                        # Optional Application Load Balancer
├── compute.tf                    # TLS SSH key pair, 1 Master EC2 + 2 Worker EC2s
├── outputs.tf                    # Public IPs, SSH commands, Argo CD access, kubeconfig helper
└── terraform.tfvars.example      # Customization template
```

---

## 🚀 Deployment & CI/CD Pipeline

The pipeline uses your GitHub Repository Secrets:
* `AWS_ACCESS_KEY_ID`
* `AWS_SECRET_ACCESS_KEY`
* `AWS_REGION` (optional, defaults to `ap-south-1`)

### Actions Available in GitHub Actions (`Run workflow`):

| Action | Description |
|---|---|
| **`apply`** *(Default)* | Generates plan and provisions/updates infrastructure. Automatically uploads SSH private key to Workflow Artifacts. |
| **`plan`** | Dry-run execution to preview infrastructure changes. |
| **`destroy`** | Completely tears down all infrastructure resources. No extra text confirmation required! |
| **`stop`** | Stops running EC2 instances to freeze compute billing and conserve AWS credits. |
| **`start`** | Starts stopped EC2 instances. |
| **`reconcile`** | Purges any untracked or orphaned AWS resources. |

---

## 🔑 Accessing the Cluster

### 1. Retrieve SSH Key from GitHub Actions
When you run `apply`, download the **`k3s-cluster-ssh-key`** archive from the **Artifacts** section of the workflow run:
```bash
chmod 400 k3s-cluster.pem
```

### 2. SSH into the Master Node
```bash
ssh -i k3s-cluster.pem ubuntu@<master_public_ip>
```
*Kubeconfig is pre-configured at `~/.kube/config` and `/etc/rancher/k3s/k3s.yaml`.*

### 3. SSH into Worker Nodes
```bash
ssh -i k3s-cluster.pem ubuntu@<worker_public_ip>
```

### 4. Argo CD Web UI & Credentials
* **Web UI URL**: `https://<master_public_ip>:30443`
* **Retrieve Admin Password**:
  ```bash
  ssh -i k3s-cluster.pem ubuntu@<master_public_ip> 'sudo kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d && echo'
  ```
  *(Default username: `admin`)*

---

## 🛡️ Stability

### Running nodes are never replaced by an ordinary apply
`compute.tf` ignores changes to `ami` and `user_data` on the nodes. Without that, a newer Ubuntu image or an edit of a bootstrap
script would make the next `apply` replace all three nodes, which rebuilds k3s and **loses the CockroachDB / Nakama data**.
To roll out a changed script or image on purpose, replace one node explicitly:

```bash
terraform apply -replace=aws_instance.k3s_master
terraform apply -replace='aws_instance.k3s_workers[0]'
```

On top of that the workflow refuses an automatic apply whose plan destroys or replaces an `aws_instance`, `aws_eip` or
`aws_vpc`. Run it by hand with **allow_replace = true** only when that is intended. Pull requests get a plan summary
(read it before you merge).

### Elastic IPs (`eip.tf`)
Every node has an Elastic IP, so the public addresses survive stop/start. The bootstrap scripts set it as the k3s
`node-external-ip`, which Agones hands to the players as the game server address. An Elastic IP costs the same as the
auto-assigned public IP while the node runs, and about $0.12/day per node while the node is stopped.

### Migrating a cluster that was built before the Elastic IPs
After the first apply that associates the Elastic IPs, the nodes' k3s configuration still holds the old addresses. Run the helper
once (from this directory, with `k3s-cluster.pem` and `terraform output` available):

```bash
bash scripts/set_node_external_ips.sh
```

then recreate the idle game servers so they pick up the new address:

```bash
kubectl -n platform get gameservers --no-headers | awk '$2=="Ready"{print $1}' | xargs -r kubectl -n platform delete gameserver
```

The game client's fallback address (`ServerConfig.GameServerAddress` in the Unity project) should be set to the master's Elastic IP.

---

## 💾 Database backups

The Nakama database (CockroachDB) lives on one node's disk, so it is backed up to S3 by a CronJob in the GitOps repo.
This repo provides the access, with no keys stored anywhere:

* `iam.tf`: an IAM role and instance profile on every node that may **write and read, but not delete,** backups in one bucket.
* `compute.tf`: the profile is attached to the nodes and the instance-metadata hop limit is 2, so pods can reach the role
  credentials (an in-place change, nothing is replaced).
* **The bucket** `railbound-backups-<account>-<region>` is created by the workflow (step *Ensure Backup Bucket Exists*), not by
  Terraform, so `terraform destroy` never deletes your backups. It is encrypted, private, and backups expire after 30 days.

Needs the AWS key of the pipeline to be allowed to create IAM roles, instance profiles and `iam:PassRole`. If the plan or apply fails
with `AccessDenied` on `iam:`, add those permissions to that user. How to switch the backup on and how to restore:
`docs/backup-and-restore.md` in the GitOps repo.

## ⏱️ Optional stop/start schedule (save credits)

`.github/workflows/schedule.yaml` stops the cluster at night and starts it in the evening. It does nothing until you create the
repository variable `SCHEDULE_ENABLED = true` (Settings, Secrets and variables, Actions, Variables). The default is stop at 01:00 and
start at 18:00 Sri Lanka time; the file explains how to change it. Running 17 of 24 hours saves about 30 % of the credits. Matches
end when the cluster stops. Use the manual **stop** / **start** actions of the main workflow for one-off stops.
