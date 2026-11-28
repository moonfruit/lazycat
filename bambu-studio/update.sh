#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

image=lscr.io/linuxserver/bambustudio
tag=$(gh api repos/linuxserver/docker-bambustudio/releases/latest --jq '.tag_name')
# Bambu's four-component application version is also the complete LPK version.
# Freeze the first ls revision published for each version: Release assets are immutable.
if [[ ! $tag =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)-ls[0-9]+$ ]]; then
    echo "Unexpected Bambu Studio image tag: $tag" >&2
    exit 1
fi
latest="$((10#${BASH_REMATCH[1]})).$((10#${BASH_REMATCH[2]})).$((10#${BASH_REMATCH[3]})).$((10#${BASH_REMATCH[4]}))"
# The source format represents a zero fourth component using three components.
latest=${latest%.0}
current=$(yq -er '.version' package.yml)
if [[ $current == "$latest" || $(printf '%s\n' "$latest" "$current" | sort -V | tail -1) != "$latest" ]]; then
    echo "Keeping Bambu Studio LPK $current (upstream $tag)"
    exit 0
fi
IMAGE="$image:$tag" yq -i '.services.studio.image = strenv(IMAGE)' lzc-manifest.yml
VERSION="$latest" yq -i '.version = strenv(VERSION)' package.yml
echo "Bambu Studio LPK $current -> $latest ($tag)"
if [[ ${1:-} != -N ]]; then
    git diff -- package.yml lzc-manifest.yml
fi
