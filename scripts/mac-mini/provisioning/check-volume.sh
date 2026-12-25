#!/bin/bash
# Read-only gate before a fresh Nix volume. Never change FileVault or login.
set -euo pipefail
status=$(LC_ALL=C fdesetup status) || { echo "Cannot check FileVault" >&2; exit 1; }
case "$status" in
    "FileVault is On.") ;;
    "FileVault is Off.")
        if [[ ${1:-} != --allow-filevault-off ]]; then
            echo "FileVault is off. Review the Nix volume decision in docs/mac-mini/recovery.md." >&2
            exit 1
        fi
        echo "FileVault is off. The installer will create a Nix volume without APFS password protection."
        ;;
    *) echo "Unknown or transitioning FileVault state. Review before installing." >&2; exit 1 ;;
esac
