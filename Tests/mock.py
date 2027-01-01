#!/usr/bin/env python3
"""Stands in for the Web API of Spotify, its sign-in, and Soloist, for the tests.

usage: mock.py [PORT]

Everything runs on one port, as requests to upgrade to a WebSocket go to "Soloist".
All music here is made up.
"""
import base64
import colorsys
import hashlib
import json
import math
import struct
import sys
import threading
import time
import zlib
from socketserver import TCPServer
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 9191
BASE = "http://127.0.0.1:%d" % PORT
LOCK = threading.RLock()


def identifier(kind, number):
    return (kind + "0" * 22)[:22 - 6] + "%06d" % number


def png(seed, size):
    """A cover: a gradient with a circle."""
    hue = (seed * 0.61803) % 1
    top = colorsys.hsv_to_rgb(hue, 0.65, 0.85)
    bottom = colorsys.hsv_to_rgb((hue + 0.12) % 1, 0.8, 0.35)
    rows = bytearray()
    cx, cy, r = size * (0.3 + seed % 5 * 0.1), size * 0.45, size * 0.28
    for y in range(size):
        rows.append(0)
        t = y / size
        base = [a + (b - a) * t for a, b in zip(top, bottom)]
        plain = bytes(int(c * 255) for c in base)
        light = bytes(int((c * 0.6 + 0.4) * 255) for c in base)
        half = r * r - (y - cy) ** 2
        half = int(math.sqrt(half)) if half > 0 else 0
        left, right = max(0, int(cx) - half), min(size, int(cx) + half)
        rows += plain * left + light * (right - left) + plain * (size - right)

    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 1)) + chunk(b"IEND", b""))


def images(seed):
    return [{"url": "%s/image/%d/%d" % (BASE, seed, size), "width": size, "height": size} for size in (640, 300, 64)]


def item(kind, number, name, **more):
    more.update({"id": identifier(kind, number), "uri": "spotify:%s:%s" % (kind, identifier(kind, number)),
                 "name": name, "type": kind})
    return more


def reference(some, *keys):
    return {key: some[key] for key in ("id", "uri", "name", "type") + keys if key in some}


ARTISTS = [item("artist", i, name, images=images(100 + i)) for i, name in enumerate([
    "Vienna Lamplight Ensemble", "Magdalena Orsini", "The Salzburg Clockmakers", "Constanze & the Quills",
    "Night Queen Radio", "Amadeo Fields", "Köchel Catalogue", "The Magic Flutes"])]
ALBUM_NAMES = ["A Little Night Music", "Letters from Prague", "Clockwork Minuets", "Powdered Wigs", "Queen of the Night",
               "Paper Theatre", "K. 525", "Serenades for Rooftops", "The Birdcatcher", "Winter in Linz", "Così Fan Techno",
               "Requiem for a Harpsichord"]
WORDS = ["Allegro", "Romance", "Menuetto", "Rondo", "Overture", "Larghetto", "Fantasia", "Serenade", "Andante", "Finale"]
PLACES = ["in the Rain", "for Nannerl", "at the Opera", "after Midnight", "", "on the Danube", "for Eleven Winds", "",
          "with Birds", "by Candlelight"]
ALBUMS, TRACKS = [], {}
for number, title in enumerate(ALBUM_NAMES):
    artist = ARTISTS[number % len(ARTISTS)]
    album = item("album", number, title, images=images(number), artists=[reference(artist)], album_type="album" if number % 4 else "single",
                 release_date="%d-0%d-14" % (1998 + number * 2, number % 9 + 1), total_tracks=10, label="Getreidegasse Records")
    ALBUMS.append(album)
    album["tracks"] = []
    for i in range(10):
        n = number * 10 + i
        track = item("track", n, (WORDS[(i + number) % 10] + " " + PLACES[(i * 3 + number) % 10]).strip(), artists=[reference(artist)],
                     # The first ones are short, so that tests can wait for the end.
                     duration_ms=14000 if number == 0 and i < 2 else 121000 + (n * 7919) % 260000, track_number=i + 1,
                     disc_number=1, explicit=n % 17 == 3, is_playable=n != 5)
        album["tracks"].append(track)
        TRACKS[track["uri"]] = dict(track, album=reference(album, "images", "artists", "album_type", "release_date"))
SHOW = item("show", 0, "Notes on Notes", images=images(200), publisher="Papageno Audio",
            description="Two composers and a birdcatcher talk about what makes a melody stick.")
