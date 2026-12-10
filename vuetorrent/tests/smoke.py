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


def request(user, path, *, cookie="", form=None, host=None, origin=None, identity=None, source="client", direct=False):
    js = """
    import http from 'node:http';
    const {path, options, port} = JSON.parse(process.argv[1]);
    const req = http.request('http://127.0.0.1:' + port + path, options, res => {
        let body = '';
        res.on('data', chunk => { if (body.length < 16384) body += chunk; });
        res.on('end', () => console.log(JSON.stringify([res.statusCode, res.headers['set-cookie']?.[0], body.slice(0,16384)])));
    });
    req.on('error', () => process.exit(1));
    req.end(options.body);
    """
    domain = host or f"{user}.example.test"
    headers = {"host": domain, "cookie": cookie}
    if not direct:
        if identity != "":
            headers["x-hc-user-id"] = user if identity is None else identity
        headers["x-hc-source"] = source
    options = {"headers": headers}
    if origin:
        headers["origin"] = origin
    if form is not None:
        headers["content-type"] = "application/x-www-form-urlencoded"
        options.update(method="POST", body=urlencode(form))
    client = ("vue-" if direct else "app-") + user
    port = ports(user)["web"] if direct else 8090
    output = inside(client, "node", "--input-type=module", "-e", js,
                    json.dumps({"path": path, "options": options, "port": port}))
    return json.loads(output)


def login(user, previous=""):
    status, cookie, body = request(user, "/api/v2/app/version", origin=f"https://{user}.example.test", cookie=previous)
    assert status == 200 and body.lstrip("v") == ".".join(version.split(".")[:3])
    assert cookie and cookie.startswith("QBT_SID_") and {"httponly", "secure", "samesite=lax"} <= {
        attr.strip().lower() for attr in cookie.split(";")[1:]}
    return cookie.split(";")[0]


def hashes(user, cookie):
    status, _, body = request(user, "/api/v2/torrents/info", cookie=cookie)
    assert status == 200
    return [item["hash"] for item in json.loads(body)]


