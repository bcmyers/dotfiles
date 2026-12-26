#!/usr/bin/env bash

set -euo pipefail

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "switch-work-devbox must run on Linux" >&2
  exit 1
fi

case "$(uname -m)" in
  aarch64 | arm64)
    target="root@work-devbox-aarch64-linux"
    ;;
  x86_64)
    target="root@work-devbox-x86_64-linux"
    ;;
  *)
    echo "unsupported work devbox architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

if [[ ${1-} == --build-only ]]; then
  [[ $# == 1 ]] || exit 2
  flake=.
  set -- --no-out-link build
else
  if [[ "$(id -u)" != "0" || "$(id -un)" != "root" || "${HOME-}" != "/root" ]]; then
    echo "switch-work-devbox must run as root with /root as HOME" >&2
    exit 1
  fi

  export USER=root

  source ./scripts/reviewed-revision.sh
  prepare_revision "$@"
  ./scripts/nix-flake.sh build --no-update-lock-file --no-link \
    "$flake#homeConfigurations.\"$target\".activationPackage"
  require_revision
  printf 'Activating reviewed devbox revision %s\n' "$revision"
  set -- switch
fi

exec ./scripts/nix-flake.sh run --no-update-lock-file "$flake#home-manager" -- \
  -b home-manager-backup --flake "$flake#$target" "$@"
