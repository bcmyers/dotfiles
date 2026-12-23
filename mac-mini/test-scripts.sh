#!/bin/bash
# Offline checks of platform/argument guards and the opt-in backup wrapper.
# No sudo, networking, Nix activation or real backups are used.
set -euo pipefail
cd "$(dirname "$0")"
bash -n first-boot.sh
bash -n check-volume.sh
bash -n desktop-guard.sh
bash -n sharing-members.sh
bash -n admin-root.sh
for script in bootstrap.sh verify.sh backup.sh access.sh enable-remote.sh remote-status.sh verify-admin.sh; do
    bash -n "$script"
    bash "$script" --help >/dev/null
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A private caller umask must not prevent nixbld users reading the store.
mkdir -p "$tmp/archive/store/example/bin" "$tmp/stage"
echo test > "$tmp/archive/store/example/bin/nix"
chmod 755 "$tmp/archive/store/example" "$tmp/archive/store/example/bin" "$tmp/archive/store/example/bin/nix"
tar -cJf "$tmp/nix.tar.xz" -C "$tmp/archive" store
(umask 077; bash extract-nix.sh "$tmp/nix.tar.xz" "$tmp/stage")
for path in example example/bin example/bin/nix; do
    [[ -n $(find "$tmp/stage/store/$path" -prune -perm 0755 -print) ]]
done
mkdir "$tmp/bin" "$tmp/home"
export HOME="$tmp/home"
export MOCK_LOG="$tmp/restic.log"
export PATH="$tmp/bin:$PATH"

cat > "$tmp/bin/uname" <<'EOF'
#!/bin/bash
case "$1" in
    -s) echo "${MOCK_OS:-Darwin}" ;;
    -m) echo arm64 ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/id" <<'EOF'
#!/bin/bash
case "$1" in
    -u) echo "${MOCK_UID:-501}" ;;
    -un) echo testuser ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/system_profiler" <<'EOF'
#!/bin/bash
echo '{"SPHardwareDataType":[{"machine_name":"MacBook Pro"}]}'
EOF
cat > "$tmp/bin/plutil" <<'EOF'
#!/bin/bash
cat >/dev/null
echo "${MOCK_MODEL:-MacBook Pro}"
EOF
cat > "$tmp/bin/scutil" <<'EOF'
#!/bin/bash
echo test-mini
EOF
cat > "$tmp/bin/stat" <<'EOF'
#!/bin/bash
case "$2" in
    '%u') echo 501 ;;
    '%Lp') if [[ -d "$3" ]]; then echo 700; else echo "${MOCK_MODE:-600}"; fi ;;
    '%m') date +%s ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/fdesetup" <<'EOF'
