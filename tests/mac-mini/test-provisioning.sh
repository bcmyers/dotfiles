#!/bin/bash
# Offline checks of platform/argument guards and the opt-in backup wrapper.
# No sudo, networking, Nix activation or real backups are used.
set -euo pipefail
cd "$(dirname "$0")/../.."
# Include nested helpers and new scripts without keeping a second file list.
git ls-files -z -- '*.sh' | xargs -0 -n 1 /bin/bash -n
bash scripts/mac-mini/identity.sh --help >/dev/null
python3 -IB - <<'PY'
import runpy
from pathlib import Path
import subprocess

rules = runpy.run_path("scripts/mac-mini/remote/desktop-peers.py")["rules"]
me = dict(UserID=1, Online=True, TailscaleIPs=["100.64.0.1", "fd7a:115c:a1e0::1"])
peer = dict(UserID=1, TailscaleIPs=["100.64.0.2", "fd7a:115c:a1e0::2"])
net = dict(BackendState="Running", Self=me, Peer={"peer": peer})
interfaces = "utun0: flags=\n\tinet 100.64.0.1 --> 100.64.0.1\n\tinet6 fd7a:115c:a1e0::1 prefixlen 48"
expected = rules(net, interfaces)
assert len(expected) == 4
for line in expected:
    assert line.startswith("pass in quick on utun0 ") and " no state " in line
    assert ("proto tcp" in line and "port 5900 " in line or
            "proto udp" in line and "port 5900:5902 " in line)
    assert ("from 100.64.0.2 to 100.64.0.1 " in line or
            "from fd7a:115c:a1e0::2 to fd7a:115c:a1e0::1 " in line)
for change in (dict(UserID=2), dict(Tags=["tag:other"]), dict(Expired=True), dict(ShareeNode=True)):
    assert not rules(dict(net, Peer={"peer": dict(peer, **change)}), interfaces)
assert not rules(dict(net, BackendState="Stopped"), interfaces)
assert not rules(dict(net, Self=dict(me, Tags=["tag:server"])), interfaces)
assert not rules(net, interfaces.replace("utun0", "en0"))
assert not rules(net, interfaces + "\n" + interfaces.replace("utun0", "utun7"))
assert rules(net, interfaces.replace("utun0", "utun7"))[0].startswith("pass in quick on utun7 ")
for value in ("192.168.2.2", "100.64.0.2/10", "fd7a:115c:a1e0::2%en0"):
    try:
        rules(dict(net, Peer={"peer": dict(peer, TailscaleIPs=[value])}), interfaces)
    except ValueError:
        continue
    raise AssertionError("Accepted unexpected address")
deny = Path("scripts/mac-mini/remote/desktop.pf").read_text()
assert "on ! lo0 proto udp from any to any port 5900:5902 " in deny
if Path("/sbin/pfctl").exists():
    subprocess.run(["/sbin/pfctl", "-qnf", "-"], input="\n".join(expected + [deny]), text=True, check=True)
PY
for script in scripts/mac-mini/bootstrap.sh scripts/mac-mini/{verify,backup}.sh scripts/mac-mini/browser/browser.sh \
    scripts/mac-mini/remote/{access,enable-remote,remote-status}.sh tests/mac-mini/verify-admin.sh; do
    bash "$script" --help >/dev/null
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A private caller umask must not prevent nixbld users reading the store.
mkdir -p "$tmp/archive/store/example/bin" "$tmp/stage"
echo test > "$tmp/archive/store/example/bin/nix"
chmod 755 "$tmp/archive/store/example" "$tmp/archive/store/example/bin" "$tmp/archive/store/example/bin/nix"
tar -cJf "$tmp/nix.tar.xz" -C "$tmp/archive" store
(umask 077; bash scripts/mac-mini/provisioning/extract-nix.sh "$tmp/nix.tar.xz" "$tmp/stage")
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
cat > "$tmp/bin/osascript" <<'EOF'
#!/bin/bash
[[ "$1 $2 $3" == "-l JavaScript -e" ]] || exit 1
echo "$MOCK_ICLOUD"
exit "${MOCK_ICLOUD_RC:-0}"
EOF
cat > "$tmp/bin/tailscale" <<'EOF'
#!/bin/bash
[[ "$*" == "--socket=/var/run/tailscaled.socket status --json --peers=false" ]] || exit 1
printf '{"BackendState":"%s","Self":{"Online":%s}}\n' "${MOCK_STATE:-Running}" "${MOCK_ONLINE:-true}"
EOF
cat > "$tmp/bin/restic" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >> "$MOCK_LOG"
if [[ "$*" == *'cat config' ]]; then echo fixture; fi
exit "${MOCK_RESTIC_RC:-0}"
EOF
chmod +x "$tmp/bin/"*

