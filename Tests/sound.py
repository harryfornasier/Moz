"""Plays the part of the machine that sends the sound: see Machine/sound.pa."""
import math
import socketserver
import struct
import sys
import time

RATE = 22050


def music():
    """Two seconds: low tones on the left, high ones on the right, and both get louder."""
    data = bytearray()
    for i in range(2 * RATE):
        t, grows = i / RATE, (i % (RATE // 2)) / (RATE // 2)
        left = sum(math.sin(2 * math.pi * f * t) for f in (86, 194, 431)) * 0.1 * grows
        right = sum(math.sin(2 * math.pi * f * t) for f in (2000, 4000, 7000)) * 0.05 * grows
        data += struct.pack("<hh", int(left * 32767), int(right * 32767))
    return bytes(data)


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        data = music()
        start, sent, piece = time.time(), 0, RATE * 4 // 20
        try:
            while True:
                at = sent % len(data)
                self.request.sendall(data[at:at + piece])
                sent += piece
                time.sleep(max(0, start + sent / (RATE * 4) - time.time()))
        except OSError:
            pass


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
