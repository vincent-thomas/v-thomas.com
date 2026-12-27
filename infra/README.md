# Infrastructure

This directory contains two Terraform root modules for the site's Google Cloud Run infrastructure:

- `infra/bootstrap/` — one-time project and GitHub Actions bootstrap (run locally as a project admin): GCS state bucket, GitHub Actions deploy service account, least-privilege IAM bindings, Workload Identity Federation (OIDC), and GitHub Actions repository variables (`integrations/github`).
- `infra/` — application infrastructure (run by GitHub Actions on every push to `main`): required GCP APIs, Artifact Registry Docker repository (with cleanup policies for old untagged and `pr-*` images), zero-privilege Cloud Run runtime service account (`v-thomas-com-run`), Cloud Run v2 service (`v-thomas-com`), public `roles/run.invoker` IAM, optional Cloud Run custom domain mapping (`domain_name`), and optional Cloudflare DNS records (`infra/dns.tf`) for both Google Search Console TXT verification and Cloud Run domain mapping (`A`/`AAAA` for apex, `CNAME` for subdomains, `proxied = false`).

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
   This declaratively creates the GCS Terraform state bucket (`<gcp_project_id>-tfstate`), the `github-deploy` service account with least-privilege roles, Workload Identity Federation restricted to `vincent-thomas/v-thomas.com`, and all required GitHub Actions repository variables (`GCP_PROJECT_ID`, `GCP_REGION`, `GCP_WORKLOAD_IDENTITY_PROVIDER`, `GCP_SERVICE_ACCOUNT`, `TF_STATE_BUCKET`, `CLOUD_RUN_SERVICE`, and optionally `CLOUD_RUN_DOMAIN`, `CLOUDFLARE_ZONE_NAME`, and `GOOGLE_SITE_VERIFICATION_TOKEN`). No static GCP secrets are needed.

## Custom domain & Cloudflare DNS (IaC)

Cloud Run domain mapping is supported in `asia-east1`, `asia-northeast1`, `asia-southeast1`, `europe-north1`, `europe-west1`, `europe-west4`, `us-central1`, `us-east1`, `us-east4`, and `us-west1`.

Ensure the GitHub repository secret `CLOUDFLARE_API_TOKEN` has `Zone:Zone:Read` and `Zone:DNS:Edit` permissions on your zone.

1. Get your `google-site-verification=...` token from Google Search Console (`gcloud domains verify v-thomas.com` or the Search Console UI).
2. Publish the TXT verification record via Terraform by setting these in `infra/bootstrap/terraform.tfvars`:
   ```hcl
   cloudflare_zone_name           = "v-thomas.com"
   google_site_verification_token = "google-site-verification=..."
   ```
   Run `mise run bootstrap:apply`, then run the `main` workflow (or `mise run tf:apply`).
3. Click **Verify** in Google Search Console, and add `github-deploy@<project-id>.iam.gserviceaccount.com` as a verified owner of the domain property.
4. Enable the Cloud Run domain mapping and DNS records by adding `domain_name = "v-thomas.com"` (or `"new.v-thomas.com"` first to test before cutover) to `infra/bootstrap/terraform.tfvars`, running `mise run bootstrap:apply`, and deploying `main`. Terraform creates the Cloud Run domain mapping and the matching Cloudflare DNS records (`proxied = false`) so Google Cloud Run provisions and renews TLS automatically.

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
