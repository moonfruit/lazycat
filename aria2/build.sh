#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
read -r version digest < ariang.lock
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
archive="AriaNg-$version.zip"
curl -fsSL --retry 3 "https://github.com/mayswind/AriaNg/releases/download/$version/$archive" -o "$tmp/$archive"
printf '%s  %s\n' "$digest" "$tmp/$archive" | shasum -a 256 --check --status
mkdir -p "$tmp/content/ariang"
unzip -q "$tmp/$archive" -d "$tmp/content/ariang"
python3 - "$tmp/content/ariang/index.html" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
html = path.read_text()
for old, new in [('<html ng-app="ariaNg">', '<html>'),
                 ('</body>', '<script src="instance.js"></script></body>')]:
    if html.count(old) != 1:
        sys.exit(f"Unexpected AriaNg entry point: {old}")
    html = html.replace(old, new)
path.write_text(html)
PY
install -m 644 instance.js "$tmp/content/ariang/instance.js"
mkdir "$tmp/content/aria2" "$tmp/content/crond"
install -m 644 dist/aria2/aria2.conf "$tmp/content/aria2/"
install -m 755 dist/aria2/init.sh "$tmp/content/aria2/"
install -m 644 dist/crond/root "$tmp/content/crond/"
install -m 755 dist/crond/update-settings.sh "$tmp/content/crond/"
mkdir -p out
rsync -a --delete "$tmp/content/" out/
