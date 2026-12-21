# On-Premise K3s Deployment & Setup Guide

End-to-end setup and operations guide for running a containerized web stack (`Next.js` + `NestJS` + `PostgreSQL 16` + `MinIO` + `ElasticMQ`) on **Proxmox VE + Ubuntu 24.04 LTS + K3s + NGINX Gateway Fabric + Argo CD + Cloudflare Tunnel**.

## Architecture Summary

- **Hypervisor:** Proxmox VE on a single server (Phase 1), expanding to 3 physical nodes (Phase 2).
- **Ingress:** Outbound `cloudflared` pods → **NGINX Gateway Fabric** (`Gateway API` `v2.9.2`, `ClusterIP`-only, `CF-Connecting-IP` rate limit, zero open router ports).
- **CI/CD (GitOps Pull + Blue/Green):** GitHub Actions builds and pushes images to `ghcr.io` → **Argo CD** polls Git outbound, runs the `PreSync` DB migration Job, and **Argo Rollouts** executes a Blue/Green cutover (`api`/`web` active + preview services, 120s warm Blue window for 1-second rollback).
- **Backups & Alerts:** Nightly AES-256 encrypted backups to Cloudflare R2 + `kube-prometheus-stack` → Telegram alerts + external uptime check for office power/ISP outages.

---

## Prerequisites

- **Hardware (Phase 1):** 1 server running **Proxmox VE 8/9** (8+ threads, 16–32 GB RAM, 500 GB+ NVMe SSD).
- **Control machine:** Linux, macOS, or Windows WSL2 with `terraform >= 1.10`, `ansible`, and `ssh-keyscan`.
- **Cloudflare:** Managed domain (`Zone ID`, `Account ID`), API token with permissions:
  - Account: `Cloudflare Tunnel:Edit`, `Access: Apps and Policies:Edit`, `Workers R2 Storage:Edit`
  - Zone: `DNS:Edit`
- **Container registry:** GitHub PAT (`read:packages`) for private `ghcr.io` pulls + read-only repo token for Argo CD (if GitOps repo is private).
- **Telegram:** Bot token from `@BotFather` and target Ops group chat ID (`-100...`).

---

## Step 1 — Create the Ubuntu 24.04 VM on Proxmox VE

Create 1 VM for Phase 1 (`k3s-node-1`):

| Setting | Recommended (16 GB Host) | Recommended (32 GB Host) |
|---|---|---|
| OS | Ubuntu Server 24.04 LTS | Ubuntu Server 24.04 LTS |
| CPU | 4–6 vCPU (`host` type) | 6–8 vCPU (`host` type) |
| RAM | 12 GB | 24 GB |
| Disk | 200+ GB (`virtio-scsi`, `discard=on`, SSD emulation) | 300+ GB (`virtio-scsi`, `discard=on`, SSD emulation) |
| Network | Static LAN IP (e.g. `192.168.1.50/24`), bridged `vmbr0` | Static LAN IP (e.g. `192.168.1.50/24`), bridged `vmbr0` |

Inside the fresh VM:
1. Enable SSH key authentication for your admin user (e.g. `ubuntu`) with passwordless `sudo`.
2. Install `qemu-guest-agent`:
   ```bash
   sudo apt update && sudo apt install -y qemu-guest-agent
   sudo systemctl enable --now qemu-guest-agent
   ```
3. In the Proxmox UI, take a clean baseline VM snapshot (`pre-k3s-bootstrap`).

---

## Step 2 — Provision Cloudflare Edge & R2 Bucket (Terraform)

Run Terraform manually from `terraform/`. For shared/production state, uncomment the encrypted `backend "s3"` block in `terraform/versions.tf` before running `terraform init`.

```powershell
cd terraform
Copy-Item terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:
- Set `project` (short slug, e.g. `myapp` — must match `app_name` in Ansible), `env` (`prod`), `cloudflare_account_id`, `cloudflare_zone_id`, and `domain`.
- Keep `enable_zero_trust_access = true` to gate `admin.<domain>` behind `@yourcompany.com` email login.
- Keep `enable_r2_backup_bucket = true` to create `<project>-<env>-backups` in R2.

Apply and capture the tunnel token:

```powershell
$env:CLOUDFLARE_API_TOKEN = "<cloudflare-api-token>"
terraform init
terraform plan
terraform apply

