#!/bin/bash
# The caller creates a private staging directory and verifies the archive.
# Nix copies extracted modes into the store, where build users need access.
set -euo pipefail
umask 022
tar -xJf "$1" -C "$2"
