"""An isolated Nextcloud Login Flow v2 and Notes HTTP fixture for the GTK test."""

import base64
import hmac
import json
import secrets
import ssl
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit


def serve(directory):
    cert = directory / "fixture.crt"
    key = directory / "fixture.key"
    subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-noenc", "-days", "1",
         "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
         "-keyout", key, "-out", cert],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    password = secrets.token_urlsafe(24)
    token = secrets.token_urlsafe(20)
    expected_auth = "Basic " + base64.b64encode(f"example:{password}".encode()).decode()
    grant = threading.Event()
    notes = {1: dict(id=1, title="Welcome fixture", content="Sample notebook\n\nSecond paragraph",
                     category="", favorite=False, readonly=False, modified=1, etag="first")}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, value, status=200):
            data = json.dumps(value).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def handle_request(self):
            path = urlsplit(self.path).path
            body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            if path == "/status.php":
                return self.reply(dict(installed=True, maintenance=False, needsDbUpgrade=False))
            if path == "/index.php/login/v2" and self.command == "POST":
                return self.reply(dict(login=base + "/flow/" + token,
                                       poll=dict(token=token, endpoint=base + "/poll")))
            if path == "/flow/" + token and self.command == "GET":
                grant.set()
                return self.reply("Test browser completed login")
            if path == "/poll" and self.command == "POST":
                if grant.is_set() and parse_qs(body.decode()).get("token") == [token]:
                    return self.reply(dict(server=base, loginName="example", appPassword=password))
                return self.reply({}, 404)
            if not hmac.compare_digest(self.headers.get("Authorization", ""), expected_auth):
                return self.reply({}, 401)
            if self.server.offline.is_set():
                self.server.restored_auth.set()
                return self.reply({}, 503)
            if path == "/ocs/v2.php/cloud/user":
                value = dict(id="example", displayname="Example", email="")
            elif path == "/ocs/v2.php/cloud/capabilities":
                value = dict(version=dict(string="31.0.0"),
                             capabilities=dict(notes=dict(version="4.12.0")))
            elif path == "/ocs/v2.php/apps/files_sharing/api/v1/shares":
                value = []
            elif path.endswith("/settings"):
                return self.reply(dict(notesPath="Notes", fileSuffix=".md"))
            elif path.endswith("/notes"):
                if self.command == "GET":
                    return self.reply(list(notes.values()))
                if self.command == "POST":
                    note_id = max(notes) + 1
                    note = dict(**json.loads(body), id=note_id, readonly=False,
                                etag="new", modified=int(time.time()))
                    notes[note_id] = note
                    return self.reply(note)
                return self.reply({}, 405)
            elif "/notes/" in path and path.rsplit("/", 1)[-1].isdigit():
                note = notes.get(int(path.rsplit("/", 1)[-1]))
                if not note:
                    return self.reply({}, 404)
                if self.command == "PUT":
                    if self.headers.get("If-Match") != '"' + note["etag"] + '"':
                        return self.reply(note, 412)
                    note.update(json.loads(body), etag=secrets.token_hex(4), modified=int(time.time()))
                return self.reply(note)
            else:
                return self.reply({}, 404)
            return self.reply(dict(ocs=dict(meta=dict(status="ok", statuscode=100),
                                            data=value)))

        do_GET = do_POST = do_PUT = handle_request

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    base = f"https://127.0.0.1:{server.server_port}"
    server.offline = threading.Event()
    server.restored_auth = threading.Event()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, base
