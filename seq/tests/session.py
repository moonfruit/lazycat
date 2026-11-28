"""Exercise the release package against an isolated Dex and two fixture events."""
from datetime import datetime, timezone
from html.parser import HTMLParser
from http.cookiejar import CookieJar
import json
from pathlib import Path
import socket
import ssl
import sys
import time
from urllib.error import HTTPError
from urllib.parse import urlencode, urljoin, urlsplit
from urllib.request import BaseHandler, build_opener, HTTPCookieProcessor, HTTPSHandler, Request, urlopen


SEQ = "https://seq"
OWNER = "owner@example.test"


class Form(HTMLParser):
    def __init__(self):
        super().__init__()
        self.action = None
        self.fields = {}

    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if tag == "form" and self.action is None:
            self.action = values.get("action", "")
        if tag == "input" and values.get("name"):
            self.fields[values["name"]] = values.get("value", "")


class Callback(BaseHandler):
    seen = False

    def https_request(self, req):
        if req.host == "seq" and urlsplit(req.full_url).path == "/oidc/callback":
            self.seen = True
        return req


def session(email):
    # LazyCat's upstream proxy accepts the package's own self-signed Seq certificate.
    # All HTTP requests here stay within the disposable Docker network.
    callback = Callback()
    client = build_opener(callback, HTTPCookieProcessor(CookieJar()), HTTPSHandler(context=ssl._create_unverified_context()))
    response = client.open(SEQ + "/oidc/challenge", timeout=20)
    for _ in range(10):
        form = Form()
        form.feed(response.read().decode())
        if form.action is None:
            break
        dest = urljoin(response.url, form.action)
        host = urlsplit(dest).hostname
        if host == "seq" and urlsplit(dest).path == "/api/users/logout":
            break  # Seq's rejected-login page offers a logout button.
        if host == "idp.test" and "password" in form.fields:
            form.fields.update(login=email, password="password")
        elif host != "seq" or urlsplit(dest).path != "/oidc/callback":
            raise RuntimeError(f"Unexpected OIDC form on {host} {urlsplit(dest).path}")
        response = client.open(dest, data=urlencode(form.fields).encode(), timeout=20)
    assert callback.seen, "Dex did not return the signed-in identity to Seq"
    return client


def current(client):
    with client.open(SEQ + "/api/users/current", timeout=10) as response:
        return json.load(response)


def read_events(client):
    with client.open(SEQ + "/api/events?count=100&render=true", timeout=10) as response:
        return json.dumps(json.load(response))


def send_http():
    event = {"@t": datetime.now(timezone.utc).isoformat(), "@mt": "LPK fixture", "Marker": "lpk-http-fixture"}
    request = Request("http://seq:5341/ingest/clef", data=json.dumps(event).encode(),
                      headers={"Content-Type": "application/vnd.serilog.clef"})
    with urlopen(request, timeout=10) as reply:
        assert 200 <= reply.status < 300


def send_gelf():
    event = {"version": "1.1", "host": "fixture", "short_message": "lpk-gelf-fixture"}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        sender.sendto(json.dumps(event).encode(), ("gelf", 12201))


phase = sys.argv[1]
owner = session(OWNER)
user = current(owner)
assert user and OWNER in json.dumps(user), "OIDC did not establish the owner's Seq identity"
identity = Path("/state/owner-id")
if phase == "seed":
    identity.write_text(user["Id"])
elif phase == "upgrade":
    assert user["Id"] == identity.read_text(), "Seq created another account on upgrade"
if phase != "upgrade":
    send_http()
for _ in range(30):
    if phase != "upgrade":
        send_gelf()  # UDP can arrive before the GELF listener is ready.
    events = read_events(owner)
    if all(marker in events for marker in ("lpk-http-fixture", "lpk-gelf-fixture")):
        break
    time.sleep(1)
else:
    raise RuntimeError(f"HTTP/GELF fixture events not found during {phase}")
if phase == "upgrade":
    second = session("second@example.test")
    try:
        read_events(second)
    except HTTPError as error:
        assert error.code in (401, 403), error.code
    else:
        raise AssertionError("The Individual instance allowed a second identity to read events")
    print("Individual license: second OIDC identity denied access to events", flush=True)
print(f"{phase}: authenticated owner and found both events", flush=True)
