#!/usr/bin/env bash
set -euo pipefail

if [[ $EVENT != workflow_dispatch || $CHECK_UPSTREAM == true ]]; then
    "./$APP/update.sh" -N
fi
patch="$RUNNER_TEMP/lpk-updates.patch"
git diff --binary --output="$patch"
if [[ -s $patch ]]; then
    echo 'patch=true' >> "$GITHUB_OUTPUT"
elif [[ $CHECK_UPSTREAM == true ]]; then
    version=$(yq -er '.version' "$APP/package.yml")
    package=$(jq -er --arg app "$APP" '.lpk[$app].package' .github/release-targets.json)
    visibility=$(jq -r --arg app "$APP" '.lpk[$app].visibility // "public"' .github/release-targets.json)
    catalog=index
    if [[ $visibility == personal ]]; then catalog=personal; fi
    base="https://${GITHUB_REPOSITORY_OWNER,,}.github.io/${GITHUB_REPOSITORY#*/}/source/v2"
    if curl -fsSL --max-time 30 "$base/$catalog.json" |
        jq -es --arg v "$version" --arg pkg "$package" \
            'any(.[].apps[]?; .packageId == $pkg and .latestVersion.version == $v)' >/dev/null; then
        echo 'build=false' >> "$GITHUB_OUTPUT"
        exit 0
    fi
fi
echo 'build=true' >> "$GITHUB_OUTPUT"
