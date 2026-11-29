#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && command -v proxy >/dev/null; then
    exec proxy "$0" "$@"
fi
cd "$(dirname "$0")"

semver='(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
image_prefix='    image: tailscale/tailscale:v'

# Query Docker Hub tags instead of GitHub Releases because container images can lag behind git tags.
latest=$(skopeo list-tags docker://docker.io/tailscale/tailscale | jq -er '
    [.Tags[] | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$")) | ltrimstr("v")]
    | map(split(".") | map(tonumber))
    | map(select(.[1] % 2 == 0))
    | max // error("No stable tailscale image tag")
    | map(tostring) | join(".")')

version=$(yq -er '.version' package.yml)
mapfile -t pinned < <(sed -nE "s|^${image_prefix}(.+)$|\1|p" lzc-manifest.yml)
if [[ ${#pinned[@]} != 2 || ${pinned[0]} != "${pinned[1]}" ]]; then
    echo "Expected two matching tailscale image pins in lzc-manifest.yml" >&2
    exit 1
fi
old_image=${pinned[0]}

if ! [[ $latest =~ ^$semver$ && $old_image =~ ^$semver$ && $version =~ ^$semver(\.[1-9][0-9]*)?$ ]]; then
    echo "Invalid Tailscale package version '$version' or image tag '$latest'" >&2
    exit 1
fi

IFS=. read -r major minor patch revision <<< "$version"
base="$major.$minor.$patch"
for tracked in "$base" "$old_image"; do
    if [[ $(printf '%s\n' "$latest" "$tracked" | sort -V | tail -n 1) != "$latest" ]]; then
        echo "Upstream tag v$latest is older than tracked $tracked" >&2
        exit 1
    fi
done

if [[ $old_image == "$latest" && $base == "$latest" ]]; then
    echo "Tailscale LPK $version already uses tailscale/tailscale:v$latest"
    exit 0
fi

# Preserve Go template directives in lzc-manifest.yml by replacing only the image tag lines.
next_manifest=$(mktemp ./lzc-manifest.yml.XXXXXX)
trap 'rm -f "$next_manifest"' EXIT
sed "s|^${image_prefix}.*$|${image_prefix}${latest}|" lzc-manifest.yml > "$next_manifest"
if ! cmp -s "$next_manifest" lzc-manifest.yml; then
    chmod 644 "$next_manifest"
    mv "$next_manifest" lzc-manifest.yml
fi

if [[ $base != "$latest" ]]; then
    LPK_VERSION="$latest" yq -i '.version = strenv(LPK_VERSION)' package.yml
    echo "Tailscale LPK $version -> $latest (tailscale/tailscale:v$latest)"
else
    echo "Tailscale LPK $version (tailscale/tailscale:v$latest)"
fi

if [[ ${1:-} != -N ]]; then
    git diff -- lzc-manifest.yml package.yml
fi