def check():
    # Start with an existing profile whose owner chose a custom whitelist.
    legacy = ("[Meta]\nMigrationVersion=12\n"
              "[WebUI]\nAddress=*\nLocalHostAuth=true\nCSRFProtection=false\nHostHeaderValidation=false\n"
              "AuthSubnetWhitelistEnabled=true\nAuthSubnetWhitelist=198.51.100.0/24\nWebUI\\LocalHostAuth=false\n"
              "[Preferences]\nWebUI\\Address=*\nWebUI\\LocalHostAuth=true\n"
              "WebUI\\CSRFProtection=false\nWebUI\\HostHeaderValidation=false\n"
              "WebUI\\AuthSubnetWhitelistEnabled=true\nDownloads\\SavePath=/home/Downloads/\n"
              "[BitTorrent]\nSession\\QueueingSystemEnabled=true\n[LegalNotice]\nAccepted=true\n")
    compose("run", "--no-deps", "--rm", "-T", "--entrypoint", "sh", "q-a", "-ec",
            "mkdir -p /config/qBittorrent; cat >/config/qBittorrent/qBittorrent.conf", input=legacy.encode())
    compose("up", "-d", "--wait")
    for user in ("a", "b"):
        for _ in range(60):
            try:
                if request(user, "/backend/ping")[2] == "pong" and request(user, "/api/v2/app/version", direct=True)[0] == 403:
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
    app_host = "app.com.github.moonfruit.vuetorrent.lzcx"
    for user in ("a", "b"):
        assert request(user, "/")[0] == 200
        assert request(user, "/backend/ping", host=app_host, source="app:other")[2] == "pong"
        for rejected in ({"identity": ""}, {"identity": "other"}, {"source": "unknown"},
                         {"source": "app:other", "host": app_host, "identity": "other"},
                         {"source": "app:other", "host": "app.other.lzcx"}, {"host": app_host},
                         {"host": "foreign.example.test"}, {"origin": "https://foreign.example.test"}):
            status, cookie, _ = request(user, "/api/v2/app/version", **rejected)
            assert status == 403 and not cookie
        assert request(user, "/api/v2/torrents/info")[0] == 403
        assert request(user, "/api/v2/app/version", host=app_host, source="app:other")[0] == 403
        status, _, body = request(user, "/api/v2/auth/login", host=app_host, source="app:other",
                                  form={"username": "admin", "password": "invalid-fixture"})
        assert status >= 400 and body != "Ok."
        cookies[user] = login(user)
        assert request(user, "/backend/config", cookie=cookies[user])[0] == 200
        assert request(user, "/api/v2/app/version", cookie=cookies[user], host="foreign.example.test")[0] >= 400
        assert request(user, "/api/v2/app/version", cookie=cookies[user], origin="https://foreign.example.test")[0] >= 400
        status, _, prefs = request(user, "/api/v2/app/preferences", cookie=cookies[user])
        assert status == 200
        prefs = json.loads(prefs)
        assert prefs["web_ui_address"] == "127.0.0.1" and prefs["web_ui_port"] == ports(user)["web"]
        assert not prefs["bypass_local_auth"]
        assert prefs["bypass_auth_subnet_whitelist_enabled"] == (user == "a")
        if user == "a":
            assert prefs["bypass_auth_subnet_whitelist"] == "198.51.100.0/24"
        assert prefs["web_ui_csrf_protection_enabled"] and prefs["web_ui_host_header_validation_enabled"]
    assert request("b", "/api/v2/torrents/info", cookie=cookies["a"])[0] == 403
    assert request("a", "/api/v2/torrents/info", cookie=cookies["a"], identity="b")[0] == 403
    status, direct_cookie, _ = request("a", "/api/v2/auth/login", direct=True,
                                       form={"username": "admin", "password": "fixture-a-$-only"})
    assert status in (200, 204) and direct_cookie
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
    # Use the same preferences API and newline format as VueTorrent's WebUI tab.
    subnets = "192.0.2.0/24\n2001:db8:1::/64"
    custom = {"bypass_local_auth": True, "bypass_auth_subnet_whitelist_enabled": True,
              "bypass_auth_subnet_whitelist": subnets}
    status, _, _ = request("a", "/api/v2/app/setPreferences", cookie=cookies["a"], form={"json": json.dumps(custom)})
    assert status == 200
    compose("restart", "q-a")
    for _ in range(30):
        try:
            if request("a", "/api/v2/app/version", direct=True)[0] == 200:
                break
        except subprocess.CalledProcessError:
            pass
        time.sleep(1)
    else:
        raise RuntimeError("Instance a did not return after restart")
    restarted = ports("a")
    assert restarted == a, (a, restarted)
    delegated = {"source": "app:cloud.lazycat.totoro", "host": app_host}
    status, _, body = request("a", "/api/v2/auth/login", form={"username": "admin", "password": "fixture"}, **delegated)
    assert (status, body) == (200, "Ok.")
    status, _, body = request("a", "/api/v2/torrents/info", **delegated)
    assert status == 200 and [item["hash"] for item in json.loads(body)] == [infohash]
    status, _, body = request("a", "/api/v2/app/preferences", **delegated)
    prefs = json.loads(body)
    assert status == 200 and prefs["bypass_local_auth"] and prefs["bypass_auth_subnet_whitelist_enabled"]
    assert set(prefs["bypass_auth_subnet_whitelist"].splitlines()) == set(subnets.splitlines())
    assert prefs["web_ui_address"] == "127.0.0.1"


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
        "environment": [*app["environment"], "LAZYCAT_APP_ID=com.github.moonfruit.vuetorrent",
                        f"LAZYCAT_APP_DEPLOY_UID={user}", f"LAZYCAT_APP_DOMAIN={user}.example.test"],
        "volumes": [package_mount, f"{user}-vue-network:/lzcapp/var/vue-network"]}
for service in services.values():
    service["stop_grace_period"] = "2s"
compose_file.write_text(json.dumps({"services": services, "volumes": volumes,
                                    "networks": {"default": {"internal": True}}}))
archive = work / "ui.zip"
urlretrieve(f"https://github.com/VueTorrent/VueTorrent/releases/download/{tag}/vuetorrent.zip", archive)
with zipfile.ZipFile(archive) as z:
    z.extractall(work / "ui")
docker_pull = Path(__file__).resolve().parents[2] / "scripts" / "lpk" / "docker-pull.sh"
run("bash", str(docker_pull), platform, qbit_image, vue_image, stdout=subprocess.DEVNULL)
try:
    compose("up", "-d", "simhost")
    check()
    print(f"VueTorrent {version} passed on {platform}", flush=True)
finally:
    compose("down", "-v", "--remove-orphans")
