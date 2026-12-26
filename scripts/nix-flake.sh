#!/usr/bin/env bash

set -euo pipefail

# Also enable the features for child Nix invocations made by Home Manager.
export NIX_CONFIG="${NIX_CONFIG-}"$'\nextra-experimental-features = nix-command flakes'
exec nix "$@"
