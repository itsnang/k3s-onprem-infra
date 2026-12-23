# On-Premise K3s Deployment & Setup Guide

End-to-end setup and operations guide for running `dev`, `uat`, and `prod` (`Next.js` + `NestJS` + `PostgreSQL 16` + `MinIO` + `Redis / BullMQ`) on **Proxmox VE + Ubuntu 24.04 LTS + K3s + NGINX Gateway Fabric + Argo CD + Cloudflare Tunnel**.

## Environment Matrix

| | `dev` | `uat` | `prod` |
|---|---|---|---|
| **Proxmox VM** | `k3s-nonprod` (`app-dev`) | `k3s-nonprod` (`app-uat`) | `k3s-prod` (`app-prod`) |
| **Subdomains** | `dev-admin.*`, `dev-api.*`, `dev-media.*` | `uat-admin.*`, `uat-api.*`, `uat-media.*` | `admin.*`, `api.*`, `media.*` |
| **Helm Values** | `charts/app/values-dev.yaml` | `charts/app/values-uat.yaml` | `charts/app/values-prod.yaml` |
| **Replicas (HPA)** | `1` (`max: 2`) | `1` (`max: 3`) | `2` (`max: 6`) |
| **Swagger** | Enabled | Enabled | Disabled |
| **R2 Off-Site Backup** | Off | Nightly (`02:30`) | Nightly (`02:00`, 30d R2) |
| **Monitoring** | Shared (`uat` owns `k3s-nonprod`) | Prometheus + Grafana | Prometheus + Grafana + External Uptime |

---

## Prerequisites

- **Hardware (Phase 1):** 1 server running **Proxmox VE 8/9** (8+ threads, 32 GB RAM recommended for 2 VMs, 500 GB+ NVMe SSD).
- **Control machine:** Linux, macOS, or Windows WSL2 with `terraform >= 1.10`, `ansible`, and `ssh-keyscan`.
- **Cloudflare:** Managed domain (`Zone ID`, `Account ID`), API token with `Tunnel:Edit`, `Access:Edit`, `R2:Edit`, `DNS:Edit`.
- **GitHub:** PAT with `read:packages` (for `ghcr.io`) and read-only repo token for Argo CD (if private).

---

## Step 1 — Create 2 Ubuntu 24.04 VMs on Proxmox VE

| VM | Purpose | vCPU | RAM (32 GB Host) | Disk (`virtio-scsi`, `discard=on`) | Static LAN IP |
|---|---|---|---|---|---|
| `k3s-nonprod` | Runs `dev` + `uat` namespaces | 4 (`host`) | 10 GB | 150 GB | `192.168.1.40` |
| `k3s-prod` | Dedicated `prod` K3s cluster | 6 (`host`) | 18 GB | 250+ GB | `192.168.1.50` |

Inside each fresh Ubuntu Server 24.04 LTS VM:
1. Enable SSH key login for your admin user (`ubuntu`) with passwordless `sudo`.
2. Install QEMU guest agent:
   ```bash
   sudo apt update && sudo apt install -y qemu-guest-agent
   sudo systemctl enable --now qemu-guest-agent
   ```
3. Take a clean baseline snapshot (`pre-k3s-bootstrap`) in Proxmox VE.

---

## Step 2 — Provision Cloudflare Edge & R2 Buckets (Terraform)

Run once per environment (`dev`, `uat`, `prod`) using separate workspaces (or remote S3/R2 state in `terraform/versions.tf`):

```powershell
cd terraform
Copy-Item env\<env>.tfvars.example env\<env>.tfvars
# Edit env\<env>.tfvars: project, cloudflare_account_id, cloudflare_zone_id, domain

$env:CLOUDFLARE_API_TOKEN = "<cloudflare-api-token>"
terraform init
terraform workspace select -or-create <env>
terraform plan  -var-file="env/<env>.tfvars"
terraform apply -var-file="env/<env>.tfvars"

terraform output -raw tunnel_token
```

In Cloudflare Dashboard (**R2 → Manage R2 API Tokens**), create **Object Write-Only** API keys for `<project>-uat-backups` and `<project>-prod-backups` (so a compromised server cannot delete off-site backups), and add a **30-day Object Lifecycle expiration rule** on each bucket's `<env>/` prefix.

---

## Step 3 — Configure Ansible Inventories & Encrypted Vaults

Run from WSL2 Ubuntu, Linux, or macOS (use a separate Vault password for `prod`):

```bash
cd ansible
for inv in nonprod dev uat prod; do
  cp inventories/$inv/hosts.ini.example inventories/$inv/hosts.ini
  cp inventories/$inv/group_vars/all.yml.example inventories/$inv/group_vars/all.yml
  cp vault.yml.example inventories/$inv/group_vars/vault.yml
done

ssh-keyscan -H 192.168.1.40 192.168.1.50 >> ~/.ssh/known_hosts
ansible-galaxy collection install community.general
```

