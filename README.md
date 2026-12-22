# k3s-onprem-infra

Terraform and Ansible configuration for running a Next.js + NestJS + PostgreSQL + MinIO + Redis (BullMQ) stack across `dev`, `uat`, and `prod` on Ubuntu 24.04 LTS with K3s, Cloudflare Tunnel, NGINX Gateway Fabric, Argo Rollouts (Blue/Green), Argo CD GitOps pull deploys, encrypted R2 backups, and Prometheus/Grafana/Telegram alerting.

For the full Proxmox 2-VM (`k3s-nonprod` + `k3s-prod`), Cloudflare, Ansible, Argo CD, backup/restore, and Phase 2 scaling runbook, see [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md).

## Layout

- `terraform/` — Cloudflare Named Tunnel, DNS CNAMEs, Access policy, and R2 backup bucket, parameterized via `terraform/env/{dev,uat,prod}.tfvars.example`.
- `ansible/versions.yml` — Pinned K3s, Helm, NGINX Gateway Fabric, Argo Rollouts, Argo CD, and Prometheus versions.
- `ansible/inventories/{dev,uat,prod}/` — Per-environment `hosts.ini` and `group_vars/all.yml` (copy `ansible/vault.yml.example` per env).
- `ansible/playbooks/01-base-harden.yml` — OS updates, swap off, kernel modules/sysctl, UFW (LAN-only), fail2ban.
- `ansible/playbooks/02-k3s-cluster.yml` — K3s server (`--disable=traefik`, `wireguard-native` Flannel), Helm, NGINX Gateway Fabric (`Gateway API`), Argo Rollouts (Blue/Green), Argo CD, worker join.
- `ansible/playbooks/03-deploy-app.yml` — Stateful data services, DB migration job (`PreSync` hook), Blue/Green API/Web Rollouts, Gateway/HTTPRoutes, `cloudflared`, HPA, Argo CD Application.
- `ansible/playbooks/04-backups-and-monitoring.yml` — Environment-scoped nightly AES-256 encrypted R2 backups and `kube-prometheus-stack`.

## Quick Usage

Replace `<env>` with `dev`, `uat`, or `prod`.

### 1. Cloudflare resources (Terraform)

```powershell
cd terraform
Copy-Item env\<env>.tfvars.example env\<env>.tfvars
$env:CLOUDFLARE_API_TOKEN = "<token>"

terraform init
terraform workspace select -or-create <env>
terraform plan -var-file="env/<env>.tfvars"
terraform apply -var-file="env/<env>.tfvars"
terraform output -raw tunnel_token
```

For shared/production remote state, uncomment `backend "s3"` in `terraform/versions.tf` and pass `-backend-config="key=<env>/terraform.tfstate"` on `terraform init`.

### 2. Server inventory and secrets (Ansible, WSL2/Linux/macOS)

```bash
cd ansible
cp inventories/<env>/hosts.ini.example inventories/<env>/hosts.ini
cp inventories/<env>/group_vars/all.yml.example inventories/<env>/group_vars/all.yml
cp vault.yml.example inventories/<env>/group_vars/vault.yml

ssh-keyscan -H <server-lan-ip> >> ~/.ssh/known_hosts
ansible-vault encrypt inventories/<env>/group_vars/vault.yml
ansible-galaxy collection install community.general
```

### 3. Provision and deploy

```bash
ansible-playbook -i inventories/<env>/hosts.ini playbooks/site.yml --ask-vault-pass
```

### 4. Routine operations

Deploy updated images to a single environment:

```bash
ansible-playbook -i inventories/<env>/hosts.ini playbooks/03-deploy-app.yml --ask-vault-pass
```

Add worker nodes: append hosts under `[k3s_workers]` in `ansible/inventories/prod/hosts.ini` and re-run `playbooks/site.yml`.

Decrypt a backup archive:

```bash
openssl enc -d -aes-256-cbc -pbkdf2 -in <archive>.tar.gz.enc | tar -xzf -
```