#!/bin/bash
[[ $1 == status && $# == 1 ]] || exit 1
echo "$MOCK_FV"
exit "${MOCK_FV_RC:-0}"
EOF
cat > "$tmp/bin/launchctl" <<'EOF'
#!/bin/bash
[[ "$*" == "print system/com.tailscale.tailscaled" ]] || exit 1
echo "state = ${MOCK_JOB:-running}"
EOF
cat > "$tmp/bin/profiles" <<'EOF'
#!/bin/bash
[[ "$*" == "list -type configuration -output stdout-xml" ]] || exit 1
echo inventory
exit "${MOCK_PROFILE_RC:-0}"
EOF
cat > "$tmp/bin/osascript" <<'EOF'
#!/bin/bash
[[ "$1 $2 $3" == "-l JavaScript -e" && $(cat) == inventory ]] || exit 1
echo "$MOCK_ICLOUD"
EOF
cat > "$tmp/bin/tailscale" <<'EOF'
#!/bin/bash
[[ "$*" == "--socket=/var/run/tailscaled.socket status --json --peers=false" ]] || exit 1
printf '{"BackendState":"%s","Self":{"Online":%s}}\n' "${MOCK_STATE:-Running}" "${MOCK_ONLINE:-true}"
EOF
cat > "$tmp/bin/restic" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >> "$MOCK_LOG"
exit "${MOCK_RESTIC_RC:-0}"
EOF
chmod +x "$tmp/bin/"*

expect_failure() {
    if "$@" >/dev/null 2>&1; then
        printf 'Unexpected success: %s\n' "$*" >&2
        exit 1
    fi
}

expect_failure bash enable-remote.sh --approved bad.name
expect_failure bash enable-remote.sh --unapproved test
expect_failure bash access.sh name "bad.name"
expect_failure bash access.sh ssh extra
expect_failure bash access.sh guard # mocked laptop
if command -v jq >/dev/null; then
    cat > "$tmp/status.json" <<'EOF'
{"Self":{"UserID":1,"TailscaleIPs":["192.0.2.1"]},"Peer":{"client":{"UserID":1,"TailscaleIPs":["192.0.2.2"]},"other":{"UserID":2,"TailscaleIPs":["192.0.2.3"]}}}
EOF
    cat > "$tmp/netmap.json" <<'EOF'
{"SSHPolicy":{"rules":[{"action":{"accept":true},"sshUsers":{"*":"=","root":"root"},"principals":[{"nodeIP":"192.0.2.2"}]}]}}
EOF
    check_policy() {
        jq "$1" "$tmp/netmap.json" |
          jq -e --arg user testuser --slurpfile status "$tmp/status.json" -f ssh-policy.jq >/dev/null
    }
    check_policy '.'
    expect_failure check_policy '.SSHPolicy.rules=[]'
    expect_failure check_policy '.SSHPolicy.rules[0].principals += [{"nodeIP":"192.0.2.3"}]'
    expect_failure check_policy '.SSHPolicy.rules[0].principals=[{"any":true}]'
    expect_failure check_policy '.SSHPolicy.rules[0].sshUsers.root=""'
    expect_failure check_policy '.SSHPolicy.rules[0].sshUsers.testuser=""'
    expect_failure check_policy '.SSHPolicy.rules[0].action.accept=false'
fi
expect_failure bash first-boot.sh invalid --install
expect_failure bash first-boot.sh 0000000000000000000000000000000000000000 --prepare --allow-filevault-off
MOCK_FV='FileVault is On.' bash check-volume.sh
expect_failure env MOCK_FV='FileVault is Off.' bash check-volume.sh
MOCK_FV='FileVault is Off.' bash check-volume.sh --allow-filevault-off >/dev/null
expect_failure env MOCK_FV='Unknown' bash check-volume.sh --allow-filevault-off
expect_failure env MOCK_FV='FileVault is Off.' MOCK_FV_RC=1 bash check-volume.sh --allow-filevault-off
expect_failure bash first-boot.sh invalid --install-approved
expect_failure bash verify-admin.sh --live extra
expect_failure bash verify-admin.sh --build
expect_failure bash verify-admin.sh --build /tmp
expect_failure bash bootstrap.sh --ensure-approved test-mini
expect_failure bash bootstrap.sh --ensure-approved test-mini invalid
expect_failure bash remote-status.sh invalid.name
expect_failure bash bootstrap.sh --apply-approved test-mini
expect_failure bash bootstrap.sh --apply-approved test-mini invalid
expect_failure env MOCK_MODEL="Mac mini" bash bootstrap.sh --apply-approved invalid-host 0000000000000000000000000000000000000000
expect_failure bash bootstrap.sh --apply
expect_failure bash bootstrap.sh --build # laptop guard
expect_failure env MOCK_MODEL="Mac mini" bash bootstrap.sh --apply invalid-host
expect_failure env MOCK_UID=0 MOCK_MODEL="Mac mini" bash bootstrap.sh --build
expect_failure env MOCK_OS=Linux bash bootstrap.sh --build
expect_failure bash verify.sh
if command -v jq >/dev/null; then
    (
        export MOCK_MODEL="Mac mini"
        export MOCK_ICLOUD='{"installed":true,"restricted":true,"Desktop":true,"Documents":true}'
        mkdir "$HOME/Desktop" "$HOME/Documents"
        bash verify.sh --icloud >/dev/null
        expect_failure env MOCK_PROFILE_RC=1 bash verify.sh --icloud
        expect_failure env MOCK_UID=0 bash verify.sh --icloud
        for key in installed restricted Desktop Documents; do
            expect_failure env MOCK_ICLOUD="$(jq -c --arg key "$key" '.[$key] = false' <<< "$MOCK_ICLOUD")" bash verify.sh --icloud
        done
        cloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
        mkdir -p "$cloud"
        ln -s "$HOME/Desktop" "$cloud/Desktop"
        expect_failure bash verify.sh --icloud
    )
    MOCK_MODEL="Mac mini" bash verify.sh --tailscale >/dev/null
    expect_failure env MOCK_MODEL="Mac mini" MOCK_JOB=waiting bash verify.sh --tailscale
    expect_failure env MOCK_MODEL="Mac mini" MOCK_STATE=NeedsLogin bash verify.sh --tailscale
    expect_failure env MOCK_MODEL="Mac mini" MOCK_ONLINE=false bash verify.sh --tailscale
else
    echo "Skipping Tailscale JSON tests until jq is available"
fi
expect_failure env MOCK_OS=Linux bash backup.sh backup
expect_failure bash backup.sh backup
bash backup.sh scheduled # no opt-in marker, no connection
[[ ! -e "$MOCK_LOG" ]]

config="$HOME/.config/mac-mini/backup"
mkdir -p "$config"
chmod 700 "$config"
printf 'unused@example.invalid:/test\n' > "$config/repository"
printf 'dummy-password\n' > "$config/password"
printf '/nonexistent-test-path-should-fail\n' > "$config/paths"
chmod 600 "$config/"*
expect_failure bash backup.sh backup
[[ ! -e "$MOCK_LOG" ]]
printf '%s\n' "$HOME" > "$config/paths"
expect_failure env MOCK_MODE=644 bash backup.sh backup
[[ ! -e "$MOCK_LOG" ]]
bash backup.sh dry-run
grep -qx -- '--dry-run' "$MOCK_LOG"
grep -qx -- '--files-from-verbatim' "$MOCK_LOG"
grep -qxF -- "$config" "$MOCK_LOG"
# Never put the password or repository locator on command line.
if grep -Eq 'dummy-password|example.invalid' "$MOCK_LOG"; then exit 1; fi
touch "$config/enabled"
# Invoke as the executable so the scheduler's recursive invocation is tested.
./backup.sh scheduled
bash backup.sh status >/dev/null
grep -qx 'exit_code=0' "$config/last-run"
expect_failure env MOCK_RESTIC_RC=3 ./backup.sh scheduled
expect_failure bash backup.sh status
grep -qx 'exit_code=3' "$config/last-run"
printf 'Offline provisioning script tests passed.\n'