expect_failure() {
    if "$@" >/dev/null 2>&1; then
        printf 'Unexpected success: %s\n' "$*" >&2
        exit 1
    fi
}

sed -n '/^allowed_sockets() /,/^}/p' scripts/mac-mini/remote/desktop-guard.sh > "$tmp/listeners.sh"
# shellcheck disable=SC1091
source "$tmp/listeners.sh"
listeners=$'p1\nclaunchd\np123\nc.tailscaled-wrapped\np888\ncscreensharingd'
allowed_sockets 123 <<< "$listeners"
expect_failure allowed_sockets 999 <<< "$listeners"
expect_failure allowed_sockets 123 <<< "$listeners"$'\np999\ncother'
# Only exercise the read-only update path with synthetic launchd and lsof data.
expect_failure bash scripts/mac-mini/browser/browser.sh unknown
expect_failure bash scripts/mac-mini/browser/browser.sh set-default extra
chrome_test() (
    export account=testuser
    plutil() {
        case $2 in
            CFBundleIdentifier) echo com.google.Chrome ;;
            CFBundleShortVersionString) echo 150.0.1.2 ;;
            *) exit 2 ;;
        esac
    }
    launchctl() { echo "${MOCK_UPDATER:-com.google.GoogleUpdater.wake}"; }
    pgrep() { [[ $1 == -U && $4 == 'Google Chrome' ]] && echo 123; }
    lsof() {
        echo "n/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/$MOCK_RUNNING/Google Chrome Framework"
    }
    export -f plutil launchctl pgrep lsof
    bash scripts/mac-mini/browser/browser.sh updates
)
MOCK_RUNNING=150.0.1.2 chrome_test >/dev/null
MOCK_RUNNING=149.0.1.0 expect_failure chrome_test
MOCK_RUNNING=150.0.1.2 MOCK_UPDATER=unrelated expect_failure chrome_test

# Exercise Chrome's machine-wide extension file in a disposable Library.
(
    export library="$tmp/Library" manifest="$tmp/store.json" extensionId=hehggadaopoacecdllhhajmbjkdcmajg
    mkdir -p "$library/Application Support"
    printf '%s' '{"external_update_url":"https://clients2.google.com/service/update2/crx"}' > "$manifest"
    stat() {
        case "$2" in
            %u:%g:%Lp) echo "${MOCK_DIR:-0:80:755}" ;;
            %u:%l) echo "${MOCK_FILE:-0:1}" ;;
            %u:%g:%Lp:%l) echo 0:0:644:1 ;;
            *) return 1 ;;
        esac
    }
    install() {
        [[ $2 == -o && $3 == root && $4 == -g && $5 == wheel && $6 == -m ]] || return 1
        case "$1:$7" in
            -d:0755) mkdir "$8" ;;
            -C:0644) cp "$8" "$9" ;;
            *) return 1 ;;
        esac
    }
    export -f stat install
    target="$library/Application Support/Google/Chrome/External Extensions/$extensionId.json"
    expect_failure bash scripts/mac-mini/browser/chrome-extension.sh check
    [[ ! -e "$library/Application Support/Google" ]]
    MOCK_DIR=0:0:757 expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
    MOCK_DIR=501:0:755 expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
    MOCK_DIR=0:20:755 expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
    bash scripts/mac-mini/browser/chrome-extension.sh install
    bash scripts/mac-mini/browser/chrome-extension.sh install
    bash scripts/mac-mini/browser/chrome-extension.sh check
    cmp "$manifest" "$target"
    MOCK_FILE=0:2 expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
    echo '{}' > "$target"
    expect_failure bash scripts/mac-mini/browser/chrome-extension.sh check
    mv "$target" "$tmp/other.json"
    ln -s "$tmp/other.json" "$target"
    expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
    [[ $(cat "$tmp/other.json") == '{}' ]]
    mv "$target" "$tmp/link.json"
    bash scripts/mac-mini/browser/chrome-extension.sh install
    bash scripts/mac-mini/browser/chrome-extension.sh check
    mv "$library/Application Support/Google" "$tmp/Google"
    ln -s "$tmp/Google" "$library/Application Support/Google"
    expect_failure bash scripts/mac-mini/browser/chrome-extension.sh check
    expect_failure bash scripts/mac-mini/browser/chrome-extension.sh install
) >/dev/null