EPISODES = [item("episode", i, "Episode %d: %s" % (12 - i, WORDS[i]), images=images(200), duration_ms=2400000 + i * 60000,
                 release_date="2026-0%d-03" % (9 - i), description="") for i in range(8)]
ME = {"id": "mozart", "display_name": "Wolfgang"}


def make_playlist(number, name, uris, owner=ME, description=""):
    return item("playlist", number, name, images=images(300 + number) if number else [], owner=dict(owner, type="user"), description=description,
                snapshot_id="s1", collaborative=False, uris=uris)


ALL = list(TRACKS)
PLAYLISTS = [
    make_playlist(0, "Evening Practice", ALL[2:40:3], description="Slow ones first &amp; no trumpets"),
    make_playlist(1, "Carriage Rides", ALL[10:70:5]),
    make_playlist(2, "Discover Vienna", ALL[::9], {"id": "spotify", "display_name": "Spotify"}, "New music from the old town"),
    make_playlist(3, "Letters to Constanze", ALL[60:90:4]),
]
SAVED = {"track": ALL[:1] + ALL[4:118:2], "album": [a["uri"] for a in ALBUMS[:9]], "artist": [a["uri"] for a in ARTISTS],
         "show": [SHOW["uri"]]}
ALL_ITEMS = dict(TRACKS)
ALL_ITEMS.update({some["uri"]: some for some in ALBUMS + ARTISTS + [SHOW] + EPISODES})
LOG = []


def public(playlist):
    result = {key: value for key, value in playlist.items() if key != "uris"}
    result["items"] = {"total": len(playlist["uris"])}
    return result


