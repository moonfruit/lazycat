#!/usr/bin/env bash
set -euo pipefail

manifest=$1
platform=$2
version=$3
lpk=$4
[[ $platform == linux/amd64 ]]
image=$(yq -er '.services.studio.image' "$manifest")
[[ $image =~ ^lscr\.io/linuxserver/bambustudio:v([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)-ls[0-9]+$ ]]
upstream=${BASH_REMATCH[1]}
read -r a b c d <<< "${upstream//./ }"
canonical="$((10#$a)).$((10#$b)).$((10#$c)).$((10#$d))"
[[ $version == "${canonical%.0}" ]]
yq -e '
    .application.multi_instance == false and .application.gpu_accel == true and
    (.application.upstreams | any_c(.location == "/" and .backend == "https://studio:3001/" and .disable_backend_ssl_verify)) and
    (.services.studio.binds | any_c(. == "/lzcapp/var/config:/config"))
' "$manifest" >/dev/null
[[ $(tar -tf "$lpk" | LC_ALL=C sort) == $'compose.override.yml\nicon.png\nmanifest.yml\npackage.yml' ]]
shm=$(tar -xOf "$lpk" compose.override.yml | yq -er '.services.studio.shm_size')
[[ $shm == 1g ]]
tar -xOf "$lpk" icon.png | cmp bambu-studio/lzc-icon.png -
work=$(mktemp -d)
volume=$(docker volume create)
container=
cleanup() {
    if [[ -n $container ]]; then docker rm -f "$container" >/dev/null; fi
    docker volume rm "$volume" >/dev/null
    rm -rf "$work"
}
trap cleanup EXIT
yq -r '.services.studio.environment[]' "$manifest" > "$work/env"
"$(dirname "$0")/docker-pull.sh" "$platform" "$image"
start_studio() {
    container=$(docker run -d --platform "$platform" --shm-size "$shm" --env-file "$work/env" \
        -p 127.0.0.1::3001 -v "$volume:/config" "$image")
    local address
    address=$(docker port "$container" 3001/tcp)
    curl --noproxy '*' -kfsS --max-time 5 --retry 60 --retry-all-errors --retry-delay 1 \
        "https://$address/" -o "$work/desktop.html"
    grep -Fq '<title>Selkies</title>' "$work/desktop.html"
    for ((i=0; i<90; i++)); do
        if docker exec "$container" sh -c 'pgrep -f "^/opt/bambustudio/bin/bambu-studio( |$)" >/dev/null &&
            test -s /config/.config/BambuStudio/BambuStudio.conf'; then return; fi
        sleep 1
    done
    echo "Bambu Studio did not initialize its desktop and configuration" >&2
    return 1
}
start_studio
docker cp bambu-studio/tests/cube.obj "$container:/tmp/cube.obj"
docker exec "$container" sh -ec '
    mkdir /tmp/lpk-slice
    cd /tmp/lpk-slice
    /opt/bambustudio/AppRun --datadir /tmp/lpk-profile --arrange 1 --slice 0 --outputdir . /tmp/cube.obj
    grep -Fxq "; BambuStudio $1" plate_1.gcode
    grep -Eq "^; total layer number: [1-9][0-9]*" plate_1.gcode
    grep -Eq "^G1 .*X.*Y.*E[.0-9]" plate_1.gcode
' sh "$upstream"

docker rm -f "$container" >/dev/null
container=
config=/config/.config/BambuStudio/BambuStudio.conf
docker run --rm --platform "$platform" -v "$volume:/config" --entrypoint python3 "$image" -c '
import json, sys
from pathlib import Path
file = Path(sys.argv[1])
settings = json.loads(file.read_text())
settings["app"]["backup_interval"] = "17"
file.write_text(json.dumps(settings))
' "$config"
start_studio
docker exec "$container" python3 -c '
import json, sys
with open(sys.argv[1]) as settings:
    assert json.load(settings)["app"]["backup_interval"] == "17"
' "$config"
echo "Bambu Studio $version on $platform verified HTTPS desktop, slicing and retained configuration"
