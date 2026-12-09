#!/usr/bin/env bash
set -euo pipefail

DEVROOT="${DEVROOT:-$HOME/devroot}"
USER_OWNER="vincent-thomas"

if ! command -v git >/dev/null 2>&1; then
  echo "devsetup: git is required" >&2
  exit 1
fi

# 1. Clone devroot if not already present
if [ ! -d "$DEVROOT/.git" ]; then
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh repo clone "$USER_OWNER/devroot" "$DEVROOT"
  else
    git clone "https://github.com/$USER_OWNER/devroot.git" "$DEVROOT"
  fi
fi

# 2. Run devroot setup (exit 3 means an optional private checkout like vault was skipped)
rc=0
"$DEVROOT/scripts/setup" --user "$USER_OWNER" -y || rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
  exit "$rc"
fi

# 3. Apply dotfiles & install tools
if [ -x "$DEVROOT/dotfiles/install.sh" ]; then
  "$DEVROOT/dotfiles/install.sh"
fi
