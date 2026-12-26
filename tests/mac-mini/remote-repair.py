"""Run the guard decision path and membership edits against an isolated directory."""
from pathlib import Path
import shutil
import subprocess
import tempfile

remote = Path("scripts/mac-mini/remote")
guard = (remote / "desktop-guard.sh").read_text()
members = (remote / "sharing-members.sh").read_text()
admin = (remote / "admin-root.sh").read_text()
assert '"$guard" repair "$rules"' in admin
jq = shutil.which("jq")
assert jq
# Model only the directory records this service is authorized to edit.
directory = r"""
dscl() {
    if [[ $1 == -plist ]]; then cat record; return; fi
    case "$4" in
        GroupMembership) echo 'GroupMembership: testuser' ;;
        GeneratedUID) if [[ $3 == /Users/* ]]; then echo 'GeneratedUID: USER'; else echo 'GeneratedUID: ADMIN'; fi ;;
        *) return 1 ;;
    esac
}
plutil() { cat; }
dseditgroup() {
    [[ $(cat firewall) == blocked && $(cat pf) == deny ]] || exit 15
    echo "$5" >> edits
    case "$5" in
        -a) filter='."dsAttrTypeStandard:GroupMembership"=["testuser"] | ."dsAttrTypeStandard:GroupMembers"=["USER"]' ;;
        -d) [[ ! -e fail ]] || return 1; filter='."dsAttrTypeStandard:NestedGroups"=[]' ;;
        *) exit 16 ;;
    esac
    "$json" "$filter" record > new && mv new record
}
"""
fixture = r"""
set -euo pipefail
alf=firewall
server=fixture
token=token
enabled() { return 0; }
pf() { echo 'anchor "com.apple/*"'; }
block_server() { echo blocked > firewall; }
firewall() {
    case "$1" in
        --getglobalstate) echo 'firewall is enabled' ;;
        --getappblocked) echo "is $(cat firewall)" ;;
        --unblockapp) echo permitted > firewall ;;
        *) exit 17 ;;
    esac
}
sync_rules() { echo "$1" > pf; }
checkMembers() { /bin/bash ./members check testuser "$json"; }
repairMembers() { /bin/bash ./members apply testuser "$json"; }
known_listeners() { return 0; }
peerRules() { echo allow; }
migrate() { :; }
permitted() { [[ $(cat firewall) == permitted ]]; }
"""
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "members").write_text(directory + members.replace("$EUID == 0", "1 == 1"))
    body = guard[guard.index("mode=$1"):].replace("/Library/Preferences/com.apple.VNCSettings.txt", "legacy")
    (root / "guard").write_text(fixture + body)
    (root / "token").write_text("token")
    (root / "rules").write_text("deny")
    for scenario in ("default", "ready", "unexpected", "partial"):
        (root / "firewall").write_text("permitted")
        (root / "pf").write_text("old")
        (root / "edits").write_text("")
        if scenario == "partial":
            (root / "fail").touch()
        if scenario != "ready":  # reuse the repaired record to check idempotence
            group = "UNKNOWN" if scenario == "unexpected" else "ADMIN"
            (root / "record").write_text('{"dsAttrTypeStandard:NestedGroups":["' + group + '"]}')
        result = subprocess.run(["/bin/bash", "guard", "repair", "rules"], cwd=root,
                                env={"json": jq, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"},
                                capture_output=True, text=True, timeout=10)
        ok = scenario in ("default", "ready")
        assert (result.returncode == 0) == ok, (scenario, result.stderr)
        assert (root / "firewall").read_text().strip() == ("permitted" if ok else "blocked")
        assert (root / "pf").read_text().strip() == ("allow\ndeny" if ok else "deny")
        assert bool((root / "edits").read_text()) == (scenario in ("default", "partial"))
print("Verified default, already restricted, unexpected and partially edited sharing groups.")

# Run the live action selection with inert clients. Only --repair may block.
verify = Path("tests/mac-mini/verify-admin.sh").read_text()
actions = verify[verify.index("runs() {"):verify.rindex("denied /usr/bin/id")]
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "actions").write_text("""
set -euo pipefail
client=record
record() { echo "$1" >> actions.log; }
launchctl() { echo "runs = $(wc -l < actions.log)"; }
""" + actions)
    for args, expected in (([], ["check"]), (["--repair"], ["check", "restart-guard", "repair-remote", "check"])):
        (root / "actions.log").write_text("")
        subprocess.run(["/bin/bash", "actions", "--live", *args], cwd=root, check=True, timeout=10)
        assert (root / "actions.log").read_text().splitlines() == expected
print("Verified ordinary live checks never restart the guard or repair the desktop.")
