#!/usr/bin/env bash
set -euo pipefail

manifest=$1
platform=$2
version=$3
lpk=$4
[[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[1-9][0-9]*)?$ ]]
image_version=${BASH_REMATCH[1]}
image="tailscale/tailscale:v$image_version"

# lzc-manifest.yml uses Go template syntax, so validate key declarations directly.
(( $(grep -Fxc "    image: $image" "$manifest") == 2 ))
grep -Fq '    - /=http://web:5252/' "$manifest"
grep -Fq '      - TS_DEBUG_FIREWALL_MODE=nftables' "$manifest"
if grep -Eq 'ingress:|5253|tsproxy' "$manifest"; then
    echo "Unexpected diagnostic ingress or tsproxy reference in manifest" >&2
    exit 1
fi

work=$(mktemp -d)
run_vol=$(docker volume create "tailscale-smoke-run-${RANDOM}-$$")
containers=()
cleanup() {
    for c in "${containers[@]}"; do
        docker logs --tail 40 "$c" || true
        docker rm -f "$c" >/dev/null || true
    done
    docker volume rm "$run_vol" >/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work/content"
python3 - "$lpk" "$work/content" <<'PY'
import sys
import tarfile
from pathlib import Path

with tarfile.open(sys.argv[1]) as outer:
    names = sorted(m.name for m in outer if not m.isdir())
    expected_outer = sorted(["manifest.yml", "package.yml", "icon.png", "deploy_params.yml", "compose.override.yml", "content.tar"])
    if names != expected_outer:
        sys.exit(f"Unexpected LPK members: {names}")
    with tarfile.open(fileobj=outer.extractfile("content.tar")) as payload:
        files = [m for m in payload if not m.isdir()]
        expected_content = ["tailscaled.sh", "web.sh"]
        if sorted(m.name for m in files) != expected_content or any(not m.isfile() for m in files):
            sys.exit(f"Unexpected content.tar members: {[m.name for m in files]}")
        for member in files:
            out = Path(sys.argv[2], member.name)
            out.write_bytes(payload.extractfile(member).read())
            out.chmod(member.mode & 0o777)
PY

tun_args=()
extra_args=()
if [[ -c /dev/net/tun ]]; then
    tun_args=(--device /dev/net/tun:/dev/net/tun --cap-add=NET_ADMIN --cap-add=NET_RAW)
else
    extra_args=(-e TS_TAILSCALED_EXTRA_ARGS=--tun=userspace-networking)
fi

"$(dirname "$0")/docker-pull.sh" "$platform" "$image"
tailscaled=$(docker run -d --platform "$platform" \
    "${tun_args[@]}" "${extra_args[@]}" \
    -e TS_DEBUG_FIREWALL_MODE=nftables \
    -v "$work/content:/lzcapp/pkg/content:ro" \
    --tmpfs /var/lib \
    -v "$run_vol:/var/run/tailscale" \
    --entrypoint sh "$image" /lzcapp/pkg/content/tailscaled.sh)
containers+=("$tailscaled")

for _ in $(seq 1 30); do
    if docker exec "$tailscaled" test -S /var/run/tailscale/tailscaled.sock; then
        break
    fi
    sleep 1
done
docker exec "$tailscaled" test -S /var/run/tailscale/tailscaled.sock

installed=$(docker exec "$tailscaled" tailscale version | head -n 1)
[[ $installed == "$image_version" ]]

web=$(docker run -d --platform "$platform" \
    -p 127.0.0.1::5252 \
    -e LAZYCAT_APP_DOMAIN=tailscale.box.test \
    -e TS_HOSTNAME=smoke-box \
    -e TS_EXTRA_ARGS=--accept-routes \
    -v "$work/content:/lzcapp/pkg/content:ro" \
    -v "$run_vol:/var/run/tailscale" \
    --entrypoint sh "$image" /lzcapp/pkg/content/web.sh)
containers+=("$web")

address=$(docker port "$web" 5252/tcp)
homepage=$(curl --noproxy '*' -fsS --max-time 5 --retry 20 --retry-all-errors --retry-delay 1 "http://$address/")
[[ $homepage == *Tailscale* ]]

docker exec "$web" tailscale status --json | jq -e '.BackendState == "NeedsLogin"' >/dev/null
echo "Tailscale $installed on $platform passed tailscaled + web smoke checks"
