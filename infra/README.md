# Infrastructure

This directory contains two Terraform root modules for the site's Google Cloud Run infrastructure:

- `infra/bootstrap/` — one-time project and GitHub Actions bootstrap (run locally as a project admin): GCS state bucket, GitHub Actions deploy service account, least-privilege IAM bindings, Workload Identity Federation (OIDC), and GitHub Actions repository variables (`integrations/github`).
- `infra/` — application infrastructure (run by GitHub Actions on every push to `main`): required GCP APIs, Artifact Registry Docker repository (with cleanup policies for old untagged and `pr-*` images), zero-privilege Cloud Run runtime service account (`v-thomas-com-run`), Cloud Run v2 service (`v-thomas-com`), public `roles/run.invoker` IAM, and optional custom domain mapping (`domain_name`).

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
   This declaratively creates the GCS Terraform state bucket (`<gcp_project_id>-tfstate`), the `github-deploy` service account with least-privilege roles, Workload Identity Federation restricted to `vincent-thomas/v-thomas.com`, and all required GitHub Actions repository variables (`GCP_PROJECT_ID`, `GCP_REGION`, `GCP_WORKLOAD_IDENTITY_PROVIDER`, `GCP_SERVICE_ACCOUNT`, `TF_STATE_BUCKET`, `CLOUD_RUN_SERVICE`, and optionally `CLOUD_RUN_DOMAIN`). No static GCP secrets are needed.

## Custom domain mapping

Cloud Run domain mapping is supported in `asia-east1`, `asia-northeast1`, `asia-southeast1`, `europe-north1`, `europe-west1`, `europe-west4`, `us-central1`, `us-east1`, `us-east4`, and `us-west1`.

1. Verify domain ownership in Google Search Console (and add `github-deploy@<project-id>.iam.gserviceaccount.com` as a verified owner so GitHub Actions can manage the mapping).
2. Set `domain_name = "v-thomas.com"` in `infra/bootstrap/terraform.tfvars` and run `mise run bootstrap:apply` to publish `CLOUD_RUN_DOMAIN` to GitHub Actions, then run the `main` workflow (or `mise run tf:apply`).
3. Inspect the required DNS records and add them at your DNS provider:
   ```sh
   terraform -chdir=infra output domain_mapping_records
   ```
   Cloud Run automatically provisions and renews the TLS certificate once DNS resolves.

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