terraform output -raw tunnel_token
```

In the Cloudflare Dashboard (**R2 → Manage R2 API Tokens**), create an Object Read & Write token scoped to the `<project>-<env>-backups` bucket and save the Access Key ID and Secret Access Key for Step 3.

---

## Step 3 — Configure Ansible Inventory & Encrypted Vault

Run Ansible from WSL2 Ubuntu, Linux, or macOS:

```bash
cd ansible
cp inventory/hosts.ini.example inventory/hosts.ini
cp group_vars/all.yml.example group_vars/all.yml
cp group_vars/vault.yml.example group_vars/vault.yml
```

1. **Edit `inventory/hosts.ini`** with your Proxmox Ubuntu VM's static LAN IP under `[k3s_server]`.
2. **Trust the SSH host key once** (`host_key_checking` stays enabled):
   ```bash
   ssh-keyscan -H 192.168.1.50 >> ~/.ssh/known_hosts
   ```
3. **Edit `group_vars/all.yml`**:
   - Match `app_name` and `env` to `project` and `env` from `terraform.tfvars`.
   - Set `domain`, `lan_cidr`, `api_image_repo`, `api_image_tag`, `web_image_repo`, `web_image_tag`.
   - Set `mail_from`, `mail_from_name` (and `mail_ses_region` if using AWS SESv2 instead of Resend).
   - Set `r2_endpoint` (`https://<CLOUDFLARE_ACCOUNT_ID>.r2.cloudflarestorage.com`).
   - Set `gitops_repo_url`, `gitops_target_revision`, and `gitops_path` if using Argo CD auto-sync.
4. **Edit `group_vars/vault.yml`** with generated secrets (`openssl rand -hex 24`), `vault_cloudflare_tunnel_token`, `vault_registry_password`, `vault_gitops_repo_token`, email API key, backup encryption passphrase, R2 keys, Telegram token/chat ID, and Grafana password.
5. **Encrypt `vault.yml`** and install the required collection:
   ```bash
   ansible-vault encrypt group_vars/vault.yml
   ansible-galaxy collection install community.general
   ```

---

## Step 4 — Bootstrap OS, K3s, NGINX Gateway Fabric, Argo CD & App

Run the full site playbook:

```bash
cd ansible
ansible-playbook playbooks/site.yml --ask-vault-pass
```

This runs 4 idempotent playbooks in order:
1. `01-base-harden.yml` — timezone, unattended security upgrades, swap off, `overlay`/`br_netfilter` modules, sysctl, UFW (LAN-only SSH/K3s + pod routing, zero public HTTP/HTTPS ports), `fail2ban`.
2. `02-k3s-cluster.yml` — pinned K3s (`--disable=traefik`, `--flannel-backend=wireguard-native`), Helm 3, Gateway API CRDs + **NGINX Gateway Fabric**, **Argo Rollouts** (Blue/Green), **Argo CD**, and any `[k3s_workers]` nodes.
3. `03-deploy-app.yml` — namespace, transient ConfigMap/Secrets + registry `imagePullSecret` (deleted from staging disk immediately after apply), PostgreSQL 16, MinIO (`s3:GetObject`-only public policy), ElasticMQ, DB migration Job, Blue/Green `api` + `web` Rollouts, NGINX `Gateway`/`HTTPRoute`s + `CF-Connecting-IP` rate limit, `cloudflared`, HPA, and Argo CD `Application`.
4. `04-backups-and-monitoring.yml` — nightly AES-256 encrypted Postgres + MinIO backup to R2 (`systemd` timer + Telegram failure alert) and pinned `kube-prometheus-stack` with Alertmanager → Telegram (`Watchdog` silenced).

---

## Step 5 — Verify Cluster Health & Seed Initial Data

SSH into the K3s VM and verify workloads:

```bash
sudo k3s kubectl -n <app>-prod get pods,rollouts,gateway,httproute,hpa
sudo k3s kubectl -n nginx-gateway get pods
sudo k3s kubectl -n argo-rollouts get pods
sudo k3s kubectl -n argocd get pods
```

Confirm:
- `https://admin.<domain>/login` prompts for Cloudflare Zero Trust email login and loads the portal.
- `https://api.<domain>/api/v1/public/...` responds and blocks non-public paths with `404`.
- `https://media.<domain>/` returns `404` (bucket listing blocked), while valid public object URLs and private presigned URLs load cleanly.

Seed initial departments and superadmin (first deploy only):

```bash
sudo k3s kubectl -n <app>-prod exec svc/api -- npm run prod:departments
sudo k3s kubectl -n <app>-prod exec svc/api -- \
  env EMAIL="admin@yourcompany.com" NAME="Super Admin" npm run prod:superadmin
```

