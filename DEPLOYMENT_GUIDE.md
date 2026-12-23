# On-Premise K3s Deployment & Setup Guide

End-to-end setup and operations guide for running `dev`, `uat`, and `prod` (`Next.js` + `NestJS` + `PostgreSQL 16` + `MinIO` + `Redis / BullMQ`) on **Proxmox VE + Ubuntu 24.04 LTS + K3s + NGINX Gateway Fabric + Argo CD + Cloudflare Tunnel**.

## Environment Matrix

| | `dev` | `uat` | `prod` |
|---|---|---|---|
| **Proxmox VM** | `k3s-nonprod` (`app-dev`) | `k3s-nonprod` (`app-uat`) | `k3s-prod` (`app-prod`) |
| **Subdomains** | `dev-admin.*`, `dev-api.*`, `dev-media.*` | `uat-admin.*`, `uat-api.*`, `uat-media.*` | `admin.*`, `api.*`, `media.*` |
| **Kustomize Overlay** | `k8s/overlays/dev` | `k8s/overlays/uat` | `k8s/overlays/prod` |
| **Replicas (HPA)** | `1` (`max: 2`) | `1` (`max: 3`) | `2` (`max: 6`) |
| **Swagger** | Enabled | Enabled | Disabled |
| **R2 Off-Site Backup** | Off | Nightly (`02:30`) | Nightly (`02:00`, 30d R2) |
| **Monitoring** | Shared (`uat` owns `k3s-nonprod`) | Prometheus + Grafana + Telegram | Prometheus + Grafana + Telegram + External Uptime |

---

## Prerequisites

- **Hardware (Phase 1):** 1 server running **Proxmox VE 8/9** (8+ threads, 32 GB RAM recommended for 2 VMs, 500 GB+ NVMe SSD).
- **Control machine:** Linux, macOS, or Windows WSL2 with `terraform >= 1.10`, `ansible`, and `ssh-keyscan`.
- **Cloudflare:** Managed domain (`Zone ID`, `Account ID`), API token with `Tunnel:Edit`, `Access:Edit`, `R2:Edit`, `DNS:Edit`.
- **GitHub:** PAT with `read:packages` (for `ghcr.io`) and read-only repo token for Argo CD (if private).
- **Telegram:** Bot token from `@BotFather` and Ops group chat ID (`-100...`).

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

In Cloudflare Dashboard (**R2 → Manage R2 API Tokens**), create Object Read & Write API keys for `<project>-uat-backups` and `<project>-prod-backups`.

---

## Step 3 — Configure Ansible Inventories & Encrypted Vaults

Run from WSL2 Ubuntu, Linux, or macOS (use a separate Vault password for `prod`):

```bash
cd ansible
for env in dev uat prod; do
  cp inventories/$env/hosts.ini.example inventories/$env/hosts.ini
  cp inventories/$env/group_vars/all.yml.example inventories/$env/group_vars/all.yml
  cp vault.yml.example inventories/$env/group_vars/vault.yml
done

ssh-keyscan -H 192.168.1.40 192.168.1.50 >> ~/.ssh/known_hosts
ansible-galaxy collection install community.general
```

For each environment:
1. Edit `inventories/<env>/hosts.ini` with the target VM LAN IP.
2. Edit `inventories/<env>/group_vars/all.yml` (`app_name`, `domain`, `gitops_repo_url`, email sender, `r2_endpoint`).
3. Fill secrets in `inventories/<env>/group_vars/vault.yml` (`openssl rand -hex 24`) and encrypt:
   ```bash
   ansible-vault encrypt inventories/<env>/group_vars/vault.yml
   ```
4. Update `newName` and `newTag` in `k8s/overlays/<env>/kustomization.yaml` (and match `namespace:` to `<app_name>-<env>`), then push to `main`.

---

## Step 4 — Bootstrap Non-Prod First, Then Prod

```bash
cd ansible
ansible-playbook -i inventories/dev/hosts.ini  playbooks/site.yml --ask-vault-pass
ansible-playbook -i inventories/uat/hosts.ini  playbooks/site.yml --ask-vault-pass
ansible-playbook -i inventories/prod/hosts.ini playbooks/site.yml --ask-vault-pass
```

Ansible sets up Ubuntu, K3s, NGINX Gateway Fabric, Argo CD, secrets, Postgres, MinIO, Redis, Gateway routes, `cloudflared`, backups, and monitoring. Argo CD immediately pulls `k8s/overlays/<env>`, runs the `PreSync` migration Job, and starts `api` + `web`.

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

Test the nightly backup manually once:

```bash
sudo systemctl start app-prod-backup.service
sudo journalctl -u app-prod-backup.service -n 30 --no-pager
```

---

## Step 6 — External Uptime Monitor (Office Power / ISP Alerts)

Add one external uptime monitor outside the office (Better Stack free tier or a 5-minute Cloudflare Worker Cron) checking `https://api.<domain>/api/v1/public/...` and alerting your Ops Telegram group if the office loses power or internet.

---

## Step 7 — Day-2 Releases, Rollback & Backup Restore

### Release & Promotion (GitOps)
1. GitHub Actions builds and pushes one immutable image (`sha-<commit>`) to `ghcr.io`.
2. Bump `newTag` in `k8s/overlays/dev/kustomization.yaml` → Argo CD syncs `dev` automatically.
3. Promote the same `sha-<commit>` tag via PR to `k8s/overlays/uat/kustomization.yaml` → QA verifies.
4. Promote via PR to `k8s/overlays/prod/kustomization.yaml` → Argo CD runs `PreSync` migrations and rolls out `api` + `web` with zero downtime (`maxUnavailable: 0`).

### Rollback
- **GitOps rollback:** `git revert` the tag commit in `k8s/overlays/<env>/kustomization.yaml` (Argo CD auto-syncs back).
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
3. Re-run `ansible-playbook -i inventories/prod/hosts.ini playbooks/site.yml --ask-vault-pass`.
4. Migrate stateful storage from `local-path` to **CloudNativePG** (`instances: 3` + WAL → R2) and distributed MinIO or direct Cloudflare R2.
