# shellcheck shell=bash
# Sourced by the Linux entry points after checking the host and login.
require_clean_checkout() {
  local changes prefix
  prefix=$(git rev-parse --show-prefix)
  changes=$(git status --porcelain --untracked-files=normal)
  if [[ -n $changes || -n $prefix ]]; then
    echo "Run from the root of a clean checkout." >&2
    exit 1
  fi
}

require_revision() {
  require_clean_checkout
  if [[ $(git rev-parse --verify 'HEAD^{commit}') != "$revision" ]] || git symbolic-ref -q HEAD >/dev/null; then
    echo "Expected detached HEAD at the reviewed commit $revision." >&2
    exit 1
  fi
}

prepare_revision() {
  revision=${1:-}
  if [[ ! $revision =~ ^[0-9a-f]{40}$ || $# -gt 2 || ( $# == 2 && $2 != --update ) ]]; then
    echo "Supply a full reviewed commit SHA." >&2
    exit 2
  fi
  require_clean_checkout
  if [[ ${2:-} == --update ]]; then
    git fetch --no-tags origin "$revision"
    [[ $(git rev-parse --verify 'FETCH_HEAD^{commit}') == "$revision" ]]
    git switch --detach "$revision"
    require_revision
    # Re-enter the reviewed script, including its host guards, after checkout.
    exec bash "$0" "$revision"
  fi
  require_revision
  local root
  root=$(pwd -P)
  [[ $root =~ ^/[a-zA-Z0-9_./-]+$ ]] || { echo "Use a simple checkout path for git+file." >&2; exit 1; }
  # Both entry points consume the immutable selector after this function returns.
  # shellcheck disable=SC2034
  flake="git+file://$root?rev=$revision&shallow=1"
}
