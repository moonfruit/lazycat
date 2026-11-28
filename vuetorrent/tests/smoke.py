"""Exercise two real qBittorrent and VueTorrent instances on one isolated 'host'."""
import json
from pathlib import Path
import secrets
import subprocess
import sys
import time
from urllib.parse import urlencode
from urllib.request import urlretrieve
import zipfile

work = Path(sys.argv[1]).resolve()
platform, version = sys.argv[2:]
project = "vue-test-" + secrets.token_hex(5)
compose_file = work / "compose.json"


def run(*args, **kwargs):
    kwargs.setdefault("check", True)
    return subprocess.run(args, **kwargs)


def compose(*args, **kwargs):
    return run("docker", "compose", "-p", project, "-f", str(compose_file), *args, **kwargs)


def inside(service, *args):
    return compose("exec", "-T", service, *args, capture_output=True, text=True).stdout.strip()


def ports(user):
    return json.loads(inside("q-" + user, "cat", "/run/lzc-vue/ports.json"))


def request(user, path, *, cookie="", form=None, host=None, origin=None):
    # Use the normal gateway listener inside this user's app container.
    js = """
    import http from 'node:http';
    const {path, options} = JSON.parse(process.argv[1]);
    const req = http.request('http://127.0.0.1:8090' + path, options, res => {
        let body = '';
        res.on('data', chunk => { if (body.length < 16384) body += chunk; });
        res.on('end', () => console.log(JSON.stringify([res.statusCode, res.headers['set-cookie']?.[0], body.slice(0,16384)])));
    });
    req.on('error', () => process.exit(1));
    req.end(options.body);
    """
    domain = host or f"{user}.example.test"
    headers = {"host": domain, "cookie": cookie}
    options = {"headers": headers}
    if origin:
        headers["origin"] = origin
    if form is not None:
        headers["content-type"] = "application/x-www-form-urlencoded"
        options.update(method="POST", body=urlencode(form))
    output = inside("app-" + user, "node", "--input-type=module", "-e", js,
                    json.dumps({"path": path, "options": options}))
    return json.loads(output)


def login(user):
    status, cookie, body = request(user, "/api/v2/auth/login", form={
        "username": "admin", "password": f"fixture-{user}-$-only"})
    assert status in (200, 204) and cookie, (user, status, body, bool(cookie))
    return cookie.split(";")[0]


def hashes(user, cookie):
    status, _, body = request(user, "/api/v2/torrents/info", cookie=cookie)
    assert status == 200
    return [item["hash"] for item in json.loads(body)]


