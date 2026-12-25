#!/bin/bash
# Exercise the actual personal Mac package against a fake local Tailscale CLI.
set -euo pipefail
render=${1:?Supply the built alias generator}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" PATH="$tmp:$PATH"
cat > "$tmp/tailscale" <<'MOCK'
#!/bin/bash
[[ $* == "status --json" ]] || exit 1
printf '{"BackendState":"%s","MagicDNSSuffix":"%s"}\n' "$state" "$suffix"
MOCK
chmod +x "$tmp/tailscale"
export state=Stopped suffix=example.ts.net
file="$HOME/.ssh/dotfiles-tailnet.conf"
"$render"
[[ ! -e $file ]] || exit 1
state=Running
"$render"
cp "$file" "$tmp/first"
for host in thinkpad thinkpad.example.ts.net; do
    ssh -G -F "$file" "$host" </dev/null > "$tmp/options"
    grep -Fxq 'hostname thinkpad.example.ts.net' "$tmp/options"
    grep -Fxq 'hostkeyalias thinkpad.example.ts.net' "$tmp/options"
    grep -Fxq 'user bcmyers' "$tmp/options"
done
"$render"
state=Stopped "$render"
if suffix=other.ts.net "$render"; then exit 1; fi
if suffix='invalid/command' "$render"; then exit 1; fi
cmp "$file" "$tmp/first"
echo 'Verified local DNS rendering, canonical SSH aliases and offline reuse.'
