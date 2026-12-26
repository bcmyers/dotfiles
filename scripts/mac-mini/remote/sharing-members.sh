#!/bin/bash
# Manage only the service-specific access list, never admin group membership.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
die() { echo "$*" >&2; exit 1; }
[[ $# == 3 && ( $1 == apply || $1 == check ) ]] || die "Expected operation, account, jq"
account=$2
json=$3
group=com.apple.access_screensharing
uid_for() { dscl . -read "$1" GeneratedUID | awk '/^GeneratedUID: / {print $2}'; }
uid=$(uid_for "/Users/$account")
admins=$(uid_for /Groups/admin)
[[ -n $uid && -n $admins ]] || die "Local account or admin group missing"
members() {
    # shellcheck disable=SC2016
    dscl -plist . -read "/Groups/$group" | plutil -convert json -o - - |
      "$json" -er --arg uid "$uid" --arg admins "$admins" --arg user "$account" '
        (.["dsAttrTypeStandard:NestedGroups"] // []) as $nested |
        (.["dsAttrTypeStandard:GroupMembership"] // []) as $names |
        (.["dsAttrTypeStandard:GroupMembers"] // []) as $ids |
        if ($nested - [$admins] | length) > 0 or ($names - [$user] | length) > 0 or
           ($ids - [$uid] | length) > 0 then "unexpected"
        elif $nested == [] and $names == [$user] and $ids == [$uid] then "ready"
        elif $nested == [$admins] then "defaults"
        else "review" end'
}
state=$(members) || die "Check Screen Sharing → Only these users"
if [[ $state == defaults && $1 == apply ]]; then
    [[ $EUID == 0 ]] || die "Run as root"
    dseditgroup -o edit -n . -a "$account" -t user "$group"
    dscl . -read "/Groups/$group" GroupMembership | grep -Fx "GroupMembership: $account" >/dev/null ||
        die "Missing explicit Screen Sharing member"
    dseditgroup -o edit -n . -d admin -t group "$group"
    state=$(members)
fi
[[ $state == ready ]] || die "Review Screen Sharing access. Expected only the configured account."
