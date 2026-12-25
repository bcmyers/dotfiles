# shellcheck shell=bash
# Run by Home Manager on personal workstations and available after enrollment.
# The alias template is immutable. Only the DNS suffix comes from Tailscale.
: "${template:?Expected the Home Manager SSH template}"
umask 077
target="$HOME/.ssh/dotfiles-tailnet.conf"
cli=$(command -v tailscale || true)
if [[ -z $cli && -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
    cli=/Applications/Tailscale.app/Contents/MacOS/Tailscale
fi
if [[ -z $cli ]] || ! suffix=$("$cli" status --json 2>/dev/null |
    jq -er 'select(.BackendState == "Running") | .MagicDNSSuffix | strings'); then
    echo 'Tailscale is unavailable. Run dotfiles-ssh-tailnet after connecting.' >&2
    exit 0
fi
if [[ ! $suffix =~ ^[a-z0-9][a-z0-9-]*\.ts\.net$ ]]; then
    echo 'Unexpected MagicDNS suffix. Leaving SSH aliases unchanged.' >&2
    exit 1
fi
mkdir -p "$HOME/.ssh"
tmp=$(mktemp "$target.XXXXXX")
trap 'rm -f "$tmp"' EXIT
sed "s/@TAILNET@/$suffix/g" "$template" > "$tmp"
if [[ -e $target || -L $target ]]; then
    if [[ -L $target || ! -f $target ]] || ! grep -Fxq "# Managed by dotfiles-ssh-tailnet for $suffix" "$target"; then
        echo 'Existing SSH include is unmanaged or belongs to another tailnet. Review it first.' >&2
        exit 1
    fi
    if cmp -s "$tmp" "$target"; then exit 0; fi
fi
mv "$tmp" "$target"
