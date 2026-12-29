# k8s-cluster-aws

[![ci](https://github.com/Sachinxmpl/k8s-cluster-aws/actions/workflows/ci.yml/badge.svg)](https://github.com/Sachinxmpl/k8s-cluster-aws/actions/workflows/ci.yml)

Kubeadm K8s cluster on AWS that I can create with `make up` and throw away with `make down`.
One control plane node, two workers, Calico CNI. Not a single port open to internet.

I kept rebuilding clusters by hand to play with Kubernetes: launch instances, install containerd, fight with kubeadm, install Calico, copy a kubeconfig around. This repo does all of that from code, tests that the result actually works, and then destroys it. 

It is a lab not a production cluster. 

| | |
| --- | --- |
| Nodes | 1 control plane, 2 workers, `m7i-flex.large`, Ubuntu 26.04 |
| Kubernetes | 1.37.4 with kubeadm, containerd 2.3, Calico 3.33 |
| Ports open to the internet | none |
| AWS keys stored anywhere | none: `aws login` on the laptop, OIDC in CI |
| Cost while running | about $0.32 an hour |
| If I forget it | AWS EventBridge terminates the nodes after 4 hours |

## Architecture

```mermaid
flowchart TB
    laptop["My laptop<br/>make · terraform · ansible · kubectl"]
    gha["GitHub Actions<br/>checks + read-only plan"]

    subgraph aws["AWS account · ap-south-1"]
        direction TB
        subgraph boot["bootstrap stack · applied once, kept"]
            direction LR
            state[("S3: Terraform state")]
            xfer[("S3: Ansible transfer")]
            iam["IAM: node · reaper · ci-plan"]
            budget["Budget alert"]
        end

        ssm["Session Manager"]

        subgraph cluster["cluster stack · make up / make down"]
            direction LR
            reaper["Reaper schedule<br/>after ttl_hours"]
            subgraph vpc["VPC 10.0.0.0/16 · nothing inbound from the internet"]
                direction LR
                w1["klab-w-1<br/>worker"]
                cp["klab-cp-1<br/>control plane"]
                w2["klab-w-2<br/>worker"]
            end
        end
    end

    laptop -->|"state, lock, file transfer"| boot
    gha -->|"OIDC, read-only"| boot
    laptop -->|"shells, Ansible, kubectl tunnel"| ssm
    vpc -.->|"SSM agents dial out"| ssm
    w1 & w2 -->|"TCP 6443"| cp
    w1 <-->|"pods: IP-in-IP + BGP"| w2
    reaper -->|"TerminateInstances"| vpc
```

Nothing connects into the VPC. The SSM agent on each node opens an outbound connection to
Session Manager, and every shell, every Ansible task and the kubectl tunnel ride back over it.
The laptop and CI only ever talk to AWS APIs.

### Two Terraform stacks

- **bootstrap**: long-lived infrastructure
- **cluster**: ephemeral infrastructure

| Stack | Lifetime | Holds |
| --- | --- | --- |
| `terraform/bootstrap` | Applied once by hand, never destroyed | S3 bucket for Terraform state, S3 bucket for Ansible file transfer, node IAM role and instance profile, reaper role, CI role, monthly budget alert |
| `terraform/cluster` | Created by `make up`, destroyed by `make down` | VPC, subnet, route table, security groups, the three instances, the reaper schedule |

Main reason for separating the stacks is IAM. All roles are created in `bootstrap`, so applying `cluster` (manually or through CI) never requires permission to create IAM roles. This prevents the pipeline from granting itself extra privileges.

Both stacks store state in S3 using native locking (`use_lockfile`). Each cluster has its own state file under `clusters/<name>/terraform.tfstate`, allowing multiple clusters to coexist.

The `cluster` stack uses two small custom modules, `network` and `nodes`.

### Network

```mermaid
flowchart LR
    subgraph vpc["VPC 10.0.0.0/16"]
        subgraph subnet["public subnet 10.0.1.0/24 · ap-south-1a"]
            subgraph sgw["security group: worker"]
                w1["klab-w-1"]
                w2["klab-w-2"]
            end
            subgraph sgcp["security group: control_plane"]
                cp["klab-cp-1"]
            end
        end
        igw["Internet gateway"]
    end
    internet(("Internet"))

    sgw -->|"TCP 6443"| sgcp
    sgw <-->|"179 · 5473 · 10250 · IP proto 4"| sgcp
    subnet -->|"egress: apt, registry.k8s.io, GitHub, SSM"| igw
    igw <--> internet
    internet -.-x|"no ingress rule from any CIDR"| subnet
```

| Range | Used for |
| --- | --- |
| `10.0.0.0/16` | VPC; nodes get addresses from `10.0.1.0/24` |
| `192.168.0.0/16` | Pods, handed out by Calico |
| `10.96.0.0/12` | Kubernetes Services |

Everything is deployed within public subnet in a single AZ. Reason is cost: NAT gateways bill. Public addresses are only used for outbound traffic.

Inbound is handled by two security groups, `control_plane` and `worker`, and every ingress rule
names another group as its source.

| Rule | Protocol / port | Between |
| --- | --- | --- |
| bgp | TCP 179 | every node and every other node (Calico route exchange) |
| typha | TCP 5473 | every node and every other node |
| ipip | IP protocol 4 | every node and every other node (pod traffic) |
| kubelet | TCP 10250 | every node and every other node (logs, exec, metrics) |
| api | TCP 6443 | workers to the control plane |

A Terraform test (`terraform/modules/network/tests/security.tftest.hcl`) runs against a mocked
AWS provider and fails if any ingress rule has a CIDR, so CI checks this on every pull request.

**How a pod reaches a pod on another node.** The VPC route table knows nothing about
`192.168.0.0/16`, so a packet addressed to a pod on another node would be dropped. Calico wraps
it in a packet addressed to that node instead, and learns which pod block lives where over BGP.
Security groups can allow protocol 4 directly, so no port has to be opened for it.

```mermaid
flowchart LR
    a["pod on klab-w-1<br/>192.168.10.5"] --> t1["klab-w-1 tunl0<br/>wraps the packet"]
    t1 -->|"outer header: node IP to node IP, IP protocol 4"| t2["klab-w-2 tunl0<br/>unwraps it"]
    t2 --> b["pod on klab-w-2<br/>192.168.20.7"]
```

### Access and trust

Everything goes through Session Manager. No SSH, no key pairs.

- **Shells.** `make shell NODE=w-1` opens a session on a node.
- **Ansible.** The `amazon.aws.aws_ssm` connection plugin runs each task over a session.
  Files go through a private S3 bucket using presigned URLs, and objects expire after a day.
  The inventory is dynamic (`aws_ec2` plugin), filtered on the `Project` and `Cluster` tags, and
  grouped by the `Role` tag into `role_control_plane` and `role_worker`.
- **kubectl.** `scripts/tunnel.sh` starts an `AWS-StartPortForwardingSession` from
  `127.0.0.1:16443` on the laptop to port 6443 on the control plane. The API server never gets a
  public endpoint. Its certificate includes `127.0.0.1` in its SANs, which is what makes the
  tunnel work without TLS errors.

Four identities touch the account. None of them has a long-lived key.

| Who | Gets credentials from | Lasts | Allowed to |
| --- | --- | --- | --- |
| Me, on the laptop | `aws login` (browser sign-in) | up to 12 hours | everything; I apply both stacks |
| CI `plan` job | GitHub OIDC token exchanged for `klab-ci-plan` | 1 hour | read only, and only for pull requests from this repo (the trust policy matches GitHub's numeric owner and repo IDs) |
| Nodes | instance profile `klab-node` | rotated by AWS | register with Session Manager, nothing else (`AmazonSSMManagedInstanceCore`) |
| Reaper | EventBridge Scheduler assumes `klab-reaper` | one call | terminate instances tagged `Project=klab` |

Inside the cluster, kubectl uses a client certificate from `kubeadm kubeconfig user` in the
`kubeadm:cluster-admins` group, valid for 24 hours. It is not a copy of `admin.conf`, so a
leaked file expires on its own.

The instance metadata service requires IMDSv2 tokens with a hop limit of 1. Pods sit one network
hop behind the node, so they cannot reach the metadata service and cannot borrow the node's
credentials.

### Lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor me as Me
    participant make as make
    participant aws as AWS APIs
    participant ssm as Session Manager
    participant nodes as Nodes

    me->>make: make up
    make->>aws: infra, Terraform creates network, 3 instances, reaper schedule
    aws->>nodes: boot Ubuntu 26.04, cloud-init starts the SSM agent
    nodes->>ssm: agent registers, outbound only
    make->>ssm: configure, Ansible over SSM
    ssm->>nodes: node_prep everywhere, kubeadm init and Calico on cp-1, join on workers
    make->>ssm: kubeconfig, a 24 hour client certificate
    make->>ssm: tunnel, 127.0.0.1:16443 to cp-1:6443
    make->>ssm: smoke test, kubectl through the tunnel
    ssm->>nodes: test pods, cross-node traffic, DNS, NetworkPolicy
    make-->>me: Smoke test passed.

    Note over aws,nodes: ttl_hours after creation the reaper terminates the nodes, laptop on or off

    me->>make: make down
    make->>aws: Terraform destroys the cluster stack
    make->>aws: leftovers.sh looks for anything still tagged with the cluster name
    aws-->>me: No leftovers
```

Running `make up` again on a healthy cluster changes nothing: Terraform reports no changes and
the Ansible recap shows `changed=0`.

<details>
<summary>Step by step: what each part of <code>make up</code> does</summary>

1. **`infra`**: Terraform looks up the Ubuntu 26.04 AMI by a pinned Canonical serial through a
   public SSM parameter, then creates the network, the three instances and the reaper schedule.
   cloud-init sets the hostname and makes sure the SSM agent is running.
2. **`configure`**: `ansible/playbooks/site.yml` runs four plays.
   - `node_prep` on every node: waits for cloud-init, checks CPU, memory and swap, writes
     `api.klab.internal` into `/etc/hosts`, turns on IP forwarding, installs containerd from
     Docker's apt repository and kubelet, kubeadm and kubectl from `pkgs.k8s.io` at pinned versions,
     holds those packages, and writes a containerd config with the systemd cgroup driver.
   - `control_plane` on `cp-1`: renders a `kubeadm.yaml` (v1beta4) and runs `kubeadm init`.
     `controlPlaneEndpoint` is `api.klab.internal:6443` rather than an IP, so a load balancer can
     take over that name later without new certificates.
   - `calico` on `cp-1`: installs the Tigera operator and an `Installation` with an IPIP pool
     and BGP. It skips this if the right version is already running.
   - `worker` on the workers: creates a join token on the control plane that lives 15 minutes,
     joins, and does nothing on later runs because `kubelet.conf` already exists.
   - It finishes by waiting for every node to be `Ready` and for Calico to report `Available`.
3. **`kubeconfig`**: issues the 24-hour certificate and rewrites the server address to the
   tunnel.
4. **`tunnel`**: starts the port forward in the background.
5. **`smoke`**: `scripts/smoke.sh` tests the cluster one layer at a time and stops at the first
   layer that fails:
   1. nodes and Calico are ready
   2. pod-to-pod traffic crosses nodes (a topology spread constraint forces the two `web` pods
      onto different workers)
   3. a Service name resolves and routes
   4. a deny-all NetworkPolicy actually blocks traffic, and an allow rule lets it back in

   Step 4 is there because a CNI that ignores NetworkPolicy passes every test that only checks
   traffic flows.

</details>

### Design decisions

| Decision | Instead of | Why | What it costs |
| --- | --- | --- | --- |
| kubeadm on EC2 | EKS | I see what EKS hides: certificates, static pods, joins, the CNI | I own upgrades and every failure |
| One control plane, two workers | an HA control plane | enough for cross-node networking, drains and scheduling | losing `cp-1` loses the cluster |
| Public subnet, no inbound rules | private subnet and a NAT gateway | a NAT gateway adds an hourly charge and a per-GB charge to every cluster | nodes have public IPs, so a test guards the security groups |
| Session Manager | SSH | no port 22, no keys to store or rotate, access controlled by IAM | Ansible is slower and needs an S3 bucket |
| Calico with IP-in-IP and BGP | Flannel, or the AWS VPC CNI | enforces NetworkPolicy and needs no VPC route changes | more moving parts |
| Two Terraform stacks | one stack | the disposable stack never needs IAM write access | two states to understand |
| Ansible on a stock image | a baked AMI | readable, re-runnable, one place for versions | every build installs packages again |
| Kubernetes 1.37, one minor behind | the newest release | Calico 3.33 is tested up to 1.37 | an upgrade still to do |
| Reaper in EventBridge Scheduler | a timer on the laptop | fires when the laptop is closed, which is when clusters get forgotten | a cluster can end mid-session unless I `make extend` |

## Cost and cleanup

Three `m7i-flex.large` nodes cost about $0.32 an hour in `ap-south-1` including their public
IPv4 addresses, plus a few cents of disk. The things that keep that from becoming a monthly bill:

- **Reaper.** Every cluster gets an EventBridge Scheduler one-time schedule (`<name>-reaper`)
  that calls `ec2:TerminateInstances` directly, with no Lambda, `ttl_hours` (default 4) after
  the nodes are created. The expiry is a `time_offset` resource, fixed at creation, so later
  plans stay clean. The reaper role can only terminate instances tagged `Project=klab`. It runs
  in AWS, so it works when my laptop is closed, which is exactly when a cluster gets forgotten.
  `make extend` restarts the clock and `make status` shows when it will fire.
- **Leftover check.** After `terraform destroy`, `scripts/leftovers.sh` asks AWS, not Terraform
  state, for anything still tagged with the cluster name (instances, volumes, Elastic IPs, NAT
  gateways, VPCs) and fails with the resource IDs if it finds any.
- **Budget.** A $25 monthly AWS budget emails at 50% and 100%, with credits excluded so the
  alert reflects real usage. Billing data is hours late, so this is the last line, not the first.

After a reap, the VPC and security groups stay behind. They cost nothing, and the next
`make up` or `make down` deals with them.

## CI

`.github/workflows/ci.yml` runs on every pull request and on pushes to `main`.

- **`checks`** needs no cloud access. It runs pre-commit (terraform fmt, tflint with the AWS
  ruleset, shellcheck, actionlint, ansible-lint on the production profile, gitleaks), the
  Terraform module tests, and Checkov. The Checkov rules this project deliberately does not
  follow are listed in `.checkov.yml`, each with the reason next to it.
- **`plan`** runs only for pull requests from this repository, and only after `checks` passes.
  GitHub issues the job an OIDC token, and AWS exchanges it for a session on `klab-ci-plan`,
  which has `ReadOnlyAccess`. The trust policy matches the token's subject exactly, including
  GitHub's numeric owner and repository IDs, and only for `pull_request` events. The plan is
  written to the job summary with the account ID replaced.

No AWS access key exists in the repository settings. The only secrets are the role ARN and the
bucket name, which are stored as secrets so the account ID is masked in public logs.

Every action is pinned to a full commit SHA, since tags can be moved.


## Using it

### You need

- An AWS account and a user you can `aws login` with, with an EC2 vCPU quota of at least 6 for
  standard instances in your region
- [mise](https://mise.jdx.dev)
- The [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html) for the AWS CLI

mise installs the pinned versions of Terraform, tflint, kubectl, the AWS CLI, Python, uv and
Checkov from `mise.toml`, and creates the `.venv` the Python tools go into.

### One-time setup

```bash
mise install
make deps                      # Ansible, linters and the two Ansible collections
pre-commit install
aws login --profile klab
```

Create `mise.local.toml`. It is gitignored, because it holds your account's bucket names and
email address:

```toml
[env]
AWS_PROFILE = "klab"
KLAB_STATE_BUCKET = "klab-tfstate-<account-id>"
KLAB_ANSIBLE_BUCKET = "klab-ansible-<account-id>"
TF_VAR_alert_email = "you@example.com"
```

Two things in `bootstrap` are specific to this repository:

- `github_subject` in `terraform/bootstrap/variables.tf` is the OIDC subject of this repo. In a
  fork, set it to yours: `gh api repos/<owner>/<repo>/actions/oidc/customization/sub`.
- The CI role trusts the account's GitHub OIDC provider, and bootstrap looks it up rather than
  creating it, because an account can have only one and other projects may already use it. If
  your account has none yet, create it once:

  ```bash
  aws iam create-open-id-connect-provider \
    --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com
  ```

Apply `bootstrap`. The state bucket has to exist before it can hold its own state, so the first
apply uses local state and then moves it into the bucket:

```bash
mv terraform/bootstrap/backend.tf /tmp/klab-backend.tf

terraform -chdir=terraform/bootstrap init

terraform -chdir=terraform/bootstrap apply

mv /tmp/klab-backend.tf terraform/bootstrap/backend.tf

terraform -chdir=terraform/bootstrap init -migrate-state -backend-config="bucket=$KLAB_STATE_BUCKET"

rm terraform/bootstrap/terraform.tfstate*
```

### Each session

```bash
aws login --profile klab
make up          # build, configure, connect, test
kubectl get nodes
make status      # when reaper fires, tunnel state, nodes
make down        # destroy, then prove nothing is left
```

| Target | What it does |
| --- | --- |
| `make up` | `infra`, `configure`, `kubeconfig`, `tunnel`, `smoke` |
| `make down` | close the tunnel, destroy the cluster stack, run the leftover check |
| `make plan` | show what Terraform would change |
| `make shell NODE=w-1` | open a Session Manager shell on a node |
| `make kubeconfig` | issue a fresh 24-hour kubeconfig |
| `make tunnel` / `make tunnel-stop` | open or close the API server tunnel |
| `make smoke` | run the smoke test against the current cluster |
| `make extend` | restart the reaper clock from now |
| `make status` | reaper expiry, tunnel state, nodes |
| `make lint` / `make test` | every local check, and the Terraform module tests |

Region, worker count, instance type and lifetime are Terraform variables (`region`,
`worker_count` from 1 to 5, `instance_type`, `ttl_hours` from 1 to 12). Set them through the
environment, for example `TF_VAR_worker_count=3 make up`. `KLAB_CLUSTER=other make up` builds a
second, separate cluster with its own state, names and tags.

## Repository layout

```text
.
├── Makefile                      entry point; `make help` lists every target
├── mise.toml                     pinned tools
├── requirements.txt              pinned Python tools (Ansible, ansible-lint, boto3, pre-commit)
├── .checkov.yml                  skipped Checkov rules, each with a reason
├── .github/workflows/ci.yml
├── terraform/
│   ├── bootstrap/                state and transfer buckets, IAM roles, CI role, budget
│   ├── cluster/                  one cluster: network, nodes, reaper schedule
│   └── modules/
│       ├── network/              VPC, subnet, security groups, and the test that guards them
│       └── nodes/                instances and cloud-init
├── ansible/
│   ├── inventory/                aws_ec2 inventory and group_vars (versions, CIDRs, SSM settings)
│   ├── playbooks/                site.yml, kubeconfig.yml
│   └── roles/                    node_prep, control_plane, calico, worker
├── scripts/                      tunnel.sh, smoke.sh, leftovers.sh
└── tests/smoke/                  manifests used by the smoke test
```

## Versions

| Component | Version | Set in |
| --- | --- | --- |
| Kubernetes | 1.37.4 | `ansible/inventory/group_vars/aws_ec2.yml` |
| Calico | 3.33.1 | same |
| containerd | 2.3.x | same |
| Ubuntu | 26.04 LTS, serial `20261218` | `terraform/cluster/variables.tf` |
| Terraform | 1.17.3 | `mise.toml` |
| AWS provider | 6.x, exact build in the lock file | `versions.tf` |
| ansible-core | 2.22.1 | `requirements.txt` |
| amazon.aws / ansible.posix | 12.2.0 / 2.2.2 | `ansible/requirements.yml`, installed from GitHub at the tag's commit |

Kubernetes is one minor version behind the newest release on purpose. Calico 3.33 is tested up to
1.37, and it leaves a real upgrade to practise.

The AMI is pinned by serial, so every build boots the same image until the serial is changed on
purpose.

## Limits

This is not a production cluster.

- One control plane node and one availability zone. Losing `cp-1` loses the cluster, and etcd is
  not backed up.
- No cloud controller manager or EBS CSI driver, so there are no `LoadBalancer` Services and no
  persistent volumes backed by AWS.
- Nodes have public IPv4 addresses. Nothing can reach them inbound, but it is not the layout I
  would pick for a real service, where private subnets behind NAT or VPC endpoints would be worth
  the cost.
- The CI plan role uses `ReadOnlyAccess`, which reads more than a plan needs.
- Clusters are meant to live for hours, not weeks. There is no upgrade path yet besides
  `make down && make up`.
