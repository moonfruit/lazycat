#!/usr/bin/env bash
set -euo pipefail

app=$1
expected_target=$2
expected_backend=$3
manifest=$4
platform=$5
version=$6
lpk=$7

[[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[1-9][0-9]*)?$ ]]
EXPECTED_TARGET="$expected_target" EXPECTED_BACKEND="$expected_backend" yq -e '
    (.application.upstreams | any_c(.location == "/" and .backend == strenv(EXPECTED_BACKEND) and
        .backend_launch_command == ("/lzcapp/pkg/content/netmap -target=" + strenv(EXPECTED_TARGET) + " -port=33 -udp-port=34"))) and
    (.application.ingress | any_c(.protocol == "tcp" and .port == 33 and .publish_port == "0-65535" and .send_port_info == true)) and
    (.application.ingress | any_c(.protocol == "udp" and .port == 34 and .publish_port == "0-65535" and .send_port_info == true))
' "$manifest" >/dev/null

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$lpk" "$work" <<'PY'
import sys
import tarfile
from pathlib import Path

with tarfile.open(sys.argv[1]) as outer:
    names = {m.name for m in outer if m.isfile()}
    for required in ("manifest.yml", "package.yml", "icon.png", "content.tar"):
        if required not in names:
            sys.exit(f"Missing {required} in LPK: {sorted(names)}")
    with tarfile.open(fileobj=outer.extractfile("content.tar")) as payload:
        member = payload.getmember("netmap")
        if not member.isfile():
            sys.exit("Expected regular netmap binary in content.tar")
        data = payload.extractfile(member).read()
        if not data.startswith(b"\x7fELF\x02\x01"):
            sys.exit("netmap is not a 64-bit little-endian ELF binary")
        out = Path(sys.argv[2], "netmap")
        out.write_bytes(data)
        out.chmod(0o755)
PY

"$(dirname "$0")/docker-pull.sh" "$platform" python:3.12-alpine
docker run --rm --platform "$platform" -v "$work:/pkg:ro" python:3.12-alpine python3 - <<'PY'
import socket
import struct
import subprocess
import threading
import time

server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.bind(("127.0.0.1", 0))
server.listen(1)
echo_port = server.getsockname()[1]

def serve():
    conn, _ = server.accept()
    with conn:
        data = conn.recv(64)
        conn.sendall(data)

thread = threading.Thread(target=serve, daemon=True)
thread.start()

proc = subprocess.Popen(["/pkg/netmap", "-target=127.0.0.1", "-port=10033", "-udp-port=10034"])
try:
    deadline = time.time() + 10
    while True:
        try:
            client = socket.create_connection(("127.0.0.1", 10033), timeout=1)
            break
        except OSError:
            if time.time() > deadline:
                raise
            time.sleep(0.1)
    with client:
        payload = b"lazycat-netmap-ok"
        client.sendall(struct.pack("<H", echo_port) + payload)
        client.shutdown(socket.SHUT_WR)
        reply = client.recv(64)
        assert reply == payload, f"unexpected reply: {reply!r}"
finally:
    proc.terminate()
    proc.wait(timeout=5)
    server.close()
PY

echo "$app $version on $platform passed netmap binary and TCP forwarding checks"
