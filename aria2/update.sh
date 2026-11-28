#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && command -v proxy >/dev/null; then
    exec proxy "$0" "$@"
fi
cd "$(dirname "$0")"
release=$(gh api repos/mayswind/AriaNg/releases/latest)
tag=$(jq -er '.tag_name | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<< "$release")
digest=$(jq -er --arg name "AriaNg-$tag.zip" '
    first(.assets[] | select(.name == $name) | .digest | strings
          | select(test("^sha256:[0-9a-f]{64}$")) | ltrimstr("sha256:"))' <<< "$release")
aria2=$(cd .. && scripts/images/version.sh aria2)
crond=$(cd .. && scripts/images/version.sh crond)
[[ $aria2 =~ ^([0-9]+\.[0-9]+\.[0-9]+)-r[0-9]+$ ]]
base=${BASH_REMATCH[1]}
current=$(yq -er '.version' package.yml)
if [[ $(cat ariang.lock) != "$tag $digest" ||
      $(yq -er '.services.aria2.image' lzc-manifest.yml) != "ghcr.io/moonfruit/aria2:$aria2" ||
      $(yq -er '.services.crond.image' lzc-manifest.yml) != "ghcr.io/moonfruit/crond:$crond" ]]; then
    version=$base
    if [[ $current == "$base" || $current == "$base".* ]]; then
        revision=${current#"$base"}
        version="$base.$((${revision#.} + 1))"
    fi
    # Keep the template quoting and the rest of the manifest intact.
    ARIA2_IMAGE="ghcr.io/moonfruit/aria2:$aria2" CROND_IMAGE="ghcr.io/moonfruit/crond:$crond" \
        yq -i '.services.aria2.image = strenv(ARIA2_IMAGE) | .services.crond.image = strenv(CROND_IMAGE)' lzc-manifest.yml
    printf '%s %s\n' "$tag" "$digest" > ariang.lock
    VERSION="$version" yq -i '.version = strenv(VERSION)' package.yml
    echo "AriaNg LPK $current -> $version"
fi
if [[ ${1:-} != -N ]]; then
    git diff -- ariang.lock package.yml lzc-manifest.yml
fi
