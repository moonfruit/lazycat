#!/usr/bin/env bash
set -euo pipefail

manifest=$1
platform=$2
version=$3
lpk=$4
[[ $platform == linux/amd64 ]]
work=$(mktemp -d)
network=$(docker network create "ariang-smoke-${RANDOM}-$$")
containers=()
cleanup() {
    if (( ${#containers[@]} )); then docker rm -f "${containers[@]}" >/dev/null; fi
    docker network rm "$network" >/dev/null
    rm -rf "$work"
}
trap cleanup EXIT
tar -xOf "$lpk" content.tar | tar -xf - -C "$work"
cmp aria2/instance.js "$work/ariang/instance.js"
grep -Fq '<script src="instance.js">' "$work/ariang/index.html"
if grep -Eq 'settings/rpc/set|ng-app="ariaNg"' "$work/ariang/index.html" ||
   grep -Eq '^rpc-secret=' "$work/aria2/aria2.conf"; then exit 1; fi
yq -e '.application.multi_instance == true and .application.public_path == null and
  (.application.routes | any_c(. == "/instance.json=file:///lzcapp/var/ariang/instance.json")) and
  (.application.upstreams | any_c(.location == "/jsonrpc" and .backend == "http://aria2:6800/jsonrpc" and .trim_url_suffix == "/")) and
  (.services.aria2.environment[0] == .services.crond.environment[0])' "$manifest" >/dev/null

aria2=$(yq -er '.services.aria2.image' "$manifest")
crond=$(yq -er '.services.crond.image' "$manifest")
export ARIA2_RPC_SECRET
ARIA2_RPC_SECRET=$(openssl rand -hex 32)
mkdir "$work/fixture"
printf '203.0.113.19\n' > "$work/fixture/ip"
printf 'udp://tracker.example:80/announce\n' > "$work/fixture/trackers"
printf 'AriaNg download smoke test\n' > "$work/fixture/download.txt"
"$(dirname "$0")/docker-pull.sh" "$platform" busybox:1.37.0 "$aria2" "$crond"
containers+=("$(docker run -d --platform "$platform" --network "$network" --network-alias fixture \
    -v "$work/fixture:/fixture:ro" busybox:1.37.0 httpd -f -p 8080 -h /fixture)")
containers+=("$(docker run -d --platform "$platform" --network "$network" --network-alias aria2 \
    -e ARIA2_RPC_SECRET -v "$work/aria2:/pkg:ro" --entrypoint sh "$aria2" -ec '
      mkdir -p /root/.aria2 /run/ariang /downloads
      /pkg/init.sh
      exec aria2c')")

docker run --rm -i --platform "$platform" --network "$network" -e ARIA2_RPC_SECRET \
    -v "$work/crond:/scripts:ro" --entrypoint sh "$crond" -eu <<'SH'
rpc() {
    printf '%s' "$1" | curl -sS --retry 8 --retry-all-errors --retry-delay 1 \
        -H 'Content-Type: application/json' --data-binary @- http://aria2:6800/jsonrpc
}
call() {
    rpc '{"jsonrpc":"2.0","id":"test","method":"aria2.'"$1"'","params":["token:'"$ARIA2_RPC_SECRET"'"'"${2:-}"']}'
}
call getVersion | grep -q '"version"'
rpc '{"jsonrpc":"2.0","id":"test","method":"aria2.getVersion","params":[]}' | grep -q '"error"'
IP_URL=http://fixture:8080/ip TRACKER_URL=http://fixture:8080/trackers /scripts/update-settings.sh
call getGlobalOption | grep -Fq 'tracker.example:80'
echo 'Applied tracker confirmed'
call addUri ',["http://fixture:8080/download.txt"]' | grep -q '"result"'
SH

for ((i=0; i<30; i++)); do
    if docker exec "${containers[1]}" test -f /downloads/download.txt; then break; fi
    sleep 1
done
docker exec "${containers[1]}" cat /downloads/download.txt | cmp "$work/fixture/download.txt" -
docker exec "${containers[1]}" sh -ec 'test "$(cat /run/ariang/instance.json)" = "{\"secret\":\"$ARIA2_RPC_SECRET\"}"'
echo "AriaNg $version passed RPC, cron and download checks on $platform"