Shared defaults live in `ansible/roles/common/defaults/main.yml` and pinned tool/image versions live in `ansible/versions.yml`. For each inventory:
1. Edit `inventories/<inv>/hosts.ini` with the target VM LAN IP.
2. Edit only the overrides in `inventories/<inv>/group_vars/all.yml` (`domain`, `gitops_repo_url`, `registry_username`, `r2_endpoint`).
3. Fill secrets in `inventories/<inv>/group_vars/vault.yml` (`openssl rand -hex 24`) and encrypt (preflight checks fail fast on `"CHANGE_ME"` or empty required secrets):
   ```bash
   ansible-vault encrypt inventories/<inv>/group_vars/vault.yml
   ```
4. Update `api.image.repository` / `web.image.repository` in `charts/app/values.yaml` and `image.tag` in `charts/app/values-<env>.yaml`, then push to `main`.

---

## Step 4 — Bootstrap Clusters First, Then Environment Tenants

```bash
cd ansible
# 1. Bootstrap shared k3s-nonprod VM once, then apply dev and uat tenants
ansible-playbook -i inventories/nonprod/hosts.ini playbooks/cluster.yml --ask-vault-pass
ansible-playbook -i inventories/dev/hosts.ini     playbooks/env.yml     --ask-vault-pass
ansible-playbook -i inventories/uat/hosts.ini     playbooks/env.yml     --ask-vault-pass

# 2. Bootstrap dedicated k3s-prod VM (cluster + prod tenant)
ansible-playbook -i inventories/prod/hosts.ini    playbooks/site.yml    --ask-vault-pass
```

`cluster.yml` sets up Ubuntu/SSH hardening, role-scoped UFW, version-aware K3s/Helm, NGINX Gateway Fabric, Argo CD, and resource-bounded Prometheus/Grafana. `env.yml` sets up namespace secrets, Postgres, MinIO, Redis, Gateway routes (`50m` upload limit), `cloudflared`, backups, and the Argo CD `Application` syncing `charts/app` with `values-<env>.yaml`. (Pass `-e allow_os_upgrade=true` to `cluster.yml` when you intentionally want to run `apt upgrade`.)

---

## Step 5 — Verify Cluster Health & Seed Initial Data

```bash
sudo k3s kubectl -n app-<env> get pods,gateway,httproute,hpa
sudo k3s kubectl -n nginx-gateway get pods
sudo k3s kubectl -n argocd get pods,applications
```

Seed initial departments and superadmin (first deploy per environment):

```bash
sudo k3s kubectl -n app-<env> exec deploy/api -- npm run prod:departments
sudo k3s kubectl -n app-<env> exec deploy/api -- \
  env EMAIL="admin@yourcompany.com" NAME="Super Admin" npm run prod:superadmin
```

Open the Argo CD UI locally over SSH port-forward (kept `ClusterIP`-only):

```bash
sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

ssh -L 8080:127.0.0.1:8080 ubuntu@192.168.1.50 \
  "sudo k3s kubectl -n argocd port-forward svc/argocd-server 8080:80"
```

Test the nightly backup and automated restore-verification drill once:

```bash
sudo systemctl start app-prod-backup.service
sudo journalctl -u app-prod-backup.service -n 30 --no-pager
sudo /usr/local/bin/app-prod-verify-backup.sh
```

---

## Step 6 — External Uptime Monitor (Office Power / ISP Alerts)

Add one external uptime monitor outside the office (Better Stack free tier or a 5-minute Cloudflare Worker Cron) checking `https://api.<domain>/api/v1/public/...` so you get alerted if the office loses power or internet.

---

## Step 7 — Day-2 Releases, Rollback & Backup Restore

### Release & Promotion (GitOps)
1. GitHub Actions builds and pushes one immutable image (`sha-<commit>`) to `ghcr.io`.
2. Bump `image.tag` in `charts/app/values-dev.yaml` → Argo CD syncs `dev` automatically.
3. Promote the same `sha-<commit>` tag via PR to `charts/app/values-uat.yaml` → QA verifies.
4. Promote via PR to `charts/app/values-prod.yaml` → Argo CD renders Helm, runs `PreSync` migrations, and rolls out `api` + `web` with zero downtime (`maxUnavailable: 0`).

### Rollback
- **GitOps rollback:** `git revert` the tag commit in `charts/app/values-<env>.yaml` (Argo CD auto-syncs back).
- **Encrypted R2 backup restore:**
  ```bash
  openssl enc -d -aes-256-cbc -pbkdf2 -in <archive>.tar.gz.enc | tar -xzf -
  sudo k3s kubectl -n app-prod exec -i statefulset/postgres -- \
    pg_restore -U <postgres_user> -d <postgres_db> --clean --if-exists < postgres.dump
  ```
- **VM-level rollback:** snapshot the Proxmox VM before OS/K3s upgrades and roll back in Proxmox VE if needed.

---

## Step 8 — Phase 2: Scaling Prod to a 3-Node HA Data Center

1. Create Ubuntu 24.04 VMs on physical Server 2 and Server 3 with static LAN IPs.
2. Add them under `[k3s_workers]` in `ansible/inventories/prod/hosts.ini` and trust SSH keys with `ssh-keyscan`.
3. Re-run `ansible-playbook -i inventories/prod/hosts.ini playbooks/cluster.yml --ask-vault-pass`.
4. Migrate stateful storage from `local-path` to **CloudNativePG** (`instances: 3` + WAL → R2) and distributed MinIO or direct Cloudflare R2.
