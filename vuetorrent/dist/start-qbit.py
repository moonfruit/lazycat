#!/usr/bin/env python3
"""Prepare this instance, then replace PID 1 with the upstream download engine."""
import base64
import errno
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import socket
import tempfile

CONFIG = Path("/config/qBittorrent/qBittorrent.conf")
STATE = Path("/run/lzc-vue")
PORTS = STATE / "ports.json"
LOW, HIGH = 49152, 65535


def atomic_write(path, text):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as out:
        try:
            out.write(text)
            out.flush()
            os.fsync(out.fileno())
            os.replace(out.name, path)
        finally:
            Path(out.name).unlink(missing_ok=True)


def reserve(port, peer):
    # All instances share the Linux host network namespace. The abstract socket
    # stays open across exec and disappears on exit, including after a crash.
    lock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
    try:
        lock.bind(f"\0com.github.moonfruit.vuetorrent.port.{port}")
        endpoints = [(socket.AF_INET, "127.0.0.1", socket.SOCK_STREAM)]
        if peer:
            endpoints = [(family, address, kind)
                         for family, address in ((socket.AF_INET, "0.0.0.0"), (socket.AF_INET6, "::"))
                         for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM)]
        for family, address, kind in endpoints:
            try:
                with socket.socket(family, kind) as probe:
                    if family == socket.AF_INET6:
                        probe.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                    if kind == socket.SOCK_STREAM:
                        # Finished WebUI connections can remain in TIME_WAIT after a restart.
                        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    probe.bind((address, port))
                    if kind == socket.SOCK_STREAM:
                        probe.listen()
            except OSError as exc:
                if family != socket.AF_INET6 or exc.errno not in (
                    errno.EAFNOSUPPORT, errno.EPROTONOSUPPORT, errno.EADDRNOTAVAIL
                ):
                    raise
    except OSError as exc:
        lock.close()
        if exc.errno == errno.EADDRINUSE:
            return None
        raise
    lock.set_inheritable(True)
    return lock


def allocate(label, requested, fixed=False):
    peer = label == "bt"
    if requested is not None:
        lock = reserve(requested, peer)
        if lock is not None:
            return requested, lock
        if fixed:
            raise SystemExit(f"{label} port {requested} is already in use")
    first = secrets.randbelow(HIGH - LOW + 1)
    for offset in range(HIGH - LOW + 1):
        port = LOW + (first + offset) % (HIGH - LOW + 1)
        lock = reserve(port, peer)
        if lock is not None:
            return port, lock
    raise SystemExit(f"No free {label} port in {LOW}-{HIGH}")


def configure(text, settings):
    # Qt stores opaque values in this file. Preserve all unrelated lines, even
    # if the same key appears more than once in an old installation.
    output = []
    section = None
    written = set()
    old_web_keys = {"WebUI\\" + key for key in settings["WebUI"]}
    for line in text.splitlines():
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
            output.append(line)
            if section not in written:
                output.extend(f"{k}={v}" for k, v in settings.get(section, {}).items())
                written.add(section)
            continue
        key = line.partition("=")[0].strip()
        # Preferences aliases for enforced runtime settings can override the
        # canonical values when qBittorrent opens its profile.
        if section == "Preferences" and key in old_web_keys:
            continue
        if key not in settings.get(section, {}):
            output.append(line)
    for name, values in settings.items():
        if name not in written:
            output.extend(["", f"[{name}]"])
            output.extend(f"{k}={v}" for k, v in values.items())
    return "\n".join(output) + "\n"


def main():
    password = base64.b64decode(os.environ.pop("QBIT_PASSWORD_B64"), validate=True).decode()
    domain = os.environ["QBIT_DOMAIN"]
    manual = os.environ.get("QBIT_BT_PORT", "")
    if len(password) < 12:
        raise SystemExit("Set a WebUI password of at least 12 characters in deployment settings")
    if not re.fullmatch(r"[a-zA-Z0-9.-]+", domain):
        raise SystemExit("Invalid LazyCat application domain")
    if manual and (not re.fullmatch(r"[0-9]{1,5}", manual) or not 1024 <= int(manual) <= 65535):
        raise SystemExit("BT port must be blank or between 1024 and 65535")

    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    STATE.chmod(0o700)
    saved = json.loads(PORTS.read_text()) if PORTS.exists() else {}
    # Keep already assigned ports stable for router mappings and the frontend.
    # Clearing a previous manual override returns to the original automatic port.
    bt, bt_lock = allocate("bt", int(manual) if manual else saved.get("auto_bt"), fixed=bool(manual))
    web, web_lock = allocate("web", saved.get("web"))
    ports = {"bt": bt, "web": web, "auto_bt": saved.get("auto_bt") if manual else bt}

    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    if CONFIG.exists():
        text = CONFIG.read_text()
    else:
        # Use the document mount for the default paths on a fresh installation.
        text = Path("/defaults/qBittorrent.conf").read_text().replace("=/downloads/", "=/home/Downloads/")
    Path("/home/Downloads").mkdir(parents=True, exist_ok=True)
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha512", password.encode(), salt, 100000)
    encoded = ":".join(base64.b64encode(value).decode() for value in (salt, digest))
    settings = {
        "WebUI": {
            "Address": "127.0.0.1", "Port": web, "ServerDomains": domain,
            "Username": "admin", "Password_PBKDF2": f'"@ByteArray({encoded})"',
            "CSRFProtection": "true", "HostHeaderValidation": "true", "SecureCookie": "true",
            "ReverseProxySupportEnabled": "false", r"HTTPS\Enabled": "false", "UseUPnP": "false",
        },
        "Preferences": {r"Connection\PortRangeMin": bt},
        "BitTorrent": {r"Session\Port": bt},
    }
    # Require authentication on fresh installations. Existing owners control local access in WebUI settings.
    if not CONFIG.exists():
        settings["WebUI"]["LocalHostAuth"] = "true"
    atomic_write(CONFIG, configure(text, settings))
    atomic_write(PORTS, json.dumps(ports) + "\n")
    print(f"qBittorrent BT TCP/UDP {bt}, local WebUI 127.0.0.1:{web}", flush=True)
    # Retain both reservation descriptors for the lifetime of qBittorrent.
    assert bt_lock.get_inheritable() and web_lock.get_inheritable()
    os.execv("/app/qbittorrent-nox", ["qbittorrent-nox", f"--webui-port={web}", f"--torrenting-port={bt}"])


if __name__ == "__main__":
    main()