class Soloist:
    """Plays in real time, but silently."""

    def __init__(self, send):
        self.send_text = send
        self.uri, self.status, self.at, self.since = None, "idle", 0, time.time()
        self.queue = []
        self.is_open = True
        self.send({"type": "auth_state", "logged_in": True, "is_active": False, "device_name": "Moz"})
        self.send({"type": "options_changed", "options": {"shuffle": True, "repeat": "off"}})
        threading.Thread(target=self.watch, daemon=True).start()

    def send(self, message):
        self.send_text(json.dumps(message))

    def position(self):
        now = time.time()
        moved = (now - self.since) * 1000 if self.status == "playing" else 0
        # The clock of Soloist can be off.
        return {"position_ms": int(self.at + moved), "timestamp_ms": int(now * 1000) + 86400000, "speed": 1.0 if self.status == "playing" else 0.0}

    def entity(self):
        some = ALL_ITEMS[self.uri]

        def simple(it):
            return {"uri": it["uri"], "decorations": {"identity": {"name": it["name"]}, "visual_identity": {
                "cover": [{"url": i["url"], "size": s} for i, s in zip(it.get("images", []), ("large", "default", "small"))]}}}
        result = simple(some)
        result["entity_type"] = some["type"]
        result["decorations"]["playback"] = {"duration_ms": some["duration_ms"]}
        result["decorations"]["creators"] = [{"entity": simple(a)} for a in some.get("artists", [])]
        if "album" in some:
            result["decorations"]["parent"] = {"entity": simple(some["album"])}
        return result

    def report(self):
        message = {"type": "playback_state", "status": self.status, "is_active": self.uri is not None, "options": {"shuffle": False, "repeat": "off"}}
        if self.uri:
            message.update(item=self.entity(), position=self.position())
        self.send(message)

    def start(self, uri):
        self.uri, self.status, self.at, self.since = uri, "playing", 0, time.time()
        self.report()

    def move(self, status, at=None):
        self.at = self.position()["position_ms"] if at is None else at
        self.since, self.status = time.time(), status

    def watch(self):
        while self.is_open:
            time.sleep(0.05)
            with LOCK:
                if self.uri and self.status == "playing" and self.position()["position_ms"] >= ALL_ITEMS[self.uri]["duration_ms"]:
                    if self.queue:
                        self.start(self.queue.pop(0))
                    else:
                        self.move("paused", ALL_ITEMS[self.uri]["duration_ms"])
                        self.send({"type": "playback_changed", "status": "paused"})

    def handle(self, message):
        command = message.get("command")
        LOG.append(command + (" " + message["uri"] if "uri" in message else ""))
        if command == "get_state":
            self.report()
            return
        uri = message.get("uri")
        if uri is not None and (uri not in ALL_ITEMS or uri == ALL[5]):
            self.send({"type": "error", "message": "not available"})
            return
        self.send({"type": "command_result", "command": command})
        if command == "play" and uri:
            # Loading takes a moment.
            threading.Timer(0.3, self.late, [uri]).start()
        elif command == "play" or command == "pause":
            self.move("playing" if command == "play" else "paused")
            self.send({"type": "playback_changed", "status": self.status})
            self.send({"type": "position_sync", "position": self.position()})
        elif command == "seek":
            self.move(self.status, message["position_ms"])
            self.send({"type": "position_sync", "position": self.position()})
        elif command == "add_to_queue":
            self.queue.append(uri)
        elif command == "skip_next" and self.queue:
            self.start(self.queue.pop(0))

    def late(self, uri):
        with LOCK:
            if self.is_open:
                self.start(uri)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, body, status=200, kind="application/json", headers=()):
        data = body if isinstance(body, bytes) else b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def fail(self, status, message):
        self.answer({"error": {"status": status, "message": message}}, status)

    def page(self, items, wrap=None):
        offset, limit = int(self.query.get("offset", 0)), int(self.query.get("limit", 20))
        query = dict(self.query, offset=offset + limit)
        some = items[offset:offset + limit]
        return {"items": [{"added_at": "2026-0%d-11T10:00:00Z" % (i % 9 + 1), wrap: it} for i, it in enumerate(some)] if wrap else some,
                "total": len(items), "offset": offset, "limit": limit,
                "next": "%s%s?%s" % (BASE, self.path_only, urlencode(query)) if offset + limit < len(items) else None}

    def handle_one(self):
        parts = urlsplit(self.path)
        self.path_only = parts.path
        self.query = {key: value[-1] for key, value in parse_qs(parts.query, keep_blank_values=True).items()}
        length = int(self.headers.get("Content-Length") or 0)
        self.body = self.rfile.read(length)
        if self.headers.get("Upgrade", "").lower() == "websocket":
            self.websocket()
            return
        with LOCK:
            self.route(self.command, parts.path)

    do_GET = do_POST = do_PUT = do_DELETE = handle_one

    def route(self, method, path):
        names = path.strip("/").split("/")
        if names[0] == "image":
            self.answer(png(int(names[1]), min(int(names[2]), 640)), kind="image/png")
        elif names[0] == "log":
            self.answer(LOG)
        elif path == "/authorize":
            Handler.challenge = self.query["code_challenge"]
            self.answer(None, 302, headers=[("Location", self.query["redirect_uri"] + "?" + urlencode({"code": "c0de", "state": self.query["state"]}))])
        elif path == "/api/token":
            form = {key: value[0] for key, value in parse_qs(self.body.decode()).items()}
            if form["grant_type"] == "authorization_code":
                challenge = base64.urlsafe_b64encode(hashlib.sha256(form["code_verifier"].encode()).digest()).decode().rstrip("=")
                if form["code"] != "c0de" or challenge != Handler.challenge:
                    self.answer({"error": "invalid_grant", "error_description": "Invalid code"}, 400)
                    return
            elif form.get("refresh_token") != "refresh":
                self.answer({"error": "invalid_grant", "error_description": "Refresh token revoked"}, 400)
                return
            self.answer({"access_token": "token", "refresh_token": "refresh", "expires_in": 3600, "token_type": "Bearer"})
        elif names[0] != "v1":
            self.fail(404, "Not found")
        elif self.headers.get("Authorization") != "Bearer token":
            self.fail(401, "Invalid access token")
        else:
            LOG.append("%s %s" % (method, self.path))
            self.api(method, names[1:])

    def api(self, method, names):
        path = "/".join(names)
        body = json.loads(self.body) if self.body else {}
        playlist = next((p for p in PLAYLISTS if len(names) > 1 and p["id"] == names[1]), None) if names[0] == "playlists" else None
        if path == "me":
            self.answer(ME)
        elif path == "me/library":
            for uri in self.query["uris"].split(","):
                saved = SAVED[uri.split(":")[1]]
                if uri in saved:
                    saved.remove(uri)
                if method == "PUT":
                    saved.insert(0, uri)
            self.answer(None)
        elif path in ("me/tracks", "me/albums", "me/shows"):
            kind = names[1][:-1]
            self.answer(self.page([ALL_ITEMS[uri] for uri in SAVED[kind]], kind))
        elif path == "me/following":
            self.answer({"artists": self.page([ALL_ITEMS[uri] for uri in SAVED["artist"]])})
        elif path == "me/playlists" and method == "POST":
            PLAYLISTS.insert(0, make_playlist(100 + len(PLAYLISTS), body["name"], []))
            self.answer(public(PLAYLISTS[0]), 201)
        elif path == "me/playlists":
            self.answer(self.page([public(p) for p in PLAYLISTS]))
        elif path == "me/player/recently-played":
            self.answer({"items": [{"played_at": "2026-12-01T10:00:00Z", "track": TRACKS[uri]} for uri in ALL[3:60:4] + ALL[3:10:4]]})
        elif path == "me/top/tracks":
            self.answer(self.page([TRACKS[uri] for uri in ALL[1::6]]))
        elif path == "search":
            if int(self.query["limit"]) > 10:
                self.fail(400, "Invalid limit")
                return
            kind = self.query["type"]
            pool = {"track": list(TRACKS.values()), "album": ALBUMS, "artist": ARTISTS, "playlist": [public(p) for p in PLAYLISTS],
                    "show": [SHOW], "episode": EPISODES}[kind]
            word = self.query["q"].lower()
            found = [it for it in pool if word in json.dumps([it["name"], it.get("artists")], ensure_ascii=False).lower()] or pool
            if word == "nothing":
                found = []
            if word.startswith('artist:"') and kind == "track":
                # Like the real one, with songs of others and the same ones again.
                own = [it for it in pool if word[8:-1] in json.dumps(it["artists"], ensure_ascii=False).lower()]
                found = own[:5] + [it for it in pool if it not in own][:5] + own
            self.answer({kind + "s": self.page(found)})
        elif playlist and len(names) == 2:
            if method == "PUT":
                playlist["name"] = body["name"]
            self.answer(public(playlist))
        elif playlist and names[2] == "items":
            if method == "GET":
                self.answer(self.page([TRACKS[uri] for uri in playlist["uris"]], "item"))
                return
            if playlist["owner"]["id"] != ME["id"]:
                self.fail(403, "You do not own this")
                return
            if method == "POST":
                playlist["uris"] += body["uris"]
            else:
                gone = {it["uri"] for it in body["items"]}
                playlist["uris"] = [uri for uri in playlist["uris"] if uri not in gone]
            playlist["snapshot_id"] = "s%d" % (int(playlist["snapshot_id"][1:]) + 1)
            self.answer({"snapshot_id": playlist["snapshot_id"]})
        else:
            some = next((it for it in ALL_ITEMS.values() if len(names) > 1 and it["id"] == names[1] and it["type"] + "s" == names[0]), None)
            if not some:
                self.fail(404, "Not found")
            elif len(names) == 2:
                self.answer({key: value for key, value in some.items() if key != "tracks"})
            elif names[2] == "tracks":
                self.answer(self.page(some["tracks"]))
            elif names[2] == "episodes":
                self.answer(self.page(EPISODES))
            elif names[2] == "albums":
                if int(self.query["limit"]) > 10:
                    self.fail(400, "Invalid limit")
                    return
                groups = self.query["include_groups"].split(",")
                self.answer(self.page([dict(a, album_group=a["album_type"]) for a in ALBUMS
                                       if a["artists"][0]["id"] == some["id"] and a["album_type"] in groups]))
            else:
                self.fail(404, "Not found")

    def websocket(self):
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        self.end_headers()
        self.close_connection = True

        def send(text, opcode=0x81):
            data = text.encode()
            # In two parts, as a client must handle these, too.
            half = len(data) // 2 if len(data) > 1000 else len(data)
            for i, part in enumerate([data[:half], data[half:]] if half < len(data) else [data]):
                first = opcode if half == len(data) else (0x01 if i == 0 else 0x80)
                size = bytes([len(part)]) if len(part) < 126 else b"\x7e" + struct.pack(">H", len(part))
                try:
                    self.wfile.write(bytes([first]) + size + part)
                    self.wfile.flush()
                except OSError:
                    return
        with LOCK:
            soloist = Soloist(send)
        try:
            while True:
                head = self.rfile.read(2)
                if len(head) < 2:
                    break
                size = head[1] & 127
                if size == 126:
                    size = struct.unpack(">H", self.rfile.read(2))[0]
                mask = self.rfile.read(4)
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size)))
                if head[0] & 15 == 8:
                    break
                if head[0] & 15 == 1:
                    with LOCK:
                        soloist.handle(json.loads(data))
        except OSError:
            pass
        soloist.is_open = False


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # The one of HTTPServer looks up our name, which takes half a minute on some Macs.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address

    def handle_error(self, request, address):
        # Cancelled requests break off, which is fine.
        if not isinstance(sys.exc_info()[1], ConnectionError):
            super().handle_error(request, address)


Server(("127.0.0.1", PORT), Handler).serve_forever()
