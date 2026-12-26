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
    sudo)
        if [[ $1 == -H ]]; then echo "mock $*"; echo switch >> "$LOG"; exit; fi
        if [[ $1 == test ]]; then shift; test "$@"; else exec "$@"; fi ;;
    mktemp)
        if [[ ${FAIL:-} == collision ]]; then echo "$FIXTURE/old"; else /usr/bin/mktemp "$@"; fi ;;
    mv) [[ ${FAIL:-} != refused ]] || exit 1; /bin/mv "$@" ;;
    *) exit 2 ;;
esac
MOCK
chmod +x "$bin/mock"
for cmd in uname id system_profiler plutil sudo mktemp mv; do ln -s mock "$bin/$cmd"; done
run_switch() {
    LOG="$bin/log" PATH="$bin" HOME=/Users/bcmyers arch="$1" model="$2" /bin/bash scripts/personal-mac/switch.sh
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

# Substitute fixture paths only. Never grant real sudo or touch /etc.
mkdir "$bin/old"
sed -e "s|/Users/bcmyers|$bin|g" -e "s|/etc/|$bin/etc/|g" scripts/personal-mac/switch.sh > "$bin/switch"
preserve() {
    FIXTURE="$bin" LOG="$bin/log" PATH="$bin" HOME="$bin" arch=arm64 model=MacBook \
        FAIL="$1" /bin/bash "$bin/switch" --preserve "$2"
}
mkdir "$bin/etc"
echo previous > "$bin/old/bashrc"
echo original > "$bin/etc/bashrc"
: > "$bin/log"
for failure in collision refused; do
    if preserve "$failure" bashrc; then exit 1; fi
    [[ ! -s $bin/log && $(cat "$bin/old/bashrc") == previous && $(cat "$bin/etc/bashrc") == original ]]
done
preserve ok bashrc
[[ $(cat "$bin/log") == switch && $(cat "$bin"/etc/bashrc.before-nix.*/bashrc) == original ]]
: > "$bin/log"
echo profile > "$bin/.zprofile"
preserve ok zprofile
[[ ! -s $bin/log && $(cat "$bin"/.zprofile.before-nix.*/.zprofile) == profile ]]
echo 'Verified collision, failed move, activation and profile-only preservation.'
