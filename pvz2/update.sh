#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && command -v proxy >/dev/null; then
    exec proxy "$0" "$@"
fi
cd "$(dirname "$0")"

IMAGE=gaozih/pvzge
stable='(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)'

version=$(yq -er '.version' package.yml)
old_image=$(yq -er '.services.pvz2.image' lzc-manifest.yml)
if ! [[ $version =~ ^$stable([.][1-9][0-9]*)?$ ]]; then
    echo "Invalid PvZ2 package version '$version'" >&2
    exit 1
fi
IFS=. read -r major minor patch revision <<< "$version"
base="$major.$minor.$patch"

# Upstream stopped publishing versioned Docker tags after v0.12.1 and only rolls :latest.
# Pin :latest by its multi-arch manifest index digest; only pull the 1.2 GB image when the digest changes.
digest=$(skopeo inspect --override-os linux --override-arch amd64 \
    --format '{{.Digest}}' "docker://${IMAGE}:latest")
if ! [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "Unexpected digest '$digest' for ${IMAGE}:latest" >&2
    exit 1
fi
new_image="${IMAGE}@${digest}"

if [[ $old_image == "$new_image" ]]; then
    echo "PvZ2 Gardendless $version already uses $old_image"
    exit 0
fi

# Extract the real bundled game version from index.html inside the pinned image.
html=$(docker run --rm --pull=missing --platform linux/amd64 \
    --entrypoint cat "$new_image" /usr/share/nginx/html/index.html)
upstream=$(python3 -c '
import re, sys
match = re.search(r"<title>[^<]*\|\s*([0-9]+\.[0-9]+\.[0-9]+)\s*</title>", sys.stdin.read())
if not match:
    sys.exit(1)
print(match.group(1))
' <<< "$html")
if ! [[ $upstream =~ ^$stable$ ]]; then
    echo "Invalid upstream version '$upstream' in ${new_image}" >&2
    exit 1
fi

if [[ $(printf '%s\n' "$upstream" "$base" | sort -V | tail -1) != "$upstream" ]]; then
    echo "Upstream version $upstream in $new_image is older than tracked $base" >&2
    exit 1
fi

if [[ $upstream != "$base" ]]; then
    next=$upstream
else
    next="$base.$((${revision:-0} + 1))"
fi

LPK_IMAGE="$new_image" yq -i '.services.pvz2.image = strenv(LPK_IMAGE)' lzc-manifest.yml
LPK_VERSION="$next" yq -i '.version = strenv(LPK_VERSION)' package.yml
echo "PvZ2 Gardendless LPK $version -> $next ($new_image)"

if [[ ${1:-} != -N ]]; then
    git diff -- lzc-manifest.yml package.yml
fi
