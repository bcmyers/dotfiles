default:
    @just --list

# Build only. Activation on the mini goes through the approval service.
build-mac-mini:
    ./scripts/nix-flake.sh build --no-update-lock-file --no-link --print-out-paths '.#darwinConfigurations.mac-mini.system'

# Build both Darwin hosts and the work Mac home. Run the mini integration tests.
test-darwin:
    bash scripts/ci/darwin.sh

build-thinkpad:
    ./scripts/nix-flake.sh build '.#nixosConfigurations.thinkpad.config.system.build.toplevel' --out-link result-thinkpad --cores 3 --max-jobs 2

build-work-mac:
    ./scripts/nix-flake.sh build '.#homeConfigurations."brian.myers@work-mac".activationPackage'

build-work-devbox:
    ./scripts/work-devbox/build.sh

build-personal-mac:
    ./scripts/nix-flake.sh build '.#darwinConfigurations.personal-mac.system'

build-vm:
    ./scripts/nix-flake.sh build '.#vm' --out-link result-vm

test-disko:
    ./scripts/nix-flake.sh build '.#disko-test' --print-build-logs

test-thinkpad-boot:
    ./scripts/nix-flake.sh build '.#thinkpad-boot-test' --print-build-logs

test-thinkpad-swap-resize:
    python3 ./tests/thinkpad/swap-resize.py

test-cosmic-remote-desktop:
    ./scripts/nix-flake.sh build '.#checks.x86_64-linux.cosmic-remote-desktop' --out-link result-cosmic-remote-desktop --print-build-logs --cores 3 --max-jobs 2

test-cosmic-vnc:
    ./scripts/nix-flake.sh build '.#checks.x86_64-linux.cosmic-vnc' --out-link result-cosmic-vnc --print-build-logs --cores 3 --max-jobs 2

connect-thinkpad-desktop:
    bash ./scripts/thinkpad/connect-desktop.sh

prepare-thinkpad-vnc:
    bash ./scripts/thinkpad/prepare-vnc.sh

connect-thinkpad-vnc:
    bash ./scripts/thinkpad/connect-vnc.sh

check: check-secrets
    python3 -IB tests/docs.py
    python3 -IB tests/reviewed-revision.py
    ./scripts/nix-flake.sh flake check --all-systems --no-build --no-update-lock-file --print-build-logs

check-secrets:
    ./scripts/check-secrets.sh

test-nvim:
    bash ./scripts/check-nvim.sh

test-chatgpt-updater:
    python3 ./tests/chatgpt-updater.py

restore-thinkpad-gpg:
    bash ./scripts/thinkpad/restore-gpg.sh

install-hooks:
    ./scripts/install-git-hooks.sh

edit-secrets:
    ./scripts/nix-flake.sh run .#sops -- secrets/personal.yaml

format:
    ./scripts/nix-flake.sh fmt

show:
    ./scripts/nix-flake.sh flake show --all-systems

switch-thinkpad $revision:
    ./scripts/thinkpad/switch.sh "$revision"

update-thinkpad $revision:
    ./scripts/thinkpad/switch.sh "$revision" --update

preserve-personal-mac $file:
    ./scripts/personal-mac/switch.sh --preserve "$file"

switch-personal-mac:
    ./scripts/personal-mac/switch.sh

switch-work-mac:
    ./scripts/work-mac/switch.sh

switch-work-devbox $revision:
    ./scripts/work-devbox/switch.sh "$revision"

update-work-devbox $revision:
    ./scripts/work-devbox/switch.sh "$revision" --update

rust-update:
    rustup update stable
    rustup default stable
    rustup component add clippy rust-analyzer rustfmt

upgrade-homebrew-casks:
    brew update
    brew upgrade --cask

vm: build-vm
    ./result-vm/bin/run-thinkpad-vm-vm

update:
    ./scripts/nix-flake.sh flake update
