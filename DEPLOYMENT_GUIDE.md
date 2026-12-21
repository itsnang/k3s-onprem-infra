# On-Premise K3s Deployment & Setup Guide

End-to-end setup and operations guide for running `dev`, `uat`, and `prod` environments (`Next.js` + `NestJS` + `PostgreSQL 16` + `MinIO` + `ElasticMQ`) on **Proxmox VE + Ubuntu 24.04 LTS + K3s + NGINX Gateway Fabric + Argo Rollouts (Blue/Green) + Argo CD + Cloudflare Tunnel**.

## Environment Matrix

| | `dev` | `uat` | `prod` |
|---|---|---|---|
| **Proxmox VM** | `k3s-nonprod` (`<app>-dev`) | `k3s-nonprod` (`<app>-uat`) | `k3s-prod` (`<app>-prod`) |
| **Subdomains** | `dev-admin.*`, `dev-api.*`, `dev-media.*` | `uat-admin.*`, `uat-api.*`, `uat-media.*` | `admin.*`, `api.*`, `media.*` |
| **Git Branch** | `develop` | `uat` | `main` |
| **Replicas (HPA)** | `1` (`max: 2`) | `1` (`max: 3`) | `2` (`max: 6`) |
| **Swagger** | Enabled | Enabled | Disabled |
| **Blue/Green Promote** | Auto (`30s` soak) | Auto (`30s` soak) | Manual approval (`blue_green_auto_promote: false`) |
| **R2 Off-Site Backup** | Off | Nightly (`02:30`) | Nightly (`02:00`, 30d R2) |
| **Monitoring** | Shared (`uat` owns `k3s-nonprod`) | Prometheus + Grafana + Telegram | Prometheus + Grafana + Telegram + External Uptime |

---

## Prerequisites

- **Hardware (Phase 1):** 1 server running **Proxmox VE 8/9** (8+ threads, 32 GB RAM recommended for 2 VMs, 500 GB+ NVMe SSD).
- **Control machine:** Linux, macOS, or Windows WSL2 with `terraform >= 1.10`, `ansible`, and `ssh-keyscan`.
- **Cloudflare:** Managed domain (`Zone ID`, `Account ID`), API token with permissions:
  - Account: `Cloudflare Tunnel:Edit`, `Access: Apps and Policies:Edit`, `Workers R2 Storage:Edit`
  - Zone: `DNS:Edit`
- **Container registry:** GitHub PAT (`read:packages`) for private `ghcr.io` pulls + read-only repo token for Argo CD (if GitOps repo is private).
- **Telegram:** Bot token from `@BotFather` and Ops group chat ID (`-100...`).

---

## Step 1 — Create Ubuntu 24.04 VMs on Proxmox VE

Use **2 VMs** on a single Proxmox host so `dev`/`uat` upgrades never impact `prod`:

| VM | Purpose | vCPU | RAM (32 GB Host) | Disk (`virtio-scsi`, `discard=on`) | Static LAN IP |
|---|---|---|---|---|---|
| `k3s-nonprod` | Runs `dev` + `uat` namespaces | 4 (`host`) | 10 GB | 150 GB | `192.168.1.40` |
| `k3s-prod` | Dedicated `prod` K3s cluster | 6 (`host`) | 18 GB | 250+ GB | `192.168.1.50` |

Inside each fresh Ubuntu Server 24.04 LTS VM:
1. Enable SSH key authentication for your admin user (e.g. `ubuntu`) with passwordless `sudo`.
2. Install `qemu-guest-agent`:
   ```bash
   sudo apt update && sudo apt install -y qemu-guest-agent
   sudo systemctl enable --now qemu-guest-agent
   ```
3. Take a clean baseline snapshot (`pre-k3s-bootstrap`) in the Proxmox UI.

---

## Step 2 — Provision Cloudflare Edge & R2 Buckets (Terraform)

Run Terraform once per environment (`dev`, `uat`, `prod`) using separate workspaces (or separate remote S3/R2 state keys via `backend "s3"` in `terraform/versions.tf`).

```powershell
cd terraform
Copy-Item env\<env>.tfvars.example env\<env>.tfvars
# Edit env\<env>.tfvars: project, cloudflare_account_id, cloudflare_zone_id, domain

$env:CLOUDFLARE_API_TOKEN = "<cloudflare-api-token>"
terraform init
terraform workspace select -or-create <env>
terraform plan  -var-file="env/<env>.tfvars"
terraform apply -var-file="env/<env>.tfvars"

# Save this token for Step 3 (inventories/<env>/group_vars/vault.yml):
terraform output -raw tunnel_token
```

In Cloudflare Dashboard (**R2 → Manage R2 API Tokens**), create scoped Object Read & Write API keys for `<project>-uat-backups` and `<project>-prod-backups`.

---

## Step 3 — Configure Per-Environment Ansible Inventories & Vaults

Run Ansible from WSL2 Ubuntu, Linux, or macOS. Use a **separate Vault password** for `prod` vs `dev`/`uat`.

```bash
cd ansible
for env in dev uat prod; do
  cp inventories/$env/hosts.ini.example inventories/$env/hosts.ini
  cp inventories/$env/group_vars/all.yml.example inventories/$env/group_vars/all.yml
  cp inventories/$env/group_vars/vault.yml.example inventories/$env/group_vars/vault.yml
done

# Trust both VM SSH host keys once (host_key_checking stays enabled):
ssh-keyscan -H 192.168.1.40 192.168.1.50 >> ~/.ssh/known_hosts

# Install community.general collection once:
ansible-galaxy collection install community.general
```

