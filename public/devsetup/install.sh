#!/usr/bin/env bash
set -euo pipefail

DEVROOT="${DEVROOT:-$HOME/devroot}"
USER_OWNER="vincent-thomas"

if ! command -v git >/dev/null 2>&1; then
  echo "devsetup: git is required" >&2
  exit 1
fi

if [ -d "$DEVROOT/.git" ]; then
  if git -C "$DEVROOT" diff --quiet && git -C "$DEVROOT" diff --cached --quiet; then
    git -C "$DEVROOT" pull --ff-only || true
  fi
elif [ -e "$DEVROOT" ] && [ -n "$(ls -A "$DEVROOT" 2>/dev/null)" ]; then
  echo "devsetup: $DEVROOT exists and is not a git repository" >&2
  exit 1
else
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh repo clone "$USER_OWNER/devroot" "$DEVROOT"
  else
    git clone "https://github.com/$USER_OWNER/devroot.git" "$DEVROOT"
  fi
fi

rc=0
"$DEVROOT/scripts/setup" --user "$USER_OWNER" -y || rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
  exit "$rc"
fi

if [ -f "$DEVROOT/dotfiles/install.sh" ]; then
  bash "$DEVROOT/dotfiles/install.sh"
fi
