"""The part of the Linux machine that Moz sees: commands on one port, Soloist on another, and
its sound on a third."""
import base64
import io
import os
import signal
import socketserver
import subprocess
import sys
import tarfile
import threading
import time

player, commands, sound_port, state = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
started = time.time()
MOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mock.py")
sys.path.insert(0, os.path.dirname(MOCK))
import sound  # noqa: E402

soloist = None


def path(name):
    return os.path.join(state, name)


def run():
    """Soloist runs once it is installed and has a key."""
    global soloist
    if not soloist and os.path.exists(path("soloist")) and os.path.exists(path("key")):
        soloist = subprocess.Popen([sys.executable, MOCK, str(player)])


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        lines = iter([line.decode().rstrip("\n") for line in iter(self.rfile.readline, b"\n") if line])
        if time.time() - started < 2:
            return self.wfile.write(b"failed it is still starting\n")
        for line in lines:
            command, _, value = line.partition(" ")
            with open(path("log.commands"), "a") as log:
                log.write(line[:40] + "\n")
            if command == "update":
                open(path("soloist"), "w").close()
                self.wfile.write(b"soloist 2.1.1\n")
            elif command == "key":
                if value == "wrong":
                    return self.wfile.write(b"failed Soloist did not accept the API key\n")
                open(path("key"), "w").close()
            elif command == "import":
                text = "".join(iter(lambda: next(lines), "."))
                names = tarfile.open(fileobj=io.BytesIO(base64.b64decode(text))).getnames()
                if not any(name.endswith("credentials/api_key") for name in names):
                    return self.wfile.write(b"failed this data is damaged\n")
                open(path("key"), "w").close()
            elif command == "status":
                for name, line in (("soloist", "installed"), ("key", "key")):
                    if os.path.exists(path(name)):
                        self.wfile.write(line.encode() + b"\n")
                self.wfile.write(b"online\n" + (b"running\n" if soloist else b""))
        run()
        self.wfile.write(b"ok\n")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def stop(*_):
    if soloist:
        soloist.kill()
    os._exit(0)


signal.signal(signal.SIGTERM, stop)
run()
threading.Thread(target=sound.Server(("127.0.0.1", sound_port), sound.Handler).serve_forever, daemon=True).start()
Server(("127.0.0.1", commands), Handler).serve_forever()
