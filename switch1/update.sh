#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
app=$(basename "$PWD")
version=$(yq -er '.version' package.yml)
echo "$app LPK $version (static forwarder, bump package.yml manually on change)"
