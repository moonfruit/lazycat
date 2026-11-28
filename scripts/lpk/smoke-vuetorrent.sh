#!/usr/bin/env bash
set -euo pipefail
manifest=$1
platform=$2
version=$3
lpk=$4
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/content"
tar -xOf "$lpk" content.tar | tar -xf - -C "$work/content"
go build -o "$work/render" vuetorrent/tests/render.go
FIXTURE_PASSWORD='fixture-a-$-only' "$work/render" "$manifest" a.example.test '' | yq -o=json 'explode(.)' > "$work/a.json"
FIXTURE_PASSWORD='fixture-b-$-only' "$work/render" "$manifest" b.example.test 41020 | yq -o=json 'explode(.)' > "$work/b.json"
python3 vuetorrent/tests/smoke.py "$work" "$platform" "$version"
