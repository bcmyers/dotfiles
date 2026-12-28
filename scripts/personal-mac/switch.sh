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

if [[ ${1:-} == --preserve ]]; then
  [[ $# == 2 ]] || exit 2
  case "$2" in
    bashrc|shells) source_file="/etc/$2" ;;
    zprofile) source_file="$HOME/.zprofile" ;;
    *) echo "Choose bashrc, shells or zprofile." >&2; exit 2 ;;
  esac
  [[ -f $source_file && ! -L $source_file ]] || { echo "Review $source_file before moving it." >&2; exit 1; }
  as_owner() {
    if [[ $source_file == /etc/* ]]; then sudo "$@"; else "$@"; fi
  }
  # A fresh private directory and no-clobber rename protect earlier backups.
  backup_dir=$(as_owner mktemp -d "$source_file.before-nix.XXXXXXXX")
  backup="$backup_dir/${source_file##*/}"
  as_owner mv -n "$source_file" "$backup"
  [[ ! -e $source_file && ! -L $source_file ]] || { echo "Backup incomplete." >&2; exit 1; }
  as_owner test -f "$backup"
  printf 'Preserved %s at %s\n' "$source_file" "$backup"
  if [[ $2 == zprofile ]]; then exit 0; fi
  shift 2
fi

exec sudo -H nix \
  --extra-experimental-features "nix-command flakes" \
  run '.#darwin-rebuild' -- \
  switch --flake '.#personal-mac' "$@"