def check():
    # Seed a legacy profile, preserving a custom setting and its download path.
    legacy = ("[Preferences]\nWebUI\\Address=*\nWebUI\\LocalHostAuth=false\n"
              "WebUI\\CSRFProtection=false\nWebUI\\HostHeaderValidation=false\n"
              "WebUI\\AuthSubnetWhitelistEnabled=true\nDownloads\\SavePath=/home/Downloads/\n"
              "[BitTorrent]\nSession\\QueueingSystemEnabled=true\n[LegalNotice]\nAccepted=true\n")
    compose("run", "--no-deps", "--rm", "-T", "--entrypoint", "sh", "q-a", "-ec",
            "mkdir -p /config/qBittorrent; cat >/config/qBittorrent/qBittorrent.conf", input=legacy.encode())
    compose("up", "-d", "--wait")
    for user in ("a", "b"):
        for _ in range(60):
            try:
                if request(user, "/backend/ping")[2] == "pong" and request(user, "/api/v2/app/version")[0] == 403:
                    break
            except (subprocess.CalledProcessError, ValueError):
                pass
            time.sleep(1)
        else:
            raise RuntimeError(f"Instance {user} did not become ready")
    a, b = ports("a"), ports("b")
    assert b["bt"] == 41020 and 49152 <= a["bt"] <= 65535
    assert len({a["bt"], a["web"], b["bt"], b["web"]}) == 4
    cookies = {}
    for user in ("a", "b"):
        assert request(user, "/")[0] == 200
        cookies[user] = login(user)
        assert request(user, "/api/v2/app/version", cookie=cookies[user])[2].lstrip("v") == ".".join(version.split(".")[:3])
        assert request(user, "/api/v2/app/version", cookie=cookies[user], host="foreign.example.test")[0] >= 400
        assert request(user, "/api/v2/app/version", cookie=cookies[user], origin="https://foreign.example.test")[0] >= 400
    assert request("b", "/api/v2/app/version", cookie=cookies["a"])[0] == 403
    infohash = "1d0f" * 10
    status, _, _ = request("a", "/api/v2/torrents/add", cookie=cookies["a"],
                           form={"urls": "magnet:?xt=urn:btih:" + infohash, "stopped": "true"})
    assert 200 <= status < 300
    for _ in range(10):
        if infohash in hashes("a", cookies["a"]):
            break
        time.sleep(0.5)
    assert hashes("a", cookies["a"]) == [infohash]
    assert hashes("b", cookies["b"]) == []
    prefs = inside("q-a", "cat", "/config/qBittorrent/qBittorrent.conf")
    assert r"Session\QueueingSystemEnabled=true" in prefs and "/home/Downloads" in prefs
    # The other network namespace can connect to both peer ports; neither
    # management listener accepts connections on the simulated LAN interface.
    probe = """
import socket,sys
for i, port in enumerate(map(int, sys.argv[1:])):
    with socket.socket() as s:
        s.settimeout(2)
        reachable = s.connect_ex(('simhost', port)) == 0
        assert reachable == (i < 2), (port, reachable)
"""
    inside("lan", "python3", "-c", probe, *map(str, [a["bt"], b["bt"], a["web"], b["web"]]))
    for user, pair in (("a", a), ("b", b)):
        status = inside("q-"+user, "cat", "/proc/net/udp", "/proc/net/udp6")
        assert any(line.split()[1].endswith(f":{pair['bt']:04X}") for line in status.splitlines() if ":" in line)
    # A conflicting manual allocation fails before qBittorrent starts.
    collision = compose("run", "--no-deps", "--rm", "-T", "-e", f"QBIT_BT_PORT={a['bt']}", "q-b",
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    assert collision.returncode != 0 and "already in use" in collision.stdout
    compose("restart", "q-a")
    for _ in range(30):
        try:
            if request("a", "/api/v2/app/version")[0] == 403:
                break
        except subprocess.CalledProcessError:
            pass
        time.sleep(1)
    else:
        raise RuntimeError("Instance a did not return after restart")
    assert ports("a") == a
    assert hashes("a", login("a")) == [infohash]


manifests = {user: json.loads((work / f"{user}.json").read_text()) for user in ("a", "b")}
first = manifests["a"]
qbit_image = first["services"]["qbit"]["image"]
vue_image = first["services"]["vue"]["image"]
tag = next(s.split("=")[1] for s in first["services"]["vue"]["environment"] if s.startswith("RELEASE_TYPE="))
package_mount = f"{work}/content:/lzcapp/pkg/content:ro"
idle = {"image": qbit_image, "platform": platform, "entrypoint": ["sleep", "infinity"]}
services = {"simhost": idle, "lan": idle}
volumes = {}
for user, manifest in manifests.items():
    app = manifest["application"]
    assert app["multi_instance"] and not app.get("public_path") and not app.get("ingress")
    assert app["routes"] == ["/=exec://8090,/lzcapp/pkg/content/entry.cjs"] and app["image"] == vue_image
    for short, name in (("q", "qbit"), ("vue", "vue")):
        spec = manifest["services"][name]
        assert spec["network_mode"] == "host"
        mounts = [package_mount]
        for bind in spec["binds"]:
            parts = bind.split(":")
            if len(parts) != 2:
                raise ValueError(f"Invalid LazyCat bind in {name}: {bind!r}; expected source:destination")
            source, dest = parts
            if dest == "/vuetorrent":
                mounts.append(f"{work}/ui:{dest}:ro")
            else:
                volume = user + "-" + source.rsplit("/", 1)[1]
                volumes[volume] = {}
                mounts.append(f"{volume}:{dest}")
        services[f"{short}-{user}"] = {
            "image": spec["image"], "platform": platform,
            "network_mode": "service:simhost", "entrypoint": [spec["entrypoint"]],
            "command": [spec["command"]],
            "environment": spec["environment"], "volumes": mounts}
    services["app-"+user] = {
        "image": app["image"], "platform": platform, "entrypoint": ["/lzcapp/pkg/content/entry.cjs"],
        "volumes": [package_mount, f"{user}-vue-network:/lzcapp/var/vue-network"]}
for service in services.values():
    service["stop_grace_period"] = "2s"
compose_file.write_text(json.dumps({"services": services, "volumes": volumes,
                                    "networks": {"default": {"internal": True}}}))
archive = work / "ui.zip"
urlretrieve(f"https://github.com/VueTorrent/VueTorrent/releases/download/{tag}/vuetorrent.zip", archive)
with zipfile.ZipFile(archive) as z:
    z.extractall(work / "ui")
for image in (qbit_image, vue_image):
    run("docker", "pull", "--platform", platform, image, stdout=subprocess.DEVNULL)
try:
    compose("up", "-d", "simhost")
    check()
    print(f"VueTorrent {version} passed on {platform}", flush=True)
finally:
    compose("down", "-v", "--remove-orphans")
