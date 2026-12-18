# On-Premise K3s Infrastructure (Terraform + Ansible)

Self-hosted, horizontally scalable **K3s** infrastructure for full-stack web applications (`Next.js` + `NestJS API` + `PostgreSQL 16` + `MinIO` + `ElasticMQ`) with **Cloudflare Tunnel**, **Traefik Ingress**, **Resend / AWS SESv2 email**, **Prometheus/Grafana/Telegram monitoring**, and **encrypted nightly Cloudflare R2 backups**.

- **Day 1:** Runs on **1 Ubuntu 24.04 LTS server** (desktop or Mini PC, 16–32 GB RAM) with zero open office router ports.
- **Scale Up (Data Center):** Add Server 2 / Server 3 to `ansible/inventory/hosts.ini` under `[k3s_workers]` and re-run `site.yml` — zero application rewrite.

---

## Repository Layout

```text
k3s-onprem-infra/
├── terraform/                          # Manual IaC: Cloudflare Tunnel, DNS, Zero Trust Access, R2 backup bucket
│   ├── versions.tf
│   ├── variables.tf
│   ├── cloudflare.tf
│   ├── outputs.tf
│   └── terraform.tfvars.example
└── ansible/                            # Server hardening, K3s cluster, app deploy, backups & monitoring
    ├── ansible.cfg
    ├── inventory/hosts.ini.example
    ├── group_vars/
    │   ├── all.yml.example
    │   └── vault.yml.example
    ├── playbooks/
    │   ├── site.yml                    # Runs 01 -> 04 in order
    │   ├── 01-base-harden.yml          # Ubuntu updates, UFW (LAN only), fail2ban, disable swap, sysctl
    │   ├── 02-k3s-cluster.yml          # Pinned K3s server (Traefik + Metrics Server + WireGuard) + auto-join workers
    │   ├── 03-deploy-app.yml           # Postgres, MinIO, ElasticMQ, migrations, API/Web, Traefik, cloudflared, HPA
    │   └── 04-backups-and-monitoring.yml # Nightly encrypted R2 backups + Prometheus/Grafana/Telegram alerts
    └── templates/
        ├── k8s/                        # K3s manifests (StatefulSets, RollingUpdate Deployments, Traefik, HPA)
        ├── backup-app.sh.j2
        └── prometheus-values.yaml.j2
```

---

## Step-by-Step Deployment Runbook

### Step 1 — Provision Cloudflare Edge & R2 Backup Bucket (Terraform — Manual Apply)
*(Optional for team/production safety: uncomment the encrypted `backend "s3"` block in `terraform/versions.tf` so `terraform.tfstate` — which stores the sensitive `tunnel_token` — lives in Cloudflare R2 or AWS S3 instead of local disk.)*

```powershell
cd terraform
Copy-Item terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your Cloudflare Account ID, Zone ID, and company domain

$env:CLOUDFLARE_API_TOKEN = "YOUR_CLOUDFLARE_API_TOKEN"
terraform init
terraform plan
terraform apply

# Copy the sensitive tunnel token for Step 2:
terraform output -raw tunnel_token
```

### Step 2 — Configure Ansible Inventory & Encrypted Vault Secrets
*(Run Ansible from WSL2 Ubuntu, Linux, or macOS — Ansible control node requires Linux/WSL2.)*

```bash
cd ansible
cp inventory/hosts.ini.example inventory/hosts.ini
cp group_vars/all.yml.example group_vars/all.yml
cp group_vars/vault.yml.example group_vars/vault.yml

# 1. Edit inventory/hosts.ini with your Ubuntu 24.04 server LAN IP
# 2. Trust the server SSH host key once (host_key_checking stays enabled for security):
ssh-keyscan -H <SERVER_LAN_IP> >> ~/.ssh/known_hosts
# 3. Edit group_vars/all.yml with your domain, image repos/tags, and email sender settings
# 4. Edit group_vars/vault.yml with strong passwords, tunnel token, Resend/SES key, R2 keys & Telegram bot token

# Encrypt vault.yml (never leave plaintext secrets on disk!)
ansible-vault encrypt group_vars/vault.yml

# Install Ansible community.general collection (once)
ansible-galaxy collection install community.general
```

### Step 3 — Bootstrap Ubuntu, Install K3s & Deploy Everything
```bash
cd ansible
ansible-playbook playbooks/site.yml --ask-vault-pass
```

This single idempotent command:
1. Hardens Ubuntu 24.04 (auto security updates, UFW locking SSH/K3s to LAN only, zero public HTTP/HTTPS ports, `fail2ban`).
2. Installs K3s + encrypted WireGuard pod network + built-in Traefik + Metrics Server + Helm (and joins any `[k3s_workers]` nodes).
3. Deploys PostgreSQL 16, MinIO (public + private buckets), ElasticMQ, runs database migrations, deploys API + Web (`RollingUpdate`, `maxUnavailable: 0`), Traefik Ingress, `cloudflared`, and CPU HPA (`2 → 6` replicas).
4. Configures nightly AES-256 encrypted backups to Cloudflare R2 + Prometheus/Grafana/Telegram alerts.

### Step 4 — Seed Initial Data (First Deploy Only)
SSH to your K3s server and run your application's seed commands against the running API deployment in `k8s_namespace`:
```bash
sudo k3s kubectl -n <k8s_namespace> exec deploy/<api_deployment> -- npm run prod:departments
sudo k3s kubectl -n <k8s_namespace> exec deploy/<api_deployment> -- \
  env EMAIL="admin@yourcompany.com" NAME="Super Admin" npm run prod:superadmin
```

### Step 5 — Future Deployments & Scaling to Multi-Node Data Center
- **Deploy a new release (zero-downtime):** Update `api_image_tag` / `web_image_tag` in `group_vars/all.yml` and run:
  ```bash
  ansible-playbook playbooks/03-deploy-app.yml --ask-vault-pass
  ```
- **Scale horizontally when new Data Center servers arrive:** Add their LAN IPs under `[k3s_workers]` in `inventory/hosts.ini` and re-run `ansible-playbook playbooks/site.yml --ask-vault-pass`. K3s joins them automatically and spreads pods across all nodes.
- **Decrypt an off-site backup if ever needed:**
  ```bash
  openssl enc -d -aes-256-cbc -pbkdf2 -in backup-YYYYMMDD.tar.gz.enc | tar -xzf -
  ```