Access **Argo CD** or **Grafana** locally over SSH port-forward (kept `ClusterIP`-only, never exposed publicly):

```bash
# Argo CD initial admin password
sudo k3s kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

# Port-forward from your laptop (via SSH tunnel)
ssh -L 8080:127.0.0.1:8080 ubuntu@192.168.1.50 \
  "sudo k3s kubectl -n argocd port-forward svc/argocd-server 8080:80"
```

Test the nightly backup manually once to confirm R2 upload works:

```bash
sudo systemctl start <app>-backup.service
sudo journalctl -u <app>-backup.service -n 30 --no-pager
```

---

## Step 6 — Add External Uptime Monitoring (Power / ISP Outage Alert)

Prometheus runs inside your office server, so if office power or internet goes down, it cannot alert you. Configure one external check outside the office:

- **Better Stack / UptimeRobot (free tier):** monitor `https://api.<domain>/api/v1/public/...` (or a public health route) every 3–5 minutes and connect your Ops Telegram group webhook/bot.
- **Or Cloudflare Worker Cron:** schedule a 5-minute cron trigger in Cloudflare Workers that `fetch()`es your public endpoint and posts to your Telegram bot on non-200 or timeout.

---

## Step 7 — Day-2 Operations, Rollback & Disaster Recovery

### Release a New Version (Blue/Green)
- **With Argo CD (recommended):** GitHub Actions builds and pushes `sha-<commit>` to `ghcr.io` and updates the image tag in your GitOps repo. Argo CD polls Git outbound, runs the `PreSync` migration Job, and Argo Rollouts brings up 100% Green pods on `api-preview` / `web-preview`, waits `autoPromotionSeconds: 30` (or pauses for manual approval if `blue_green_auto_promote: false`), and cuts 100% of live traffic over atomically while keeping Blue warm for 120s.
- **Manual Ansible deploy:** update `api_image_tag` / `web_image_tag` in `ansible/group_vars/all.yml` and run:
  ```bash
  ansible-playbook playbooks/03-deploy-app.yml --ask-vault-pass
  ```

### Rollback
- **Instant Blue/Green rollback (within 120s warm window or anytime via Argo Rollouts / Argo CD):**
  - Revert the tag commit in Git (Argo CD auto-syncs) or click **Abort / Rollback** in the Argo CD UI.
  - Or from CLI (with `kubectl-argo-rollouts` plugin):
    ```bash
    kubectl argo rollouts undo api -n <app>-prod
    kubectl argo rollouts undo web -n <app>-prod
    ```
- **VM-level rollback (before major OS/K3s upgrades):** take a Proxmox snapshot before patching and roll back from Proxmox VE if needed.

### Restore an Encrypted Off-Site Backup from Cloudflare R2

1. Download the `.tar.gz.enc` archive from R2 (`<bucket>/<env>/...`).
2. Decrypt and extract with your vault `BACKUP_PASSPHRASE`:
   ```bash
   openssl enc -d -aes-256-cbc -pbkdf2 -in <archive>.tar.gz.enc | tar -xzf -
   ```
3. Restore PostgreSQL:
   ```bash
   sudo k3s kubectl -n <app>-prod exec -i statefulset/postgres -- \
     pg_restore -U <postgres_user> -d <postgres_db> --clean --if-exists < postgres.dump
   ```
4. Restore MinIO buckets (`minio-public/` and `minio-private/`) using `rclone sync` back to `minio-local`.

---

## Step 8 — Phase 2: Scaling to a 3-Node HA Data Center

When you add physical Server 2 and Server 3:

1. Create an Ubuntu 24.04 VM on each new Proxmox server with a static LAN IP and SSH key.
2. Add the new node IPs under `[k3s_workers]` in `ansible/inventory/hosts.ini` and trust their host keys via `ssh-keyscan`.
3. Re-run `ansible-playbook playbooks/site.yml --ask-vault-pass`.
   - Playbook `01` hardens the new nodes and opens LAN-only WireGuard/K3s ports.
   - Playbook `02` automatically joins them to the K3s cluster over encrypted Flannel WireGuard.
   - Stateless `web`, `api`, and `cloudflared` pods automatically schedule across nodes and scale via HPA.
4. For stateful high availability in Phase 2, migrate single-node `local-path` PVCs to **CloudNativePG** (`instances: 3` with continuous WAL archiving to R2) and distributed MinIO or direct Cloudflare R2 storage.
