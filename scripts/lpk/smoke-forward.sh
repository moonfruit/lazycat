#!/usr/bin/env bash
set -euo pipefail

app=$1
expected_backend=$2
manifest=$3
platform=$4
version=$5
lpk=$6

[[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[1-9][0-9]*)?$ ]]
EXPECTED_SUBDOMAIN="$app" EXPECTED_BACKEND="$expected_backend" yq -e '
    .application.subdomain == strenv(EXPECTED_SUBDOMAIN) and
    (.application.public_path | contains(["/"])) and
    (.application.upstreams | any_c(.location == "/" and .backend == strenv(EXPECTED_BACKEND)))
' "$manifest" >/dev/null

python3 - "$lpk" <<'PY'
import sys
import tarfile

with tarfile.open(sys.argv[1]) as outer:
    names = sorted(m.name for m in outer if not m.isdir())
    if names != ["icon.png", "manifest.yml", "package.yml"]:
        sys.exit(f"Unexpected LPK members: {names}")
    icon = outer.extractfile("icon.png").read()
    if not icon.startswith(b"\x89PNG\r\n\x1a\n"):
        sys.exit("Invalid icon.png in LPK")
PY

echo "$app $version on $platform passed LPK v2 forwarder checks"