For each environment (`dev`, `uat`, `prod`):
1. Edit `inventories/<env>/hosts.ini` with the target VM LAN IP.
2. Edit `inventories/<env>/group_vars/all.yml` (`app_name` must match `project` in `terraform/env/<env>.tfvars`, plus `domain`, image repos/tags, email sender, `r2_endpoint`, and `gitops_repo_url`).
3. Fill real secrets into `inventories/<env>/group_vars/vault.yml` (`openssl rand -hex 24`) and encrypt it:
   ```bash
   ansible-vault encrypt inventories/<env>/group_vars/vault.yml
   ```

---

## Step 4 — Bootstrap Non-Prod First, Then Prod

Always validate upgrades and new configurations on `k3s-nonprod` (`dev` → `uat`) before applying to `k3s-prod`:

```bash
cd ansible
ansible-playbook -i inventories/dev/hosts.ini  playbooks/site.yml --ask-vault-pass
ansible-playbook -i inventories/uat/hosts.ini  playbooks/site.yml --ask-vault-pass
ansible-playbook -i inventories/prod/hosts.ini playbooks/site.yml --ask-vault-pass
```

`ansible.cfg` intentionally omits a default inventory so every run requires an explicit `-i inventories/<env>/hosts.ini`.

---

## Step 5 — Verify Health & Seed Initial Data

SSH into each VM and check cluster resources:

```bash
sudo k3s kubectl -n <app>-<env> get pods,rollouts,gateway,httproute,hpa
sudo k3s kubectl -n nginx-gateway get pods
sudo k3s kubectl -n argo-rollouts get pods
sudo k3s kubectl -n argocd get pods
```

Seed initial departments and superadmin (first deploy per environment):

```bash
sudo k3s kubectl -n <app>-<env> exec svc/api -- npm run prod:departments
sudo k3s kubectl -n <app>-<env> exec svc/api -- \
  env EMAIL="admin@yourcompany.com" NAME="Super Admin" npm run prod:superadmin
```

Access Argo CD or Grafana locally over SSH port-forward (kept `ClusterIP`-only):

```bash
sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

ssh -L 8080:127.0.0.1:8080 ubuntu@192.168.1.50 \
  "sudo k3s kubectl -n argocd port-forward svc/argocd-server 8080:80"
```

Verify the environment-scoped nightly backup on `uat` / `prod`:

```bash
sudo systemctl start <app>-prod-backup.service
sudo journalctl -u <app>-prod-backup.service -n 30 --no-pager
```

---

## Step 6 — External Uptime Monitor (Office Power / ISP Alerts)

Configure one external check outside the office (Better Stack free tier or a 5-minute Cloudflare Worker Cron) pinging `https://api.<domain>/api/v1/public/...` and alerting your Ops Telegram group if the Proxmox host loses power or internet.

---

## Step 7 — Release Promotion, Blue/Green Cutover & Recovery

### Build Once, Promote Everywhere
1. **CI Build:** GitHub Actions builds one immutable image (`sha-<commit>`) and pushes it to `ghcr.io`.
2. **Dev (`develop`):** Argo CD syncs `<app>-dev` and auto-promotes Blue/Green after 30s health soak.
3. **UAT (`uat`):** Promote the exact same `sha-<commit>` tag via PR; QA verifies on `uat-admin.<domain>`.
4. **Prod (`main`):** Merge PR; Argo CD runs the `PreSync` migration Job and Argo Rollouts brings up 100% Green pods on `api-preview` / `web-preview` (paused for manual promotion when `blue_green_auto_promote: false`), then cuts live traffic over atomically while keeping Blue warm for 120s.

Promote a paused Prod rollout (via Argo CD UI or CLI):

```bash
kubectl argo rollouts promote api -n <app>-prod
kubectl argo rollouts promote web -n <app>-prod
```

### Rollback
- **Instant Blue/Green rollback:** revert the tag commit in Git, click **Abort / Rollback** in Argo CD, or run `kubectl argo rollouts undo api -n <app>-prod`.
- **Encrypted R2 backup restore:**
  ```bash
  openssl enc -d -aes-256-cbc -pbkdf2 -in <archive>.tar.gz.enc | tar -xzf -
  sudo k3s kubectl -n <app>-prod exec -i statefulset/postgres -- \
    pg_restore -U <postgres_user> -d <postgres_db> --clean --if-exists < postgres.dump
  ```
- **VM-level rollback:** snapshot the Proxmox VM before OS/K3s upgrades and roll back in Proxmox VE if needed.

---

## Step 8 — Phase 2: Scaling Prod to a 3-Node HA Data Center

1. Create Ubuntu 24.04 VMs on physical Server 2 and Server 3 with static LAN IPs.
2. Add them under `[k3s_workers]` in `ansible/inventories/prod/hosts.ini` and trust their SSH keys with `ssh-keyscan`.
3. Re-run `ansible-playbook -i inventories/prod/hosts.ini playbooks/site.yml --ask-vault-pass`.
4. Migrate stateful storage from `local-path` to **CloudNativePG** (`instances: 3` + continuous WAL → R2) and distributed MinIO or direct Cloudflare R2.
