# k3s-onprem-infra

Terraform, Ansible, and Argo CD GitOps configuration for running a Next.js + NestJS + PostgreSQL + MinIO + Redis (BullMQ) stack across `dev`, `uat`, and `prod` on Ubuntu 24.04 LTS with K3s, Cloudflare Tunnel, NGINX Gateway Fabric, encrypted R2 backups, and Prometheus/Grafana monitoring.

For the full Proxmox 2-VM (`k3s-nonprod` + `k3s-prod`), Cloudflare, Ansible, Argo CD, backup/restore, and Phase 2 scaling runbook, see [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md).

## Ownership Split

- **`terraform/`** — Cloudflare Named Tunnel, DNS CNAMEs, Access policy, and R2 backup buckets with workspace matching and `prevent_destroy` (`terraform/env/{dev,uat,prod}.tfvars.example`).
- **`ansible/`** — Clean cluster/tenant split backed by shared defaults (`roles/common/defaults/main.yml`), pinned versions (`versions.yml`), and preflight secret assertions:
  - `playbooks/cluster.yml` — One-time host & cluster bootstrap per VM (`nonprod`, `prod`): OS/SSH hardening, role-scoped UFW, version-aware K3s/Helm, NGINX Gateway Fabric, Argo CD, and resource-bounded Prometheus/Grafana.
  - `playbooks/env.yml` — Per-environment tenant bootstrap (`dev`, `uat`, `prod`): namespace, hash-rolled secrets, hardened Postgres/MinIO/Redis, NGINX Gateway routes (`50m` upload cap), `cloudflared`, write-only R2 backups + restore verification, and Argo CD `Application`.
- **`charts/app/`** — Schema-validated Helm chart (`values.schema.json`, `templates/`, `values-{dev,uat,prod}.yaml`) synced automatically by **Argo CD** (`api`, `web`, `PreSync` DB migration Job, `HPA`, `PodDisruptionBudget`, `NetworkPolicy`).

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

### 2. Bootstrap clusters & environment tenants (Ansible, WSL2/Linux/macOS)

```bash
cd ansible
ansible-galaxy collection install community.general

# Shared nonprod VM (once) + dev & uat tenants
ansible-playbook -i inventories/nonprod/hosts.ini playbooks/cluster.yml --ask-vault-pass
ansible-playbook -i inventories/dev/hosts.ini     playbooks/env.yml     --ask-vault-pass
ansible-playbook -i inventories/uat/hosts.ini     playbooks/env.yml     --ask-vault-pass

# Dedicated prod VM (cluster + prod tenant together)
ansible-playbook -i inventories/prod/hosts.ini    playbooks/site.yml    --ask-vault-pass
```

### 3. Deploy & promote app releases (Argo CD GitOps)

Update `image.tag` in `charts/app/values-<env>.yaml` (manually or via GitHub Actions) and push to `main`. Argo CD pulls the commit outbound (0 open ports), renders the Helm chart, runs the `PreSync` migration Job, and rolls out `api` and `web` with zero downtime (`maxUnavailable: 0` + `preStop` drain).
