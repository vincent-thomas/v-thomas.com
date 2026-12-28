#!/usr/bin/env bash
set -euo pipefail

# Retry a mutating `gcloud run` command when concurrent PR/main deploys race on
# Cloud Run's optimistic-concurrency resourceVersion (HTTP 409 ABORTED).
max_attempts="${CLOUD_RUN_RETRY_ATTEMPTS:-10}"

for attempt in $(seq 1 "$max_attempts"); do
  output_file="$(mktemp)"
  set +e
  "$@" 2>&1 | tee "$output_file"
  status="${PIPESTATUS[0]}"
  set -e

  if [ "$status" -eq 0 ]; then
    rm -f "$output_file"
    exit 0
  fi

  if [ "$attempt" -lt "$max_attempts" ] && grep -qE 'ABORTED.*Conflict for resource|ALREADY_EXISTS' "$output_file"; then
    rm -f "$output_file"
    delay="$((attempt * 2 + RANDOM % 4))"
    echo "Cloud Run resource version conflict (attempt ${attempt}/${max_attempts}); retrying in ${delay}s..." >&2
    sleep "$delay"
    continue
  fi

  rm -f "$output_file"
  exit "$status"
done
