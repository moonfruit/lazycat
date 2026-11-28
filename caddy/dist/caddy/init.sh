#!/bin/busybox sh
set -eu
cd /etc/caddy

# A checksum identifies the last packaged default. An untracked configuration
# can also be user-provided, including on installations older than this marker.
if [ -f Caddyfile ]; then
    [ -f Caddyfile.md5 ] && md5sum -s -c Caddyfile.md5 || exit 0
fi

cp /pkg/Caddyfile Caddyfile.new
md5sum /pkg/Caddyfile | sed 's|/pkg/Caddyfile$|Caddyfile|' > Caddyfile.md5.new
mv Caddyfile.new Caddyfile
mv Caddyfile.md5.new Caddyfile.md5
