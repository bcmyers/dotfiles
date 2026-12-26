# shellcheck shell=bash
# Run as the primary user after activation, never from a Nix build.
set -euo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
case "${1:-}" in
    --help) echo 'Usage: mac-mini-identity init "Name" verified-email | configure-push | check'; exit 0 ;;
    init) [[ $# == 3 ]] || die "Provide author name and verified email" ;;
    check|configure-push) [[ $# == 1 ]] || die "Unexpected argument" ;;
    *) die "Use --help" ;;
esac
[[ "$(uname -s)" == Darwin && "$(id -u)" != 0 ]] || die "Run as the Mac user"
mode=$1
if [[ $mode == init ]]; then
    [[ -n "$2" && "$2" != *$'\n'* && "$3" =~ ^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+$ ]] ||
        die "Check name and email"
fi
ssh_dir="$HOME/.ssh"
git_dir="$HOME/.config/git"
age_dir="$HOME/Library/Application Support/sops/age"
for dir in "$ssh_dir" "$git_dir" "$age_dir"; do
    [[ ! -L "$dir" ]] || die "Refusing a symlink at $dir"
    if [[ ! -d "$dir" && $mode == init ]]; then mkdir -p "$dir"; fi
    [[ -d "$dir" && -O "$dir" ]] || die "Check directory $dir"
done
private_file() {
    [[ -f "$1" && -O "$1" && ! -L "$1" && -s "$1" &&
       $(/usr/bin/stat -f %Lp "$1") == 600 ]] || die "Check ownership and mode 600 at $1"
}
for kind in auth signing; do
    key="$ssh_dir/github_$kind"
    if [[ $mode == init && ! -e "$key" && ! -L "$key" && ! -e "$key.pub" && ! -L "$key.pub" ]]; then
        /usr/bin/ssh-keygen -q -t ed25519 -f "$key" -C "github-$kind" -N ''
    fi
    private_file "$key"
    [[ -f "$key.pub" && ! -L "$key.pub" && -O "$key.pub" ]] || die "Missing public key for $kind"
    actual=$(/usr/bin/ssh-keygen -y -P '' -f "$key" | cut -d ' ' -f1-2)
    [[ "$actual" == "ssh-ed25519 "* && "$actual" == "$(cut -d ' ' -f1-2 "$key.pub")" ]] ||
        die "Key pair mismatch for $kind"
    /usr/bin/ssh-keygen -lf "$key.pub"
done
signer=$(cut -d ' ' -f1-2 "$ssh_dir/github_signing.pub")
[[ "$signer" != "$(cut -d ' ' -f1-2 "$ssh_dir/github_auth.pub")" ]] || die "Use distinct keys"

identity="$git_dir/mini-identity"
signers="$git_dir/mini-signers"
age_file="$age_dir/keys.txt"
if [[ $mode == init ]]; then
    if [[ ! -e "$identity" && ! -L "$identity" ]]; then
        git config --file "$identity" user.name "$2"
        git config --file "$identity" user.email "$3"
    fi
    private_file "$identity"
    [[ "$(git config --file "$identity" user.name)" == "$2" &&
       "$(git config --file "$identity" user.email)" == "$3" ]] || die "Review existing Git identity"
    if [[ ! -e "$signers" && ! -L "$signers" ]]; then
        (set -C; printf '%s namespaces="git" %s\n' "$3" "$signer" > "$signers")
    fi
    if [[ ! -e "$age_file" && ! -L "$age_file" ]]; then age-keygen -o "$age_file"; fi
fi
private_file "$identity"
private_file "$signers"
private_file "$age_file"
email=$(git config --file "$identity" user.email)
[[ "$(cat "$signers")" == "$email namespaces=\"git\" $signer" ]] || die "Review signer mapping"
[[ "$(git config --global --includes user.email)" == "$email" &&
   "$(git config --global --includes user.name)" == "$(git config --file "$identity" user.name)" &&
   "$(git config --global --includes --bool commit.gpgsign)" == true &&
   "$(git config --global --includes gpg.format)" == ssh ]] || die "Check the managed Git settings"
printf 'Mac SOPS recipient: '
age-keygen -y "$age_file"

# First boot clones anonymously, before the SSH key can be registered.
repo="$HOME/dotfiles"
https=https://github.com/bcmyers/dotfiles.git
ssh=git@github.com:bcmyers/dotfiles.git
if [[ $mode == configure-push || ( $mode == check && -d $repo/.git ) ]]; then
    cd "$repo"
    [[ $(git rev-parse --show-toplevel) == "$repo" ]] || die "Review checkout location"
    origin=$(git remote get-url --all origin)
    push=$(git remote get-url --push --all origin)
    if [[ $mode == configure-push ]]; then
        [[ $origin == "$https" || $origin == "$ssh" ]] || die "Preserving custom fetch URL"
        if [[ $push != "$ssh" ]]; then
            [[ $push == "$https" && $origin == "$https" ]] || die "Preserving custom push URL"
            if git config --get-all remote.origin.pushurl >/dev/null; then die "Preserving explicit push URL"; fi
        fi
        # Authenticate noninteractively with the managed SSH host and key settings.
        GIT_SSH_COMMAND='ssh -o BatchMode=yes -o StrictHostKeyChecking=yes' \
            git ls-remote --exit-code "$ssh" HEAD >/dev/null
        if [[ $push != "$ssh" ]]; then git remote set-url --push origin "$ssh"; fi
    fi
    [[ $(git remote get-url --push --all origin) == "$ssh" ]] ||
        die "Review the origin push URL or run mac-mini-identity configure-push"
fi
