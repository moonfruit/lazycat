#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/../scripts/lpk/update-netmap.sh" aipod "${1:-}"
