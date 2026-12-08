#!/usr/bin/env bash
set -euo pipefail

scope=("$@" .github/release-targets.json .github/workflows/{publish-lpks,verify-lpk}.yml scripts/{lpk,ci})
for slug in "$@"; do
    while IFS= read -r extra; do
        scope+=("$extra")
    done < <(jq -r --arg slug "$slug" '.lpk[$slug].inputs[]?' .github/release-targets.json)
done
git fetch --quiet origin main
latest=$(git rev-parse FETCH_HEAD)
if [[ $HAS_UPDATES != true ]]; then
    git diff --exit-code HEAD "$latest" -- "${scope[@]}"
    exit
fi

# Compute the exact tree the build tested, without modifying the checkout.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
patch="$RUNNER_TEMP/lpk-updates.patch"
tested=$(
    set -e
    export GIT_INDEX_FILE="$tmp/index"
    git read-tree HEAD
    git apply --cached "$patch"
    git write-tree
)
if git diff --quiet "$tested" "$latest" -- "${scope[@]}"; then
    # A prior attempt may have pushed the versions and then failed to publish.
    git switch --quiet --detach "$latest"
else
    # A sibling app may already have recorded exactly the same shared Go inputs.
    git diff --name-only -z HEAD "$latest" -- "${scope[@]}" > "$tmp/changed"
    while IFS= read -r -d '' path; do
        git diff --exit-code "$tested" "$latest" -- ":(literal)$path"
    done < "$tmp/changed"
    git switch --quiet --detach "$latest"
    git apply --3way --index "$patch"
    git -c user.name='github-actions[bot]' \
        -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
        commit -m 'chore(lpk): update tested application versions'
    git push origin HEAD:refs/heads/main
fi
