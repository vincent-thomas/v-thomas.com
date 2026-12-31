# Infrastructure

This directory contains four Terraform root modules for the project's Google Cloud infrastructure:

- `infra/bootstrap/` — one-time project and GitHub Actions bootstrap (run locally as a project admin): GCS state bucket, `github-deploy` infrastructure service account (WIF scoped to `refs/heads/main`), `github-preview` Cloud Run PR preview service account (WIF scoped to the repository, no VM/Secret Manager/state access), Workload Identity Federation (OIDC), a scoped Cloudflare DNS API token (`cloudflare_api_token`), persistent SOPS age key Secret Manager containers (`nixos-vm-sops-age-key`, `netbird-vm-sops-age-key`), and GitHub Actions repository variables + `CLOUDFLARE_API_TOKEN` secret.
- `infra/` — Cloud Run website infrastructure (run by GitHub Actions on every push to `main`, GCS state prefix `production`): required GCP APIs, Artifact Registry Docker repository (with cleanup policies for old untagged and `pr-*` images), zero-privilege Cloud Run runtime service account (`v-thomas-com-run`), Cloud Run v2 service (`v-thomas-com`), public `roles/run.invoker` IAM, optional Cloud Run custom domain mapping (`domain_name`), and optional Cloudflare DNS records (`infra/dns.tf`) for both Google Search Console TXT verification and Cloud Run domain mapping (`A`/`AAAA` for apex, `CNAME` for subdomains, `proxied = false`).
- `infra/netbird/` — minimal self-hosted NetBird control plane VM (`e2-micro` in `europe-west1-b`, GCS state prefix `netbird`): dedicated VPC (`netbird-vm-net`), IAP-only SSH + public `80/443/tcp` & `3478/udp` (STUN), static IPv4, Cloudflare DNS `A` record (`netbird.h.v-thomas.com`, `proxied = false`), and least-privilege VM SA with access to `netbird-vm-sops-age-key`. Configured declaratively by `flake.nix` (`nixosConfigurations.netbird-vm`) + `nix/netbird-vm.nix` (Caddy TLS + Podman `netbird-server` & `dashboard`).
- `infra/vm/` — standalone NixOS GCE VM infrastructure (GCS state prefix `vm`): dedicated VPC + subnet with zero public ingress ports, IAP-only SSH firewall (`35.235.240.0/20`), least-privilege VM service account (`nixos-vm`), and an `n2-standard-2` VM (nested KVM enabled) with ephemeral external IPv4 and GCP OS Login enabled. Configured declaratively by the root `flake.nix` and `nix/` modules.

Keeping bootstrap separate from `infra/` lets GitHub Actions stay least-privilege (no project-wide IAM admin, WIF admin, or GitHub variable write permissions in CI).

Container image releases and traffic routing are owned by `gcloud run deploy` so pushes to `main` shift 100% of production traffic to the newest image while preserving active PR preview revision tags (`pr-<number>`). Closed PRs automatically have their preview tags removed by `.github/workflows/preview-cleanup.yml`.

## One-time GCP & GitHub bootstrap

Prerequisites: a GCP project with billing enabled, `gcloud` authenticated as a project admin, and `gh` authenticated to the GitHub repository (or `GITHUB_TOKEN` exported).

1. Authenticate Application Default Credentials:
   ```sh
   gcloud auth application-default login
   ```
2. Configure your project ID and region (region must support Cloud Run domain mapping if you plan to set `domain_name`):
   ```sh
   cp infra/bootstrap/terraform.tfvars.example infra/bootstrap/terraform.tfvars
   ```
3. Apply the bootstrap module:
   ```sh
   mise run bootstrap:apply
   ```
   This declaratively creates the GCS Terraform state bucket (`<gcp_project_id>-tfstate`), the `github-deploy` infrastructure service account (WIF scoped to `refs/heads/main`), the `github-preview` PR preview service account, the persistent SOPS age key Secret Manager containers (`nixos-vm-sops-age-key`, `netbird-vm-sops-age-key`), and all required GitHub Actions repository variables (`GCP_PROJECT_ID`, `GCP_REGION`, `GCP_WORKLOAD_IDENTITY_PROVIDER`, `GCP_SERVICE_ACCOUNT`, `GCP_PREVIEW_SERVICE_ACCOUNT`, `TF_STATE_BUCKET`, `CLOUD_RUN_SERVICE`, and optionally `CLOUD_RUN_DOMAIN` and `CLOUDFLARE_ZONE_NAME`). No static GCP secrets are needed.

## Custom domain & Cloudflare DNS (IaC)

Cloud Run domain mapping is supported in `asia-east1`, `asia-northeast1`, `asia-southeast1`, `europe-north1`, `europe-west1`, `europe-west4`, `us-central1`, `us-east1`, `us-east4`, and `us-west1`.

