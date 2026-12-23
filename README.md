# k3s-onprem-infra

Terraform, Ansible, and Argo CD GitOps configuration for running a Next.js + NestJS + PostgreSQL + MinIO + Redis (BullMQ) stack across `dev`, `uat`, and `prod` on Ubuntu 24.04 LTS with K3s, Cloudflare Tunnel, NGINX Gateway Fabric, encrypted R2 backups, and Prometheus/Grafana/Telegram alerting.

For the full Proxmox 2-VM (`k3s-nonprod` + `k3s-prod`), Cloudflare, Ansible, Argo CD, backup/restore, and Phase 2 scaling runbook, see [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md).

## Ownership Split

- **`terraform/`** — Cloudflare Named Tunnel, DNS CNAMEs, Access policy, and R2 backup buckets (`terraform/env/{dev,uat,prod}.tfvars.example`).
- **`ansible/`** — One-time OS hardening, K3s (`--disable=traefik`, WireGuard), NGINX Gateway Fabric, Argo CD, stateful data services (Postgres, MinIO, Redis), secrets, Gateway routes, `cloudflared`, backups, and monitoring.
- **`k8s/`** — Plain Kubernetes + Kustomize manifests (`k8s/base/` + `k8s/overlays/{dev,uat,prod}/`) synced automatically by **Argo CD** (`api`, `web`, `PreSync` DB migration Job, `HPA`).

## Quick Usage

Replace `<env>` with `dev`, `uat`, or `prod`.

### 1. Cloudflare resources (Terraform)

```powershell
cd terraform
Copy-Item env\<env>.tfvars.example env\<env>.tfvars
$env:CLOUDFLARE_API_TOKEN = "<token>"

terraform init
terraform workspace select -or-create <env>
terraform plan  -var-file="env/<env>.tfvars"
terraform apply -var-file="env/<env>.tfvars"
terraform output -raw tunnel_token
```

### 2. Bootstrap server & platform layer (Ansible, WSL2/Linux/macOS)

```bash
cd ansible
cp inventories/<env>/hosts.ini.example inventories/<env>/hosts.ini
cp inventories/<env>/group_vars/all.yml.example inventories/<env>/group_vars/all.yml
cp vault.yml.example inventories/<env>/group_vars/vault.yml

ssh-keyscan -H <server-lan-ip> >> ~/.ssh/known_hosts
ansible-vault encrypt inventories/<env>/group_vars/vault.yml
ansible-galaxy collection install community.general

ansible-playbook -i inventories/<env>/hosts.ini playbooks/site.yml --ask-vault-pass
```

### 3. Deploy & promote app releases (Argo CD GitOps)

Update `newTag` in `k8s/overlays/<env>/kustomization.yaml` (manually or via GitHub Actions) and push to `main`. Argo CD pulls the commit outbound (0 open ports), runs the `PreSync` migration Job, and rolls out `api` and `web` with zero downtime (`maxUnavailable: 0`).
