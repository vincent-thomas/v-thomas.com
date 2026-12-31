#!/usr/bin/env bash
set -euo pipefail

GCP_PROJECT_ID="${GCP_PROJECT_ID:-v-thomas-com}"
GCP_REGION="${GCP_REGION:-europe-west1}"
GCP_ZONE="${GCP_ZONE:-${GCP_REGION}-b}"
VM_NAME="${VM_NAME:-nixos-vm}"
FLAKE_HOST="${FLAKE_HOST:-$VM_NAME}"
TF_DIR="${TF_DIR:-infra/vm}"
TF_STATE_BUCKET="${TF_STATE_BUCKET:-${GCP_PROJECT_ID}-tfstate}"
KEXEC_URL="https://github.com/nix-community/nixos-images/releases/download/nixos-26.11/nixos-kexec-installer-noninteractive-x86_64-linux.tar.gz"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

gssh() {
  gcloud compute ssh "$VM_NAME" \
    --project="$GCP_PROJECT_ID" \
    --zone="$GCP_ZONE" \
    --tunnel-through-iap \
    --quiet \
    --ssh-flag="-oBatchMode=yes" \
    --ssh-flag="-oStrictHostKeyChecking=accept-new" \
    "$@"
}

wait_for_ssh() {
  local err_log
  err_log="$(mktemp)"
  for _ in $(seq 1 40); do
    if gssh --ssh-flag="-oConnectTimeout=10" --command='true' 2>"$err_log"; then
      rm -f "$err_log"
      return 0
    fi
    sleep 5
  done
  echo "Timed out waiting for SSH over IAP on ${VM_NAME}. Last error:" >&2
  cat "$err_log" >&2
  rm -f "$err_log"
  return 1
}

stream_flake() {
  COPYFILE_DISABLE=1 tar -czf - -C "$ROOT_DIR" flake.nix flake.lock nix
}

bootstrap_nixos() {
  local work_dir iap_pid="" iap_port=22222 pubkey instance_id orig_machine_type=""
  work_dir="$(mktemp -d)"
  trap 'if [ -n "${iap_pid:-}" ]; then kill "$iap_pid" 2>/dev/null || true; fi; rm -rf "$work_dir"' RETURN

  orig_machine_type="$(gcloud compute instances describe "$VM_NAME" \
    --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" \
    --format='value(machineType.basename())' --quiet)"
  case "$orig_machine_type" in
    e2-micro|e2-small|f1-micro|g1-small)
      echo "Temporarily resizing ${VM_NAME} from ${orig_machine_type} to e2-standard-2 for kexec bootstrap..."
      gcloud compute instances stop "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --quiet
      gcloud compute instances set-machine-type "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --machine-type=e2-standard-2 --quiet
      gcloud compute instances start "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --quiet
      wait_for_ssh
      ;;
    *)
      orig_machine_type=""
      ;;
  esac

  ssh-keygen -t ed25519 -N "" -f "$work_dir/key" >/dev/null
  pubkey="$(cat "$work_dir/key.pub")"

  kexec_ssh() {
    ssh -p "$iap_port" -i "$work_dir/key" \
      -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o LogLevel=ERROR \
      "root@127.0.0.1" "$@"
  }

  echo "Bootstrapping NixOS on ${VM_NAME} via kexec + disko..."
  gssh --command="sudo bash -euo pipefail -c '
    install -d -m 0700 /root/.ssh
    printf \"%s\n\" \"${pubkey}\" > /root/.ssh/authorized_keys
    chmod 0600 /root/.ssh/authorized_keys
    rm -rf /root/kexec-installer && mkdir -p /root/kexec-installer
    curl -fsSL \"${KEXEC_URL}\" | tar -xzf - -C /root/kexec-installer
    /root/kexec-installer/kexec/run
  '"

  gcloud compute start-iap-tunnel "$VM_NAME" 22 \
    --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" \
    --local-host-port="127.0.0.1:${iap_port}" --quiet \
    >"$work_dir/iap.log" 2>&1 &
  iap_pid=$!

  local kexec_ready=0
  for _ in $(seq 1 40); do
    kill -0 "$iap_pid" 2>/dev/null || { cat "$work_dir/iap.log" >&2; exit 1; }
    if kexec_ssh 'test -f /etc/NIXOS && command -v nixos-install >/dev/null' 2>/dev/null; then
      kexec_ready=1
      break
    fi
    sleep 3
  done
  if [ "$kexec_ready" -ne 1 ]; then
    echo "Timed out waiting for NixOS kexec installer on ${VM_NAME}." >&2
    exit 1
  fi

  stream_flake | kexec_ssh 'rm -rf /tmp/flake && mkdir -p /tmp/flake && tar --warning=no-unknown-keyword -xzf - -C /tmp/flake'

  local post_install_action="reboot"
  if [ -n "$orig_machine_type" ]; then
    post_install_action="poweroff"
  fi

  kexec_ssh "bash -euo pipefail -c '
    disko_script=\"\$(nix --extra-experimental-features \"nix-command flakes\" build --no-link --print-out-paths \"path:/tmp/flake#nixosConfigurations.${FLAKE_HOST}.config.system.build.diskoScript\")\"
    \"\$disko_script\"
    mkdir -p /mnt/etc/nixos-flake && cp -a /tmp/flake/. /mnt/etc/nixos-flake/
    nixos-install --root /mnt --no-root-passwd --no-channel-copy \
      --option extra-substituters \"https://cache.numtide.com\" \
      --option extra-trusted-public-keys \"niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=\" \
      --flake \"path:/mnt/etc/nixos-flake#${FLAKE_HOST}\"
    sync
    nohup sh -c \"sleep 2 && ${post_install_action}\" >/dev/null 2>&1 &
  '"

  kill "$iap_pid" 2>/dev/null || true
  wait "$iap_pid" 2>/dev/null || true
  iap_pid=""

  instance_id="$(gcloud compute instances describe "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --format='value(id)' --quiet)"
  if [ -n "$instance_id" ] && [ -f "${HOME}/.ssh/google_compute_known_hosts" ]; then
    ssh-keygen -R "compute.${instance_id}" -f "${HOME}/.ssh/google_compute_known_hosts" >/dev/null 2>&1 || true
  fi

  if [ -n "$orig_machine_type" ]; then
    echo "Restoring ${VM_NAME} back to ${orig_machine_type}..."
    gcloud compute instances stop "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --quiet
    gcloud compute instances set-machine-type "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --machine-type="$orig_machine_type" --quiet
    gcloud compute instances start "$VM_NAME" --project="$GCP_PROJECT_ID" --zone="$GCP_ZONE" --quiet
  else
    sleep 15
  fi

  wait_for_ssh
  gssh --command='nixos-version'
}

