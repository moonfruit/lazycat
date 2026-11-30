#!/usr/bin/env bash
set -euo pipefail

manifest=$1
platform=$2
version=$3
lpk=$4
[[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[1-9][0-9]*)?$ ]]
image=$(yq -er '.services.caddy.image' "$manifest")
[[ $image == "caddy:${BASH_REMATCH[1]}" ]]
yq -e '
    .application.multi_instance == true and .ext_config.enable_document_access == true and
    (.application.upstreams | any_c(.location == "/" and .backend == "http://caddy/")) and
    (.services.caddy.binds | any_c(. == "/lzcapp/run/mnt/home/Public:/srv")) and
    .services.caddy.setup_script == "/pkg/init.sh"
' "$manifest" >/dev/null

work=$(mktemp -d)
container=
cleanup() {
    if [[ -n $container ]]; then docker rm -f "$container" >/dev/null; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$work/pkg/admin" "$work/public"
python3 - "$lpk" "$work/pkg" <<'PY'
import sys
import tarfile
from pathlib import Path

def check_members(archive, expected):
    files = [item for item in archive if not item.isdir()]
    if sorted(item.name for item in files) != sorted(expected) or any(not item.isfile() for item in files):
        sys.exit(f"Unexpected LPK contents: {[item.name for item in files]}")

with tarfile.open(sys.argv[1]) as outer:
    check_members(outer, ["manifest.yml", "package.yml", "icon.png", "content.tar"])
    with tarfile.open(fileobj=outer.extractfile("content.tar")) as payload:
        names = ["Caddyfile", "init.sh", "admin/index.html"]
        check_members(payload, ["caddy/" + name for name in names])
        for name in names:
            item = payload.getmember("caddy/" + name)
            output = Path(sys.argv[2], name)
            output.write_bytes(payload.extractfile(item).read())
            output.chmod(item.mode & 0o777)
PY

printf 'Caddy download smoke test\n' > "$work/public/sample.txt"
"$(dirname "$0")/docker-pull.sh" "$platform" "$image"
container=$(docker run -d --platform "$platform" -p 127.0.0.1::80 \
    -v "$work/pkg:/pkg:ro" -v "$work/public:/srv:ro" --tmpfs /etc/caddy \
    --entrypoint sh "$image" -ec '/pkg/init.sh && exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile')
address=$(docker port "$container" 80/tcp)
request=(curl --noproxy '*' -fsS --max-time 5 --retry 20 --retry-all-errors --retry-delay 1)
"${request[@]}" "http://$address/" > "$work/list.html"
grep -Fq 'sample.txt' "$work/list.html"
"${request[@]}" "http://$address/sample.txt" | cmp - "$work/public/sample.txt"
"${request[@]}" "http://$address/admin/" | cmp - "$work/pkg/admin/index.html"
installed=$(docker exec "$container" caddy version)
[[ ${installed%% *} == "v${image#caddy:}" ]]

docker exec "$container" sh -ec '
    cd /etc/caddy
    cmp /pkg/Caddyfile Caddyfile
    echo managed-old > Caddyfile
    md5sum Caddyfile > Caddyfile.md5
    /pkg/init.sh
    cmp /pkg/Caddyfile Caddyfile
    echo custom > Caddyfile
    /pkg/init.sh
    test "$(cat Caddyfile)" = custom
    rm Caddyfile.md5
    /pkg/init.sh
    test "$(cat Caddyfile)" = custom'
echo "Caddy $version on $platform verified file browsing, download, admin page and configuration upgrades"
