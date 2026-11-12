# infra-railbound

Terraform and a GitHub Actions workflow that create the **virtual machines** for Railbound on AWS: a VPC and a
**3-node k3s cluster** (1 server, 2 workers).

It deploys **only the machines and the Kubernetes cluster**. Everything that runs on the cluster (Nakama, Agones,
databases, game servers, Argo CD ...) is deployed from the GitOps repository,
[`railbound-gitops`](https://github.com/OneEngine-studio/railbound-gitops), not from here.

> **Status: written but not run.** Nothing in this repository has been applied to a real AWS account yet. Expect to fix
> small things on the first `plan` / `apply` (for example an AccessDenied that needs one more IAM action in
> `terraform/bootstrap/main.tf`). Only `terraform fmt` has been run on it.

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

* Run the action `stop` when nobody is testing and `start` when you need it. A stopped instance bills no compute.
* For development use `worker_count = 1` or `0` (`terraform/variables.tf`).
* Set an AWS Budgets alert (for example at $50 and $80).
* Do not enable AWS Organizations, Control Tower or IAM Identity Center on a Free Plan account: that converts it to a
  paid plan and expires the credits. Do not add NAT gateways, load balancers, RDS or EKS: each costs more per month
  than this whole setup.

## One-time setup

1. **Install** the AWS CLI and Terraform (>= 1.10) on your PC and sign in to AWS with an admin user of the account.
2. **Bootstrap** the state bucket and the GitHub role (once, from your PC; region default `ap-south-1`, Mumbai):

   ```bash
   cd terraform/bootstrap
   terraform init
   terraform apply -var="github_repo=OneEngine-studio/infra-railbound"
   ```

   It prints `github_variables`.
3. In GitHub, **Settings → Secrets and variables → Actions → Variables**, create the three variables from that output:
   `AWS_REGION`, `AWS_ROLE_ARN`, `TF_STATE_BUCKET`. No secrets are needed: the workflow signs in to AWS with OpenID
   Connect, so no AWS access keys are stored in GitHub.

## Running it

Actions → **Railbound AWS infrastructure** → *Run workflow*:

| action | What it does |
|---|---|
| `plan` | `terraform plan`, changes nothing (run it first) |
| `apply` | creates or updates the VPC and the 3 nodes |
| `stop` / `start` | stops or starts all Railbound instances to save credits |
| `destroy` | removes everything (type `destroy` in `confirm_destroy`) |

Pushes and pull requests only run the `validate` job (formatting and `terraform validate`); it needs no AWS access.

### Looking inside

```bash
# shell on the server node, no SSH needed (AWS CLI + Session Manager plugin); the instance id is in the apply output
aws ssm start-session --region ap-south-1 --target <server instance id>
sudo -i
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl get nodes -L role        # 3 nodes Ready after a few minutes
tail -n 100 /var/log/railbound-init.log
```

## After `apply`: hand the cluster to the GitOps repository

Not automated here on purpose. To get the platform running, install Argo CD on the new cluster and apply the root app of
`railbound-gitops` (`cluster/root-app.yaml`), the same way as on the home cluster. Things to check in the GitOps
repository for AWS, because they currently describe the home cluster:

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
terraform/bootstrap/   run once by hand: state bucket + GitHub OIDC role
.github/workflows/     validate + manual plan / apply / stop / start / destroy
```

## Known limits

* Two vCPUs per worker is about one match with 20 bots per worker.
* The Unity server image is x86_64; do not switch the workers to Graviton (`t4g`).
* The first boot installs k3s from the internet (get.k3s.io); the nodes need outbound access, which the security group
  allows.
