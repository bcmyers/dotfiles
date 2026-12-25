#!/bin/bash
# Run the same build and isolated tests on a hosted Mac or the mini.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin && $(uname -m) == arm64 && $EUID != 0 ]] ||
    { echo 'Run as an unprivileged user on Apple silicon.' >&2; exit 1; }
git ls-files --error-unmatch flake.lock >/dev/null
git diff --exit-code --quiet HEAD -- || { echo 'Commit tracked changes before testing.' >&2; exit 1; }
revision=$(git rev-parse HEAD)
nix_cmd=(nix --extra-experimental-features 'nix-command flakes')
"${nix_cmd[@]}" develop --no-update-lock-file --command bash -euo pipefail -c '
    [[ $DOTFILES_DEV_SHELL == 1 ]]
    actionlint .github/workflows/nix.yml
    git ls-files -z -- "*.nix" | xargs -0 nixfmt --check
    git ls-files -z -- "*.sh" | xargs -0 shellcheck --severity=warning
    python3 -IB mac-mini/tests/test-docs.py
    /bin/bash tests/switch-personal-mac.sh
    /bin/bash mac-mini/tests/test-provisioning.sh
'
"${nix_cmd[@]}" flake check --no-update-lock-file
build() {
    "${nix_cmd[@]}" build --no-link --print-out-paths --no-update-lock-file ".#checks.aarch64-darwin.$1"
}
system=$(build mac-mini)
profile=$(build mac-mini-home)
laptop_home=$("${nix_cmd[@]}" build --no-link --print-out-paths --no-update-lock-file \
    .#darwinConfigurations.personal-mac.config.home-manager.users.bcmyers.home.path)
/bin/bash tests/ssh-tailnet.sh "$laptop_home/bin/dotfiles-ssh-tailnet"
account=$("${nix_cmd[@]}" eval --raw --no-update-lock-file .#darwinConfigurations.mac-mini.config.system.primaryUser)
/bin/bash mac-mini/tests/verify-build.sh "$system" "$account" "$revision"
/bin/bash mac-mini/tests/test-developer.sh "$profile"
git diff --exit-code --quiet HEAD --
[[ $(git rev-parse HEAD) == "$revision" ]]
printf 'Verified %s\nSystem %s\nProfile %s\n' "$revision" "$system" "$profile"
