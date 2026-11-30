#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 )); then
    echo "Usage: $0 <platform> <image> [image...]" >&2
    exit 2
fi

platform=$1
shift

max_attempts=${DOCKER_PULL_MAX_ATTEMPTS:-5}
initial_delay=${DOCKER_PULL_INITIAL_DELAY:-2}
docker_cmd=${DOCKER_PULL_CMD:-docker}

seen=$'\n'
for image in "$@"; do
    if [[ $seen == *$'\n'"$image"$'\n'* ]]; then
        continue
    fi
    seen+="$image"$'\n'

    delay=$initial_delay
    attempt=1
    while true; do
        status=0
        "$docker_cmd" pull --platform "$platform" "$image" || status=$?
        if (( status == 0 )); then
            break
        fi
        if (( attempt >= max_attempts )); then
            echo "Failed to pull $image after $max_attempts attempts" >&2
            exit "$status"
        fi
        echo "docker pull failed for $image (attempt $attempt/$max_attempts); retrying in ${delay}s..." >&2
        sleep "$delay"
        delay=$((delay * 2))
        attempt=$((attempt + 1))
    done
done
