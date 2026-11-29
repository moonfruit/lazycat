#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/smoke-forward.sh" switch1 http://192.168.50.5/ "$@"
