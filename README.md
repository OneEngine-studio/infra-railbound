# infra-railbound

Terraform and a GitHub Actions workflow that create the **virtual machines** for Railbound on AWS: a VPC and a
**3-node k3s cluster** (1 server, 2 workers). Merging a change into `main` applies it to AWS automatically.

It deploys **only the machines and the Kubernetes cluster**. Everything that runs on the cluster (Nakama, Agones,
databases, game servers, Argo CD ...) is deployed from the GitOps repository,
[`railbound-gitops`](https://github.com/OneEngine-studio/railbound-gitops), not from here.

## What it creates

```
AWS (one region, one availability zone, one public subnet, no NAT gateway, no load balancer)

   server    c7i-flex.large   k3s server   label role=core    private IP 10.20.1.10
   worker-1  c7i-flex.large   k3s agent    label role=game
   worker-2  c7i-flex.large   k3s agent    label role=game

   security group: all traffic between the nodes, UDP 7000-8000 from anywhere (Agones game servers),
                   TCP 6443 only from admin_cidrs (empty by default). There is no SSH port.
   IAM role of the nodes: AWS Systems Manager only (shell access without SSH)
```

* Ubuntu 24.04 x86_64 (the Unity server image is x86). k3s is installed by cloud-init, Traefik is disabled (like the home
  cluster), the workers join the server over its private IP.
* Public IPv4 addresses are not fixed: they change when a node is stopped and started. The nodes write their current
  address into k3s (`node-external-ip`) on every boot, so Agones always reports the right public address to the players.
* The cluster is empty after `apply`. Installing the platform is the job of the GitOps repository (see below).

## What it costs (read this first)

The Free Plan credits (about $106 until 2027-04-14) are the budget. Prices are from third-party lists and may be off;
check the AWS pricing page for your region.

| Item | Per hour while running |
|---|---|
| 3 × `c7i-flex.large` (about $0.0848 each in Mumbai) | about $0.254 |
| 3 public IPv4 addresses ($0.005 each) | $0.015 |
| 3 × 30 GB gp3 disks | about $0.01 (billed also while stopped) |

That is roughly **$0.27 per hour, so the credits last about 250 hours of running time** (about 10 days if it never
stops). Therefore:

* Because merges apply by themselves, a change to the node count or type changes the bill right away. Run the action `stop` when nobody is testing and `start` when you need it. A stopped instance bills no compute.
* For development use `worker_count = 1` or `0` (`terraform/variables.tf`).
* Set an AWS Budgets alert (for example at $50 and $80).
* Do not enable AWS Organizations, Control Tower or IAM Identity Center on a Free Plan account: that converts it to a
  paid plan and expires the credits. Do not add NAT gateways, load balancers, RDS or EKS: each costs more per month
  than this whole setup.

## Setup & GitHub Secrets

Configure the following credentials in your GitHub repository under **Settings → Secrets and variables → Actions → Secrets**:

| Secret Name | Description | Required | Example |
|---|---|---|---|
| `AWS_ACCESS_KEY_ID` | IAM User access key with permissions to manage EC2, VPC, IAM, and S3 | **Yes** | `AKIAIOSFODNN7EXAMPLE` |
| `AWS_SECRET_ACCESS_KEY` | IAM User secret access key | **Yes** | `wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY` |
| `AWS_REGION` | AWS target region | No (default `ap-south-1`) | `ap-south-1` |
| `TF_STATE_BUCKET` | Custom S3 bucket for Terraform state (auto-created if omitted) | No | `railbound-tfstate-668602395554-ap-south-1` |

> [!NOTE]
> **Automatic State Backend**: The workflow automatically resolves and provisions the remote S3 state bucket (`railbound-tfstate-<account_id>-<region>`) with AES-256 encryption, versioning, and public access blocks enabled if it does not already exist.

## How changes reach AWS

Infrastructure deployments and lifecycle actions are completely managed through GitHub Actions:

| Event / Action | Workflow Execution |
|---|---|
| **Pull Request (to `main`)** | Formats/validates Terraform code, executes `terraform plan`, and posts an interactive plan summary as a comment on the PR. |
| **Push / Merge to `main`** | Validates code, runs plan, and **applies automatically** (`terraform init` → `plan` → `apply`). |
| **Manual Action: `plan`** | Runs `terraform plan` on the selected branch to review proposed changes without touching AWS resources. |
| **Manual Action: `apply`** | Runs `terraform apply` directly. Set `allow_deletions = true` if you intend to delete or replace resources. |
| **Manual Action: `destroy`** | Completely tears down all AWS infrastructure. Requires typing `destroy` into `confirm_destroy` to prevent accidental loss. |
| **Manual Action: `stop` / `start`** | Stops or starts all Railbound EC2 instances on demand to conserve AWS Free Tier credits. |

### Safety Net
An **automatic apply is refused if the plan would delete or replace a resource** (for example, terminating a node or deleting a subnet). The workflow run will fail and output the list of affected resources. If the changes are intentional, run the workflow manually using the **`apply`** action with **`allow_deletions`** checked.

### Cluster Access & SSH Keys

When `terraform apply` finishes (or when triggered via GitHub Actions), the workflow outputs and generates downloadable artifacts containing:
* `id_rsa`: The 4096-bit RSA SSH private key
* `id_rsa.pub`: The Master node SSH public key
* `cluster_access.txt`: Ready-to-use SSH commands and Argo CD connection links

```bash
# 1. Download id_rsa from the GitHub Actions Artifacts section and set permissions:
chmod 600 id_rsa

# 2. SSH into the master node:
ssh -i id_rsa ubuntu@<master_public_ip>

# 3. SSH into worker nodes:
ssh -i id_rsa ubuntu@<worker_public_ip>

# 4. Or use AWS SSM Session Manager (no SSH key needed):
aws ssm start-session --region ap-south-1 --target <server_instance_id>
```

### Automated Argo CD Setup (via Cloud-Init)

Cloud-init installs k3s and bootstraps **Argo CD** automatically on the master node during initial startup.

* **Argo CD Web UI (NodePort)**: `https://<master_public_ip>:30443`
* **Argo CD Port-Forward (Localhost)**:
  ```bash
  ssh -L 8080:localhost:8080 -i id_rsa ubuntu@<master_public_ip> 'kubectl port-forward svc/argocd-server -n argocd 8080:443'
  # Then open https://localhost:8080 in your browser
  ```
* **Retrieve Initial Admin Password**:
  ```bash
  ssh -i id_rsa ubuntu@<master_public_ip> 'sudo kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d && echo'
  ```
  *(Default username is `admin`)*

## After `apply`: hand the cluster to the GitOps repository

Once Argo CD is up, configure the root app of `railbound-gitops` (`cluster/root-app.yaml`) to deploy your game platforms:

| Where | Home cluster | On AWS |
|---|---|---|
| `charts/nakama` `agones.publicHost` | `134.185.84.226` (the Oracle relay) | empty, so Nakama returns the public address of the worker that runs the match |
| Agones UDP port range | 7000-8000 (default) | keep it equal to `game_port_min` / `game_port_max` in `terraform/variables.tf` (7000-8000) |
| `registry-pull` Secret in `platform` | created by hand | create it again on the new cluster |
| Memory | one 20 GB node | each node has 4 GiB: CockroachDB, Argo CD and the game servers need to be placed with this in mind (the nodes are labelled `role=core` and `role=game` for `nodeSelector`) |
| Nakama reachability | Cloudflare tunnel to the home cluster | a tunnel (or anything else) that reaches Nakama on the new cluster |

## Layout

```
terraform/             the cluster: VPC, security group, node IAM role, 1 server + N workers, cloud-init
terraform/bootstrap/   optional: bootstrap script if using IAM roles / OIDC instead of access keys
.github/workflows/     pull request plan, automatic apply on main, manual plan / apply / destroy / stop / start
```

## Known limits

* Two vCPUs per worker is about one match with 20 bots per worker.
* The Unity server image is x86_64; do not switch the workers to Graviton (`t4g`).
* The first boot installs k3s from the internet (get.k3s.io); the nodes need outbound access, which the security group
  allows.
