#!/usr/bin/env bash
set -euo pipefail

# On an unchanged daily check, an absent catalog entry must still trigger a repair.
public_catalog="$RUNNER_TEMP/current-catalog-public.json"
personal_catalog="$RUNNER_TEMP/current-catalog-personal.json"
if [[ $CHECK_UPSTREAM == true ]]; then
    base="https://${GITHUB_REPOSITORY_OWNER,,}.github.io/${GITHUB_REPOSITORY#*/}/source/v2"
    if ! curl -fsSL --max-time 30 "$base/index.json" > "$public_catalog"; then
        echo '{}' > "$public_catalog"
    fi
    if ! curl -fsSL --max-time 30 "$base/personal.json" > "$personal_catalog"; then
        echo '{}' > "$personal_catalog"
    fi
fi

targets=()
while IFS= read -r slug; do
    if [[ $EVENT != workflow_dispatch || $CHECK_UPSTREAM == true ]]; then
        "./$slug/update.sh" -N
    fi
    mapfile -t extra_inputs < <(jq -r --arg slug "$slug" '.lpk[$slug].inputs[]?' .github/release-targets.json)
    if [[ $CHECK_UPSTREAM == true ]] && git diff --quiet -- "$slug" "${extra_inputs[@]}"; then
        version=$(yq -er '.version' "$slug/package.yml")
        package=$(jq -er --arg slug "$slug" '.lpk[$slug].package' .github/release-targets.json)
        visibility=$(jq -r --arg slug "$slug" '.lpk[$slug].visibility // "public"' .github/release-targets.json)
        catalog=$public_catalog
        if [[ $visibility == personal ]]; then
            catalog=$personal_catalog
        fi
        if jq -es --arg v "$version" --arg pkg "$package" \
            'any(.[].apps[]?; .packageId == $pkg and .latestVersion.version == $v)' "$catalog" >/dev/null; then
            continue
        fi
    fi
    targets+=("$slug")
done < <(jq -r '.[]' <<< "$SELECTED")

git diff --binary --output="$RUNNER_TEMP/lpk-updates.patch"
patch=false
[[ ! -s "$RUNNER_TEMP/lpk-updates.patch" ]] || patch=true
{
    echo "targets=$(jq -cn --args '$ARGS.positional' "${targets[@]}")"
    echo "patch=$patch"
    echo "revision=$(git rev-parse HEAD)"
} >> "$GITHUB_OUTPUT"
