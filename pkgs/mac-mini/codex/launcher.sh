# shellcheck shell=bash
# Nix owns this entry point. ChatGPT's updater owns the executable.
set -eu
cli=/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex
identifier=codex
if [[ ${0##*/} == codex-code-mode-host ]]; then
    cli=/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex-code-mode-host
    identifier=codex-code-mode-host
fi
if [[ ! -x $cli ]]; then
    echo "Install or update ChatGPT in /Applications. Missing bundled $identifier." >&2
    exit 127
fi
if ! /usr/bin/codesign --verify --strict \
    -R='anchor apple generic and identifier "'"$identifier"'" and certificate leaf[subject.OU] = "2DC432GLL2"' "$cli"; then
    echo "Cannot verify the OpenAI signature on ChatGPT's bundled $identifier." >&2
    exit 126
fi
exec "$cli" "$@"