expect_failure bash scripts/mac-mini/remote/enable-remote.sh --approved bad.name
expect_failure bash scripts/mac-mini/remote/enable-remote.sh --unapproved test
expect_failure bash scripts/mac-mini/remote/access.sh name "bad.name"
expect_failure bash scripts/mac-mini/remote/access.sh ssh extra
expect_failure bash scripts/mac-mini/remote/access.sh guard # mocked laptop
if command -v jq >/dev/null; then
    # Exercise only the migration functions with a fake Serve backend.
    sed -n '/^routes() /,/^}/p' scripts/mac-mini/remote/desktop-guard.sh > "$tmp/migrate.sh"
    # shellcheck disable=SC2034,SC2329 # Used by the sourced migration functions
    try_migration() (
        json=jq
        die() { exit 1; }
        ts() {
            case "$*" in
                "serve status --json") cat "$tmp/serve.json" ;;
                "serve --yes --tcp=5900 off")
                    jq 'del(.TCP["5900"])' "$tmp/serve.json" > "$tmp/after.json"
                    mv "$tmp/after.json" "$tmp/serve.json"
                    echo off >> "$tmp/changes" ;;
                *) exit 2 ;;
            esac
        }
        # shellcheck disable=SC1091
        source "$tmp/migrate.sh"
        migrate
    )
    echo '{"TCP":{"443":{"HTTPS":true},"5900":{"TCPForward":"127.0.0.1:5900"}},"Web":{"example:443":{}}}' > "$tmp/serve.json"
    try_migration
    try_migration
    jq -e '. == {"TCP":{"443":{"HTTPS":true}},"Web":{"example:443":{}}}' "$tmp/serve.json" >/dev/null
    echo '{"TCP":{"5900":{"TCPForward":"127.0.0.1:9999"}}}' > "$tmp/serve.json"
    expect_failure try_migration
    echo '{"AllowFunnel":{"example:443":true},"TCP":{"5900":{"TCPForward":"127.0.0.1:5900"}}}' > "$tmp/serve.json"
    expect_failure try_migration
    [[ $(cat "$tmp/changes") == off ]]
    cat > "$tmp/status.json" <<'EOF'
{"Self":{"UserID":1,"TailscaleIPs":["192.0.2.1"]},"Peer":{"client":{"UserID":1,"TailscaleIPs":["192.0.2.2"]},"other":{"UserID":2,"TailscaleIPs":["192.0.2.3"]}}}
EOF
    cat > "$tmp/netmap.json" <<'EOF'
{"SSHPolicy":{"rules":[{"action":{"accept":true},"sshUsers":{"*":"=","root":"root"},"principals":[{"nodeIP":"192.0.2.2"}]}]}}
EOF
    check_policy() {
        jq "$1" "$tmp/netmap.json" |
          jq -e --arg user testuser --slurpfile status "$tmp/status.json" -f scripts/mac-mini/remote/ssh-policy.jq >/dev/null
    }
    check_policy '.'
    expect_failure check_policy '.SSHPolicy.rules=[]'
    expect_failure check_policy '.SSHPolicy.rules[0].principals += [{"nodeIP":"192.0.2.3"}]'
    expect_failure check_policy '.SSHPolicy.rules[0].principals=[{"any":true}]'
    expect_failure check_policy '.SSHPolicy.rules[0].sshUsers.root=""'
    expect_failure check_policy '.SSHPolicy.rules[0].sshUsers.testuser=""'
    expect_failure check_policy '.SSHPolicy.rules[0].action.accept=false'
