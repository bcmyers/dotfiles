#!/usr/bin/env bash

set -euo pipefail

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "switch-thinkpad must run on Linux" >&2
  exit 1
fi

if [[ ! -e /etc/NIXOS ]]; then
  echo "switch-thinkpad requires an installed NixOS system; use the installer runbook from Pop!_OS" >&2
  exit 1
fi

if [[ "$(id -un)" != "bcmyers" ]]; then
  echo "switch-thinkpad must run as bcmyers" >&2
  exit 1
fi

if [[ "$(hostname -s)" != "thinkpad" ]]; then
  echo "switch-thinkpad must run on the thinkpad host" >&2
  exit 1
fi

source ./scripts/reviewed-revision.sh
prepare_revision "$@"
just check
./scripts/nix-flake.sh build --no-update-lock-file --no-link --cores 3 --max-jobs 2 \
  "$flake#nixosConfigurations.thinkpad.config.system.build.toplevel"
require_revision
exec sudo nix \
  --extra-experimental-features "nix-command flakes" \
  run --no-update-lock-file "$flake#nixos-rebuild" -- \
  switch --flake "$flake#thinkpad"
