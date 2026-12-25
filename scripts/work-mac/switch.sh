#!/usr/bin/env bash

set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "switch-work-mac must run on macOS" >&2
  exit 1
fi

target="brian.myers@work-mac"
if [[ ${1-} == --build-only ]]; then
  [[ $# == 1 ]] || exit 2
  set -- --no-out-link build
else
  if [[ "$(id -un)" != "brian.myers" || "$HOME" != "/Users/brian.myers" ]]; then
    echo "switch-work-mac must run as brian.myers with /Users/brian.myers as HOME" >&2
    exit 1
  fi
  set -- switch "$@"
fi

exec ./scripts/nix-flake.sh run --no-update-lock-file .#home-manager -- \
  -b home-manager-backup --flake ".#$target" "$@"
