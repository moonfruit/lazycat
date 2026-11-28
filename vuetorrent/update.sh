#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && hash proxy 2>/dev/null; then
    exec proxy "$0" "$@"
fi

cd "$(dirname "$0")"
release_tag() {
    gh api "repos/$1/releases/latest" --jq '.tag_name'
}
qbit=$(release_tag linuxserver/docker-qbittorrent)
frontend=$(release_tag VueTorrent/VueTorrent)
backend=$(release_tag VueTorrent/vuetorrent-backend)

semver='(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
image_tag="${semver}(_v${semver})?-ls[0-9]+"
qbit_prefix='    image: lscr.io/linuxserver/qbittorrent:'
vue_prefix='    image: &vue_image ghcr.io/vuetorrent/vuetorrent-backend:'
ui_prefix='      - RELEASE_TYPE='
read_pin() {
    local line
    line=$(rg --no-filename --no-line-number -F "$1" lzc-manifest.yml) || return 1
    printf '%s\n' "${line#"$1"}"
}
old_qbit=$(read_pin "$qbit_prefix")
old_backend=$(read_pin "$vue_prefix")
old_frontend=$(read_pin "$ui_prefix")
version=$(yq -er '.version' package.yml)
committed=$(git show HEAD:./package.yml | yq -er '.version')
if ! [[ $qbit =~ ^$image_tag$ && $old_qbit =~ ^$image_tag$ &&
        $frontend =~ ^v$semver$ && ( $old_frontend == stable || $old_frontend =~ ^v$semver$ ) &&
        $backend =~ ^v$semver$ && $old_backend =~ ^$semver$ &&
        $version =~ ^$semver(\.[1-9][0-9]*)?$ ]]; then
    echo 'Unexpected VueTorrent release tag, manifest pin or LPK version' >&2
    exit 1
fi

# A stale upstream response must not roll an installed component back.
check_forward() {
    if [[ $(printf '%s\n' "$1" "$2" | sort -V | head -n 1) != "$1" ]]; then
        echo "Refusing to roll back $3 from $1 to $2" >&2
        exit 1
    fi
}
base=${qbit%%[_-]*}
old_base=${old_qbit%%[_-]*}
IFS=. read -r major minor patch revision <<< "$version"
package_base="$major.$minor.$patch"
check_forward "$package_base" "$base" LPK
check_forward "$old_base" "$base" qBittorrent
if [[ $old_base == "$base" ]]; then
    check_forward "${old_qbit##*-ls}" "${qbit##*-ls}" LinuxServer
fi
check_forward "$old_backend" "${backend#v}" vuetorrent-backend
if [[ $old_frontend != stable ]]; then
    check_forward "${old_frontend#v}" "${frontend#v}" VueTorrent
fi

# Edit the three literal pins together, preserving the LazyCat Go template.
next_manifest=$(mktemp ./lzc-manifest.yml.XXXXXX)
trap 'rm -f "$next_manifest"' EXIT
sed -e "s|^    image: lscr\.io/linuxserver/qbittorrent:.*$|${qbit_prefix}$qbit|" \
    -e "s|^\(    image: &vue_image ghcr\.io/vuetorrent/vuetorrent-backend:\).*$|\1${backend#v}|" \
    -e "s|^      - RELEASE_TYPE=.*$|${ui_prefix}$frontend|" lzc-manifest.yml > "$next_manifest"
if ! cmp -s "$next_manifest" lzc-manifest.yml; then
    chmod 644 "$next_manifest"
    mv "$next_manifest" lzc-manifest.yml
fi

# Compare with the recorded pins so multiple changes or a retry use one revision.
next=$version
if [[ $package_base != "$base" ]]; then
    next=$base
elif [[ $version == "$committed" ]] &&
    ! git diff --quiet HEAD -G '^    image: (lscr\.io/linuxserver/qbittorrent|&vue_image ghcr\.io/vuetorrent/vuetorrent-backend):|^      - RELEASE_TYPE=' -- lzc-manifest.yml; then
    next="$base.$(( ${revision:-0} + 1 ))"
fi
if [[ $next != "$version" ]]; then
    LPK_VERSION="$next" yq -i '.version = strenv(LPK_VERSION)' package.yml
fi
echo "LPK $next (qBittorrent $qbit, VueTorrent $frontend, backend $backend)"
if [[ ${1:-} != -N ]]; then
    git diff -- lzc-manifest.yml package.yml
fi
