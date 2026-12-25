#!/bin/bash
# Isolate every command, including the executable used by "exec sudo".
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$(mktemp -d)
trap 'rm -rf "$bin"' EXIT
cat > "$bin/mock" <<'MOCK'
#!/bin/bash
case "${0##*/}" in
    uname) if [[ $1 == -s ]]; then echo Darwin; else echo "$arch"; fi ;;
    id) echo bcmyers ;;
    system_profiler) echo "$model" ;;
    plutil) /bin/cat ;;
    sudo) echo "mock $*" ;;
    *) exit 2 ;;
esac
MOCK
chmod +x "$bin/mock"
for cmd in uname id system_profiler plutil sudo; do ln -s mock "$bin/$cmd"; done
run_switch() {
    PATH="$bin" HOME=/Users/bcmyers arch="$1" model="$2" /bin/bash scripts/personal-mac/switch.sh
}
forbidden() {
    local message
    if message=$(run_switch "$@" 2>&1); then exit 1; fi
    [[ $message == "switch-personal-mac requires an Apple silicon MacBook" ]] || exit 1
}
forbidden arm64 'Mac mini'
forbidden x86_64 'MacBook Pro'
output=$(run_switch arm64 'MacBook Pro')
[[ $output == "mock -H nix "*'switch --flake .#personal-mac' ]] || exit 1
echo "Personal Mac switch is limited to Apple silicon MacBooks."