Set both variables in `infra/bootstrap/terraform.tfvars`:

```hcl
cloudflare_zone_name = "v-thomas.com"
domain_name          = "v-thomas.com"
```

Export a parent Cloudflare bootstrap token (created from Cloudflare's **Create Additional Tokens** template with **User → API Tokens → Edit** plus **Zone → Zone → Read** on `v-thomas.com`), then run `mise run bootstrap:apply`:

```sh
export CLOUDFLARE_API_TOKEN="..."
mise run bootstrap:apply
```

`infra/bootstrap/` creates a least-privilege Cloudflare API token scoped strictly to `Zone Read` + `DNS Write` on `v-thomas.com` and writes it to the `CLOUDFLARE_API_TOKEN` GitHub Actions secret. Then deploy `main`, where `infra/` automatically:
1. Enables `siteverification.googleapis.com` and requests a DNS TXT token for the CI service account via `data.google_site_verification_token`.
2. Publishes the TXT verification record on Cloudflare and waits 20s for DNS propagation.
3. Verifies ownership of `v-thomas.com` via `google_site_verification_web_resource` (no Search Console UI required).
4. Creates `google_cloud_run_domain_mapping` and the matching Cloudflare DNS records (`A`/`AAAA` for apex or `CNAME` for subdomains, `proxied = false`) so Google Cloud Run provisions and renews TLS automatically.

## Local usage

Copy the example variable and backend files for `infra/`:

```sh
cp infra/terraform.tfvars.example infra/terraform.tfvars
cp infra/backend.hcl.example infra/backend.hcl
```

Install the toolchain from the repository root, then run Terraform:

```sh
mise install
mise run tf:init
terraform -chdir=infra fmt -check -recursive
terraform -chdir=infra validate
mise run tf:plan
```

Commit `.terraform.lock.hcl` files when providers are added or updated. Never commit state, plan files, `backend.hcl`, or populated `.tfvars` files.

## NixOS VMs (`infra/netbird/`, `infra/vm/`, `flake.nix`)

Both VMs share a common GCE NixOS base ([`nix/common/gce-nixos.nix`](../nix/common/gce-nixos.nix)) with `disko`, hybrid BIOS/UEFI GRUB, GCP OS Login SSH certificates, and stateless `sops-nix` (fetching age keys from GCP Secret Manager into `/run` tmpfs):

- **`netbird-vm`** (`infra/netbird/`, `nix/netbird-vm.nix`): `e2-micro` in `europe-west1-b` hosting the self-hosted NetBird control plane (`netbirdio/netbird-server` + `netbirdio/dashboard` via Podman behind native Caddy TLS) at `https://netbird.h.v-thomas.com`. On first boot `netbird-bootstrap.service` creates the admin account from SOPS, deletes the built-in allow-all `Default` policy, and publishes `netbird-admin-pat` to GCP Secret Manager before Caddy opens port 443.
- **`nixos-vm`** (`infra/vm/`, `nix/nixos-vm.nix`): `n2-standard-2` in `europe-west1-b` (nested KVM, zero public ingress, IAP-only SSH) running dev tools, dotfiles, Rex (`0.0.0.0:7297` behind `wt0`-only firewall), and NetBird connected to `https://netbird.h.v-thomas.com`.

### Deploying & client enrollment

```sh
# 1. Deploy self-hosted NetBird (waits for netbird-bootstrap + Caddy readiness)
mise run netbird:deploy

# 2. Deploy NixOS VM (reads netbird-admin-pat from Secret Manager, creates ACLs & setup keys)
mise run vm:deploy

# Keyless SSH over GCP IAP + OS Login
mise run netbird:ssh
mise run vm:ssh

# Enroll your Mac (vt-mbp) or print the vt-phone setup key
mise run netbird:enroll-mbp
mise run netbird:phone-setup-key
```

### Destroying & recreating

Keep `infra/bootstrap/` intact (it owns the GCS state bucket and protected SOPS age key containers). Destroy `infra/vm` before `infra/netbird`, and redeploy in reverse order:

```sh
# Replace just nixos-vm (zero re-enrollment needed for vt-mbp / vt-phone)
gcloud compute instances delete nixos-vm --project=v-thomas-com --zone=europe-west1-b
mise run vm:deploy

# Full teardown & rebuild of both VMs (then re-enroll vt-mbp & vt-phone)
NB_PAT="$(gcloud secrets versions access latest --secret=netbird-admin-pat --project=v-thomas-com)" \
  terraform -chdir=infra/vm destroy
terraform -chdir=infra/netbird destroy
mise run netbird:deploy && mise run vm:deploy
mise run netbird:enroll-mbp
```