fi
expect_failure bash scripts/mac-mini/first-boot.sh invalid --install
expect_failure bash scripts/mac-mini/first-boot.sh 0000000000000000000000000000000000000000 --prepare --allow-filevault-off
MOCK_FV='FileVault is On.' bash scripts/mac-mini/provisioning/check-volume.sh
expect_failure env MOCK_FV='FileVault is Off.' bash scripts/mac-mini/provisioning/check-volume.sh
MOCK_FV='FileVault is Off.' bash scripts/mac-mini/provisioning/check-volume.sh --allow-filevault-off >/dev/null
expect_failure env MOCK_FV='Unknown' bash scripts/mac-mini/provisioning/check-volume.sh --allow-filevault-off
expect_failure env MOCK_FV='FileVault is Off.' MOCK_FV_RC=1 bash scripts/mac-mini/provisioning/check-volume.sh --allow-filevault-off
expect_failure bash scripts/mac-mini/first-boot.sh invalid --install-approved
expect_failure bash tests/mac-mini/verify-admin.sh --live extra
expect_failure bash tests/mac-mini/verify-admin.sh --build
expect_failure bash tests/mac-mini/verify-admin.sh --build /tmp
expect_failure bash scripts/mac-mini/bootstrap.sh --ensure-approved test-mini
expect_failure bash scripts/mac-mini/bootstrap.sh --ensure-approved test-mini invalid
expect_failure bash scripts/mac-mini/remote/remote-status.sh invalid.name
expect_failure bash scripts/mac-mini/bootstrap.sh --apply-approved test-mini
expect_failure bash scripts/mac-mini/bootstrap.sh --apply-approved test-mini invalid
expect_failure env MOCK_MODEL="Mac mini" bash scripts/mac-mini/bootstrap.sh --apply-approved invalid-host 0000000000000000000000000000000000000000
expect_failure bash scripts/mac-mini/bootstrap.sh --apply
expect_failure bash scripts/mac-mini/bootstrap.sh --request extra
expect_failure bash scripts/mac-mini/bootstrap.sh --build # laptop guard
expect_failure env MOCK_MODEL="Mac mini" bash scripts/mac-mini/bootstrap.sh --apply invalid-host
expect_failure env MOCK_UID=0 MOCK_MODEL="Mac mini" bash scripts/mac-mini/bootstrap.sh --build
expect_failure env MOCK_OS=Linux bash scripts/mac-mini/bootstrap.sh --build
expect_failure bash scripts/mac-mini/verify.sh
if command -v jq >/dev/null; then
    (
        export MOCK_MODEL="Mac mini"
        export MOCK_ICLOUD='{"Desktop":true,"Documents":true}'
        expect_failure bash scripts/mac-mini/verify.sh --icloud # missing directories
        mkdir "$HOME/Desktop" "$HOME/Documents"
        bash scripts/mac-mini/verify.sh --icloud >/dev/null
        expect_failure env MOCK_ICLOUD_RC=1 bash scripts/mac-mini/verify.sh --icloud
        expect_failure env MOCK_ICLOUD='{}' bash scripts/mac-mini/verify.sh --icloud
        expect_failure env MOCK_UID=0 bash scripts/mac-mini/verify.sh --icloud
        for key in Desktop Documents; do
            expect_failure env MOCK_ICLOUD="$(jq -c --arg key "$key" '.[$key] = false' <<< "$MOCK_ICLOUD")" bash scripts/mac-mini/verify.sh --icloud
        done
        cloud="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
        mkdir -p "$cloud"
        ln -s "$HOME/Desktop" "$cloud/Desktop"
        expect_failure bash scripts/mac-mini/verify.sh --icloud
    )
    # A temporary checkout, builder and broker prove the GC-root handoff.
    (
        export MOCK_MODEL="Mac mini" FIXTURE="$tmp/request"
        mkdir -p "$FIXTURE"/{scripts/mac-mini,tests/mac-mini,bin}
        sed "s|/nix/var/nix/gcroots/mac-mini-deployment|$FIXTURE/broker-root|" \
            scripts/mac-mini/bootstrap.sh > "$FIXTURE/scripts/mac-mini/bootstrap.sh"
        cd "$FIXTURE"
        export PATH="$FIXTURE/bin:$PATH"
        touch flake.lock
        echo '[[ $1 == "$FIXTURE/output" && $2 == testuser ]]' > tests/mac-mini/verify-build.sh
        cat > bin/nix <<'MOCK'
#!/bin/bash
set -eu
case "$3" in
    eval) echo testuser ;;
    flake) exit 0 ;;
    build)
        [[ $5 == --out-link ]]
        ln -s "$FIXTURE/output" "$6"
        echo "$6" > "$FIXTURE/hold"
        echo "$FIXTURE/output" ;;
    *) exit 2 ;;
esac
MOCK
        cat > bin/mac-mini-deploy <<'MOCK'
