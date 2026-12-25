#!/usr/bin/env bash

set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "switch-personal-mac must run on macOS" >&2
  exit 1
fi

if [[ "$(id -un)" != "bcmyers" || "$HOME" != "/Users/bcmyers" ]]; then
  echo "switch-personal-mac must run as bcmyers with /Users/bcmyers as HOME" >&2
  exit 1
fi

# The mini and personal laptop share the same account name and home path.
model="$(system_profiler SPHardwareDataType -json | plutil -extract SPHardwareDataType.0.machine_name raw -o - -)"
if [[ "$(uname -m)" != arm64 || "$model" != MacBook* ]]; then
  echo "switch-personal-mac requires an Apple silicon MacBook" >&2
  exit 1
fi

exec sudo -H nix \
  --extra-experimental-features "nix-command flakes" \
  run '.#darwin-rebuild' -- \
  switch --flake '.#personal-mac' "$@"
