#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && command -v proxy >/dev/null; then
    exec proxy "$0" "$@"
fi
cd "$(dirname "$0")"

latest() {
    skopeo list-tags "docker://docker.io/datalust/$1" | jq -er '
        [.Tags[] | select(test("^[0-9]+[.][0-9]+[.][0-9]+$"))]
        | max_by(split(".") | map(tonumber)) // error("No stable image tag")'
}
seq=$(latest seq)
gelf=$(latest seq-input-gelf)
old_seq=$(yq -er '.services.seq.image | sub("^datalust/seq:", "")' lzc-manifest.yml)
old_gelf=$(yq -er '.services.gelf.image | sub("^datalust/seq-input-gelf:", "")' lzc-manifest.yml)
version=$(yq -er '.version' package.yml)
stable='(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)'
gelf_tag='[0-9]+[.][0-9]+[.][0-9]+'
if ! [[ $seq =~ ^$stable$ && $old_seq =~ ^$stable$ && $gelf =~ ^$gelf_tag$ &&
        $old_gelf =~ ^$gelf_tag$ && $version =~ ^$stable([.][1-9][0-9]*)?$ ]]; then
    echo "Invalid Seq package version or image tag" >&2
    exit 1
fi
IFS=. read -r major minor patch revision <<< "$version"
base="$major.$minor.$patch"
for pair in "$seq $base" "$seq $old_seq" "$gelf $old_gelf"; do
    read -r candidate tracked <<< "$pair"
    if [[ $(printf '%s\n' "$candidate" "$tracked" | sort -V | tail -1) != "$candidate" ]]; then
        echo "Upstream tag $candidate is older than $tracked" >&2
        exit 1
    fi
done

next=$version
if [[ $seq != "$base" ]]; then
    next=$seq
elif [[ $version == "$(git show HEAD:./package.yml | yq -er '.version')" &&
        "datalust/seq-input-gelf:$gelf" != "$(git show HEAD:./lzc-manifest.yml | yq -er '.services.gelf.image')" ]]; then
    # Comparing committed inputs also recovers a retry after only the manifest was written.
    next="$base.$(( ${revision:-0} + 1 ))"
fi
if [[ $seq != "$old_seq" || $gelf != "$old_gelf" ]]; then
    SEQ_IMAGE="datalust/seq:$seq" GELF_IMAGE="datalust/seq-input-gelf:$gelf" \
        yq -i '.services.seq.image = strenv(SEQ_IMAGE) | .services.gelf.image = strenv(GELF_IMAGE)' lzc-manifest.yml
fi
if [[ $next != "$version" ]]; then
    LPK_VERSION="$next" yq -i '.version = strenv(LPK_VERSION)' package.yml
fi
echo "Seq LPK $next (Seq $seq, GELF $gelf)"
if [[ ${1:-} != -N ]]; then
    git diff -- lzc-manifest.yml package.yml
fi
