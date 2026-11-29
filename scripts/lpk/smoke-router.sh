#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/smoke-netmap.sh" router 192.168.50.1 http://192.168.50.1/ "$@"
