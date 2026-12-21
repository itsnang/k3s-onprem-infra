# k3s-onprem-infra

Terraform and Ansible configuration for running a Next.js + NestJS + PostgreSQL + MinIO + ElasticMQ stack on Ubuntu 24.04 LTS with K3s, Cloudflare Tunnel, NGINX Gateway Fabric, Argo CD GitOps pull deploys, encrypted R2 backups, and Prometheus/Grafana/Telegram alerting.

For the full Proxmox VM, Cloudflare, Ansible, Argo CD, backup/restore, and Phase 2 scaling runbook, see [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md).

## Layout

- `terraform/` — Cloudflare Named Tunnel, DNS CNAMEs, Access policy, and R2 backup bucket.
- `ansible/playbooks/01-base-harden.yml` — OS updates, swap off, kernel modules/sysctl, UFW (LAN-only), fail2ban.
- `ansible/playbooks/02-k3s-cluster.yml` — K3s server (`--disable=traefik`, `wireguard-native` Flannel), Helm, NGINX Gateway Fabric (`Gateway API`), Argo Rollouts (Blue/Green), Argo CD, worker join.
- `ansible/playbooks/03-deploy-app.yml` — Stateful data services, DB migration job (`PreSync` hook), Blue/Green API/Web Rollouts, Gateway/HTTPRoutes, `cloudflared`, HPA, Argo CD Application.
- `ansible/playbooks/04-backups-and-monitoring.yml` — Nightly AES-256 encrypted R2 backups and `kube-prometheus-stack`.

## Usage

### 1. Cloudflare resources (Terraform)

```powershell
cd terraform
Copy-Item terraform.tfvars.example terraform.tfvars
$env:CLOUDFLARE_API_TOKEN = "<token>"
terraform init
terraform plan
terraform apply
terraform output -raw tunnel_token
```

For shared or production state, uncomment the `backend "s3"` block in `terraform/versions.tf` before `terraform init`.

### 2. Server inventory and secrets (Ansible, WSL2/Linux/macOS)

```bash
cd ansible
cp inventory/hosts.ini.example inventory/hosts.ini
cp group_vars/all.yml.example group_vars/all.yml
cp group_vars/vault.yml.example group_vars/vault.yml

ssh-keyscan -H <server-lan-ip> >> ~/.ssh/known_hosts
ansible-vault encrypt group_vars/vault.yml
ansible-galaxy collection install community.general
```

### 3. Provision and deploy

```bash
ansible-playbook playbooks/site.yml --ask-vault-pass
```

### 4. Routine operations

Deploy updated images:

```bash
ansible-playbook playbooks/03-deploy-app.yml --ask-vault-pass
```

Add worker nodes: append hosts under `[k3s_workers]` in `ansible/inventory/hosts.ini` and re-run `playbooks/site.yml`.

Decrypt a backup archive:

```bash
openssl enc -d -aes-256-cbc -pbkdf2 -in <archive>.tar.gz.enc | tar -xzf -
```
