#!/bin/bash
# Exercise the production launcher body with a disposable app and signing oracle.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -e "s|^cli=.*|cli='$tmp/Bundle with spaces/codex'|" -e "s|/usr/bin/codesign|$tmp/signature|" \
    pkgs/mac-mini/codex/launcher.sh > "$tmp/launcher"
mkdir "$tmp/Bundle with spaces"
cd "$tmp"
code=0
bash launcher --version 2>err || code=$?
[[ $code == 127 ]]
cat > signature <<'CHECK'
#!/bin/bash
[[ $1 == --verify && $2 == --strict && $3 == *'anchor apple generic'* &&
   $3 == *'identifier "codex"'* && $3 == *'2DC432GLL2'* && $4 == "$PWD/Bundle with spaces/codex" &&
   ${VALID:-} == yes ]]
CHECK
cat > "Bundle with spaces/codex" <<'CLI'
#!/bin/bash
printf '%s\n' "$@" > invoked
exit 15
CLI
chmod +x signature "Bundle with spaces/codex"
code=0
bash launcher app-server 2>err || code=$?
[[ $code == 126 && ! -e invoked ]]
code=0
VALID=yes bash launcher app-server --listen 'unix://two words' || code=$?
[[ $code == 15 && $(cat invoked) == $'app-server\n--listen\nunix://two words' ]]
echo 'Verified missing app, signature refusal, argument boundaries and CLI exit status.'
