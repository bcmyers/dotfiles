#!/bin/bash
# Test the built Home Manager profile in an isolated temporary home.
set -euo pipefail
hm=${1:?Supply a built Home Manager generation}
[[ -x "$hm/home-path/bin/mac-mini-identity" ]] || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME DIRENV_CONFIG DIRENV_DIR \
    GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
export PATH="$hm/home-path/bin:/usr/bin:/bin:/usr/sbin:/sbin"
cd "$tmp"
mkdir -p .config/git .config/direnv dev/example dev-other
cp "$hm/home-files/.config/git/config" .config/git/
ln -s "$hm/home-files/.config/direnv/lib" .config/direnv/lib
# Replace the real user's prefix only in the test copy.
sed -E "s|/Users/[^/]+/dev|$tmp/dev|g" "$hm/home-files/.config/direnv/direnv.toml" > .config/direnv/direnv.toml
grep -Fq "$tmp/dev/" .config/direnv/direnv.toml
grep -Fq 'hook zsh' "$hm/home-files/.zshrc"
for value in one two; do
    printf 'has use_flake || exit 1\nexport MINI_TEST=%s\n' "$value" > dev/example/.envrc
    [[ "$(direnv exec "$tmp/dev/example" printenv MINI_TEST)" == "$value" ]]
done
echo 'export MINI_TEST=unexpected' > dev-other/.envrc
if direnv exec "$tmp/dev-other" printenv MINI_TEST 2>/dev/null; then exit 1; fi
mac-mini-identity init Test test@example.invalid >/dev/null 2>&1
before=$(mac-mini-identity check)
mac-mini-identity init Test test@example.invalid >/dev/null 2>&1
[[ "$before" == "$(mac-mini-identity check)" ]]
if mac-mini-identity init Changed test@example.invalid >/dev/null 2>&1; then exit 1; fi
git init -q -b main sample
git -C sample commit --allow-empty -qm 'Check signing'
git -C sample verify-commit HEAD
git lfs version
echo 'Verified direnv trust, identity reuse, Git LFS and SSH signing.'