apply_flake() {
  echo "Applying flake '${FLAKE_HOST}' to ${VM_NAME}..."
  stream_flake | gssh --command="sudo bash -euo pipefail -c '
    staging=\"\$(mktemp -d /etc/nixos-flake.staging.XXXXXX)\"
    trap \"rm -rf \${staging}\" EXIT
    tar --warning=no-unknown-keyword -xzf - -C \"\${staging}\"
    rm -rf /etc/nixos-flake && mv \"\${staging}\" /etc/nixos-flake
    chown -R root:root /etc/nixos-flake
    nixos-rebuild switch --option max-jobs 1 --option cores 1 --flake \"path:/etc/nixos-flake#${FLAKE_HOST}\"
    nixos-version
  '"
}

wait_for_netbird_ready() {
  echo "Waiting for netbird-bootstrap.service and caddy.service on ${VM_NAME}..."
  gssh --command="sudo bash -euo pipefail -c '
    for _ in \$(seq 1 90); do
      state=\"\$(systemctl is-active netbird-bootstrap.service 2>/dev/null || true)\"
      case \"\$state\" in
        active)
          break
          ;;
        failed)
          journalctl -u netbird-bootstrap.service --no-pager >&2
          exit 1
          ;;
      esac
      sleep 3
    done
    systemctl is-active --quiet netbird-bootstrap.service
    for _ in \$(seq 1 30); do
      if systemctl is-active --quiet caddy.service && curl -fsS http://127.0.0.1:8081/api/instance >/dev/null 2>&1; then
        exit 0
      fi
      sleep 2
    done
    echo \"Timed out waiting for Caddy / NetBird API on ${VM_NAME}.\" >&2
    exit 1
  '"
}

export TF_VAR_gcp_project_id="$GCP_PROJECT_ID"
export TF_VAR_gcp_region="$GCP_REGION"
export TF_VAR_gcp_zone="$GCP_ZONE"
export TF_VAR_vm_name="$VM_NAME"

if [ "$TF_DIR" = "infra/vm" ] && [ -z "${NB_PAT:-}" ]; then
  NB_PAT="$(gcloud secrets versions access latest --secret=netbird-admin-pat --project="$GCP_PROJECT_ID")"
  export NB_PAT
fi

terraform -chdir="${ROOT_DIR}/${TF_DIR}" init -input=false -backend-config="bucket=${TF_STATE_BUCKET}"
terraform -chdir="${ROOT_DIR}/${TF_DIR}" apply -input=false -auto-approve

wait_for_ssh
if gssh --command='test -f /etc/NIXOS' 2>/dev/null; then
  apply_flake
else
  bootstrap_nixos
fi

if [ "$FLAKE_HOST" = "netbird-vm" ]; then
  wait_for_netbird_ready
fi
