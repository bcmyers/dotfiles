#!/bin/bash
# Run the same build and isolated tests on a hosted Mac or the mini.
set -euo pipefail
cd "$(dirname "$0")/../.."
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
    python3 -IB tests/docs.py
    python3 -IB tests/reviewed-revision.py
    /bin/bash tests/switch-personal-mac.sh
    /bin/bash tests/mac-mini/test-provisioning.sh
    /bin/bash tests/mac-mini/codex-launcher.sh
    python3 -IB tests/mac-mini/remote-repair.py
'
"${nix_cmd[@]}" flake check --no-update-lock-file
build() {
    "${nix_cmd[@]}" build --no-link --print-out-paths --no-update-lock-file ".#checks.aarch64-darwin.$1"
}
NIX_CONFIG='experimental-features =' ./scripts/work-mac/switch.sh --build-only
system=$(build mac-mini)
python3 -IB tests/mac-mini/backup.py "$system/sw/bin"
# Use the interpreter and service source from the exact binary under test.
deploy="$system/sw/bin/mac-mini-deploy"
python=$(awk '/^exec / {print $2}' "$deploy")
source_file=$(awk '/^exec / {print $4}' "$deploy")
"$python" -IB tests/mac-mini/deployment.py "${source_file%/*}"
laptop=$(build personal-mac)
python3 -IB tests/darwin-activation.py "$system" "$laptop"
profile=$(build mac-mini-home)
laptop_home=$("${nix_cmd[@]}" build --no-link --print-out-paths --no-update-lock-file \
    .#darwinConfigurations.personal-mac.config.home-manager.users.bcmyers.home.path)
work_home=$(build work-mac)
laptop_generation=$("${nix_cmd[@]}" build --no-link --print-out-paths --no-update-lock-file \
    .#darwinConfigurations.personal-mac.config.home-manager.users.bcmyers.home.activationPackage)
python3 -IB tests/neovim-pins.py "$laptop_home/bin/nvim" "$work_home" "$laptop_generation"
/bin/bash tests/ssh-tailnet.sh "$laptop_home/bin/dotfiles-ssh-tailnet"
account=$("${nix_cmd[@]}" eval --raw --no-update-lock-file .#darwinConfigurations.mac-mini.config.system.primaryUser)
/bin/bash tests/mac-mini/verify-build.sh "$system" "$account" "$revision"
/bin/bash tests/mac-mini/test-developer.sh "$profile"
git diff --exit-code --quiet HEAD --
[[ $(git rev-parse HEAD) == "$revision" ]]
printf 'Verified %s\nSystem %s\nProfile %s\n' "$revision" "$system" "$profile"
