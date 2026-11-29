#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/smoke-netmap.sh" aipod 192.168.50.12 http://192.168.50.12:8080/ "$@"
