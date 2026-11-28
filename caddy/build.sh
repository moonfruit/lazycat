#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Only these three files belong in the public LPK, including on a developer machine.
mkdir -p out
rsync -a --delete-excluded \
    --include=/caddy/ --include=/caddy/admin/ --include=/caddy/Caddyfile \
    --include=/caddy/init.sh --include=/caddy/admin/index.html --exclude='*' dist/ out/
