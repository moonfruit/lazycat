#!/usr/bin/env bash
set -euo pipefail

refresh_pins() {
    local attempt workflow_sha registration newest
    local paths=(.github/workflows/build-images.yml .github/workflows/release-image.yml scripts/images scripts/ci)
    workflow_sha=$(git rev-parse HEAD)
    registration=$(jq -ceS '.images' .github/release-targets.json)
    if [[ $TARGET == qemu ]]; then paths+=(.github/workflows/build-qemu.yml); fi
    paths+=("docker/$TARGET" ":(exclude)docker/$TARGET/Dockerfile")
    for attempt in 1 2 3; do
        git fetch --quiet origin main
        # The run still executes the workflow definition from its triggering commit.
        # A newer definition or helper must have its own run before it can label an image.
        newest=$(git show FETCH_HEAD:.github/release-targets.json | jq -ceS '.images')
        if [[ $registration != "$newest" ]] || ! git diff --quiet "$workflow_sha" FETCH_HEAD -- "${paths[@]}"; then
            echo "Image release rules changed on main. Deferring to a run using the new rules."
            action=deferred
            return 0
        fi
        git switch --quiet --detach FETCH_HEAD
        "docker/$TARGET/update.sh" -N
        if [[ $TARGET == qemu ]] && ! git diff --quiet -- docker/qemu/Dockerfile; then
            # Only record a new upstream pin after its packages install and both binaries work.
            docker build --pull --no-cache --platform linux/amd64 -t qemu-ci:pin docker/qemu
            docker/qemu/smoke.sh qemu-ci:pin "$(scripts/images/version.sh qemu)"
        fi
        git add -- "docker/$TARGET/Dockerfile"
        if git diff --cached --quiet; then return 0; fi
        git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
            commit -m 'chore(images): update scheduled image pins'
        if git push origin HEAD:refs/heads/main; then return 0; fi
        echo "Push attempt $attempt failed; checking the latest main before retrying." >&2
    done
    return 1
}

inspect_tag() {
    local reference=$1
    local error_file="$RUNNER_TEMP/inspect-image.err"
    if skopeo inspect --override-os linux --override-arch amd64 --retry-times 2 --no-tags \
        "docker://$reference" 2>"$error_file"; then return 0; fi
    if grep -Eiq 'manifest unknown|name unknown' "$error_file"; then echo '{}'; return 0; fi
    cat "$error_file" >&2
    return 1
}

action=build
if [[ $TARGET == qemu ]]; then action=qemu; fi
if [[ $EVENT == schedule ]]; then
    refresh_pins
    if [[ $action == build ]]; then
        expected=$(scripts/images/source-id.sh "$TARGET")
        image="ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/$TARGET"
        latest=$(inspect_tag "$image:latest")
        published=$(jq -r '.Labels["io.github.moonfruit.image-source"] // ""' <<< "$latest")
        if [[ $expected == "$published" ]]; then
            version=$(scripts/images/version.sh "$TARGET")
            alias=$(inspect_tag "$image:$version")
            digest=$(jq -er '.Digest | select(test("^sha256:[a-f0-9]{64}$"))' <<< "$latest")
            if [[ $(jq -r '.Digest // ""' <<< "$alias") == "$digest" ]]; then
                action=current
            else
                action=repair
                echo "digest=$digest" >> "$GITHUB_OUTPUT"
            fi
        fi
    fi
fi
echo "$TARGET: $action"
echo "action=$action" >> "$GITHUB_OUTPUT"
echo "sha=$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"
