#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

latest=$(skopeo list-tags docker://docker.io/library/caddy | jq -er '
    [.Tags[] | select(test("^(0|[1-9][0-9]*)([.](0|[1-9][0-9]*)){2}$"))]
    | max_by(split(".") | map(tonumber)) // error("No stable Caddy image tag found")
')
exec bash ../scripts/lpk/update-app-version.sh caddy "$latest" "caddy:$latest" "$@"
