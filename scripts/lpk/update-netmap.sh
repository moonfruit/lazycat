#!/usr/bin/env bash
set -euo pipefail
if [[ -z ${PROXY_ENABLED:-} ]] && command -v proxy >/dev/null; then
    exec proxy "$0" "$@"
fi

app=${1:?Usage: update-netmap.sh <app-slug> [-N]}
flag=${2:-}
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"

go -C router/src get -u gitee.com/linakesi/remotesocks
go -C router/src mod tidy

current=$(yq -er '.version' "$app/package.yml")
committed=$(git show "HEAD:./$app/package.yml" | yq -er '.version')
if ! [[ $current =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Invalid $app LPK version: $current" >&2
    exit 1
fi
next="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"

# A sibling release can record the shared Go files before this app publishes.
baseline=HEAD
tag="refs/tags/lpk-$app-v$current"
if git show-ref --verify --quiet "$tag"; then baseline=$tag; fi
if [[ $current == "$committed" ]] && ! git diff --quiet "$baseline" -- router/src/go.mod router/src/go.sum; then
    LPK_VERSION="$next" yq -i '.version = strenv(LPK_VERSION)' "$app/package.yml"
    echo "$app LPK $current -> $next (Go dependencies updated)"
else
    echo "$app LPK $current (netmap dependencies up to date)"
fi

if [[ $flag != -N ]]; then
    git diff -- router/src/go.mod router/src/go.sum "$app/package.yml"
fi
