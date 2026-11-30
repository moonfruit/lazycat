#!/usr/bin/env bash
set -euo pipefail

manifest=$1
platform=$2
version=$3
[[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[1-9][0-9]*)?$ ]]
app_version=${BASH_REMATCH[1]}
image=$(yq -er '.services.pvz2.image' "$manifest")
[[ $image =~ ^gaozih/pvzge@sha256:[0-9a-f]{64}$ ]]
backend=$(yq -er '.application.upstreams[] | select(.location == "/") | .backend' "$manifest")
[[ $backend == 'http://pvz2/' ]]
yq -e '.application.public_path | contains(["/"])' "$manifest" >/dev/null

"$(dirname "$0")/docker-pull.sh" "$platform" "$image"
container=$(docker run -d --platform "$platform" -p 127.0.0.1::80 "$image")
trap 'docker logs --tail 40 "$container"; docker rm -f "$container" >/dev/null' EXIT
address=$(docker port "$container" 80/tcp)
request=(curl --noproxy '*' -fsS --max-time 5 --retry 15 --retry-all-errors --retry-delay 1)

homepage=$("${request[@]}" "http://$address/")
[[ $homepage == *"<title>PvZ2 Gardendless Online | $app_version</title>"* ]]
[[ $homepage == *'id="GameCanvas"'* ]]
"${request[@]}" "http://$address/src/import-map.json" | jq -e '.imports | length > 0' >/dev/null
"${request[@]}" -o /dev/null "http://$address/style.css"
"${request[@]}" -o /dev/null "http://$address/index.js"
echo "PvZ2 Gardendless $app_version on $platform passed / and static asset checks"