#!/bin/bash
set -eu
[[ $(readlink "$(cat "$FIXTURE/hold")") == "$FIXTURE/output" ]]
case "$1" in
    request)
        case "$MODE" in
            fail) exit 1 ;;
            mismatch) echo '{}'; exit 0 ;;
            current) ln -s "$FIXTURE/output" "$FIXTURE/broker-root" ;;
        esac
        printf '{"pending":{"output":"%s/output","revision":"%s"}}\n' "$FIXTURE" "$2" ;;
    status) [[ $MODE == legacy ]]; echo '{"result":"Request cancelled"}' ;;
    *) exit 2 ;;
esac
MOCK
        echo '#!/bin/bash' > bin/xcode-select
        chmod +x bin/*
        git init -q
        git add .
        git -c commit.gpgsign=false -c user.name=Fixture -c user.email=fixture@example.invalid \
            commit -qm 'Disposable bootstrap'
        for mode in fail mismatch legacy current; do
            if MODE=$mode bash scripts/mac-mini/bootstrap.sh --request > log 2>&1; then
                [[ $mode == current || $mode == legacy ]]
            else
                [[ $mode == fail || $mode == mismatch ]] || { cat log; exit 1; }
            fi
            [[ -s hold && ! -L $(cat hold) ]]
        done
        [[ -L broker-root ]]
    )
    MOCK_MODEL="Mac mini" bash scripts/mac-mini/verify.sh --tailscale >/dev/null
    expect_failure env MOCK_MODEL="Mac mini" MOCK_JOB=waiting bash scripts/mac-mini/verify.sh --tailscale
    expect_failure env MOCK_MODEL="Mac mini" MOCK_STATE=NeedsLogin bash scripts/mac-mini/verify.sh --tailscale
    expect_failure env MOCK_MODEL="Mac mini" MOCK_ONLINE=false bash scripts/mac-mini/verify.sh --tailscale
else
    echo "Skipping Tailscale JSON tests until jq is available"
fi
expect_failure env MOCK_OS=Linux bash scripts/mac-mini/backup.sh backup
expect_failure bash scripts/mac-mini/backup.sh backup
bash scripts/mac-mini/backup.sh scheduled # no opt-in marker, no connection
[[ ! -e "$MOCK_LOG" ]]

config="$HOME/.config/mac-mini/backup"
mkdir -p "$config"
chmod 700 "$config"
printf 'unused@example.invalid:/test\n' > "$config/repository"
printf 'dummy-password\n' > "$config/password"
printf '/nonexistent-test-path-should-fail\n' > "$config/paths"
chmod 600 "$config/"*
expect_failure bash scripts/mac-mini/backup.sh backup
[[ ! -e "$MOCK_LOG" ]]
for invalid in /. /Users/.. "$config/../backup/password"; do
    printf '%s\n' "$invalid" > "$config/paths"
    expect_failure bash scripts/mac-mini/backup.sh backup
    [[ ! -e "$MOCK_LOG" ]]
done
printf '%s\n' "$HOME" > "$config/paths"
expect_failure env MOCK_MODE=644 bash scripts/mac-mini/backup.sh backup
[[ ! -e "$MOCK_LOG" ]]
bash scripts/mac-mini/backup.sh dry-run
grep -qx -- '--dry-run' "$MOCK_LOG"
grep -qx -- '--files-from-verbatim' "$MOCK_LOG"
grep -qxF -- "$(/usr/bin/readlink -f "$config")" "$MOCK_LOG"
# Never put the password or repository locator on command line.
if grep -Eq 'dummy-password|example.invalid' "$MOCK_LOG"; then exit 1; fi
touch "$config/enabled"
expect_failure ./scripts/mac-mini/backup.sh scheduled
expect_failure ./scripts/mac-mini/backup.sh enable-after-restore
./scripts/mac-mini/backup.sh backup
./scripts/mac-mini/backup.sh enable-after-restore
./scripts/mac-mini/backup.sh scheduled
bash scripts/mac-mini/backup.sh status >/dev/null
grep -qx 'exit_code=0' "$config/last-run"
expect_failure env MOCK_RESTIC_RC=3 ./scripts/mac-mini/backup.sh scheduled
expect_failure bash scripts/mac-mini/backup.sh status
grep -qx 'exit_code=3' "$config/last-run"
printf 'Offline provisioning script tests passed.\n'
