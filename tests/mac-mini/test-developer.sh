#!/bin/bash
# Test the built Home Manager profile in an isolated temporary home.
set -euo pipefail
hm=${1:?Supply a built Home Manager generation}
[[ -x "$hm/home-path/bin/mac-mini-identity" ]] || exit 1
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
nix_bin=$(command -v nix)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME DIRENV_CONFIG DIRENV_DIR \
    GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset SSH_AUTH_SOCK GIT_CONFIG_COUNT GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM GIT_LFS_SKIP_SMUDGE \
    SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD SOPS_AGE_SSH_PRIVATE_KEY_FILE
export PATH="$hm/home-path/bin:${nix_bin%/*}:/usr/bin:/bin:/usr/sbin:/sbin"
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
printf 'use flake "%s" --no-write-lock-file\n' "$repo" > dev/example/.envrc
unset DOTFILES_DEV_SHELL
[[ "$(direnv exec "$tmp/dev/example" printenv DOTFILES_DEV_SHELL)" == 1 ]]
echo 'export MINI_TEST=unexpected' > dev-other/.envrc
if direnv exec "$tmp/dev-other" printenv MINI_TEST 2>/dev/null; then exit 1; fi
mac-mini-identity init Test test@example.invalid >/dev/null 2>&1
before=$(mac-mini-identity check)
mac-mini-identity init Test test@example.invalid >/dev/null 2>&1
[[ "$before" == "$(mac-mini-identity check)" ]]
if mac-mini-identity init Changed test@example.invalid >/dev/null 2>&1; then exit 1; fi
chmod 644 .ssh/github_auth
if mac-mini-identity check >/dev/null 2>&1; then exit 1; fi
chmod 600 .ssh/github_auth
cp .ssh/github_auth.pub .ssh/github_signing.pub.test
mv .ssh/github_signing.pub signing.pub
mv .ssh/github_signing.pub.test .ssh/github_signing.pub
if mac-mini-identity init Test test@example.invalid >/dev/null 2>&1; then exit 1; fi
mv signing.pub .ssh/github_signing.pub
[[ "$before" == "$(mac-mini-identity check)" ]]

# Real Git remote selection with a local, read-only SSH transport fixture.
git init -q -b main dotfiles
https=https://github.com/bcmyers/dotfiles.git
ssh=git@github.com:bcmyers/dotfiles.git
git -C dotfiles remote add origin "$https"
git -C dotfiles commit -q --allow-empty -m fixture
mkdir transport
cat > transport/ssh <<'SSH'
#!/bin/bash
[[ ${DENY:-} != yes && "$*" == *"git@github.com"* && "$*" == *"git-upload-pack 'bcmyers/dotfiles.git'"* ]] || exit 1
exec git-upload-pack "$HOME/dotfiles"
SSH
chmod +x transport/ssh
test_push() { PATH="$tmp/transport:$PATH" GIT_SSH_VARIANT=ssh mac-mini-identity "$1" >/dev/null 2>&1; }
if test_push check || DENY=yes test_push configure-push; then exit 1; fi
[[ $(git -C dotfiles remote get-url --push origin) == "$https" ]]
test_push configure-push
test_push configure-push
test_push check
[[ $(git -C dotfiles remote get-url --all origin) == "$https" &&
   $(git -C dotfiles remote get-url --push --all origin) == "$ssh" ]]
git -C dotfiles remote set-url --push origin custom
if test_push configure-push; then exit 1; fi
[[ $(git -C dotfiles remote get-url --push origin) == custom ]]
git -C dotfiles remote set-url origin another
if test_push configure-push; then exit 1; fi
[[ $(git -C dotfiles remote get-url origin) == another ]]

git init -q -b main sample
git -C sample lfs track '*.dat'
printf 'LFS round trip\n' > sample/example.dat
git -C sample add .gitattributes example.dat
git -C sample commit -qm 'Check signing and LFS'
git -C sample verify-commit HEAD
git -C sample show HEAD:example.dat | git -C sample lfs pointer --check --stdin
git -C sample show HEAD:example.dat | git -C sample lfs smudge | cmp - sample/example.dat

# Give each SOPS invocation exactly one test identity in a clean home.
machine="$HOME/Library/Application Support/sops/age/keys.txt"
mkdir empty
age-keygen -o recovery.key 2>/dev/null
age-keygen -o unrelated.key 2>/dev/null
printf '{"probe":"synthetic-value"}\n' > example.json
sops encrypt --age "$(age-keygen -y "$machine"),$(age-keygen -y recovery.key)" example.json > sealed.json
if grep -q synthetic-value sealed.json; then exit 1; fi
decrypt() {
    HOME="$tmp/empty" SOPS_AGE_KEY_FILE="$1" sops decrypt --extract '["probe"]' sealed.json
}
[[ "$(decrypt "$machine")" == synthetic-value ]]
[[ "$(decrypt "$tmp/recovery.key")" == synthetic-value ]]
if decrypt "$tmp/unrelated.key" >/dev/null 2>&1; then exit 1; fi
echo 'Verified direnv trust and flake loading, identity reuse, signing, LFS and SOPS recovery.'
