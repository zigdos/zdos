# A USB microphone for QEMU (its usb-redir device), in Python: Audio
# Class 1, full speed, 16-bit stereo at 48000, 44100, or 16000 Hz, a
# different tone in each channel, a mute, and a volume. As a headset it
# plays too: heard has the samples, at the pace its own clock asks for.
# Plugged in by connecting to the socket, pulled out by closing it.
#   args(path): for the QEMU command line
import math
import socket
import struct
import threading
import time

HELLO, CONNECT, RESET, INTERFACES, ENDPOINTS = 0, 1, 3, 4, 5
SET_CONFIG, GET_CONFIG, CONFIG_STATUS, SET_ALT, GET_ALT, ALT_STATUS = 6, 7, 8, 9, 10, 11
START_ISO, STOP_ISO, ISO_STATUS, CONTROL, ISO = 12, 13, 14, 100, 102
CAPS = 1 << 1 | 1 << 4 | 1 << 5 | 1 << 6  # device versions, packet sizes, 64-bit IDs, bulk lengths
STALL = 4

RATES = (44100, 48000, 16000)
PACKET = 200
VOLUME_MIN, VOLUME_MAX = -20 * 256, 20 * 256  # 1/256 dB
MIC, OUT, PACE = 0x81, 0x02, 0x83  # endpoints
PACE_MS = 8
NAMES = ("ZDOS tests", "Test microphone", "Test headset")


def args(path):
    return ["-chardev", f"socket,id=usbmic,path={path},server=on,wait=off", "-device", "usb-redir,chardev=usbmic"]


def descriptors(headset):
    def d(*b):
        return bytes([len(b) + 1, *b])

    units = (d(0x24, 2, 1, 0x01, 0x02, 0, 2, 3, 0, 0, 0)  # 1: a microphone
             + d(0x24, 6, 2, 1, 1, 0x03, 0, 0, 0)  # 2: mute and volume of 1
             + d(0x24, 3, 3, 0x01, 0x01, 0, 2, 0))  # 3: 2 to USB
    if headset:
        units += (d(0x24, 2, 4, 0x01, 0x01, 0, 2, 3, 0, 0, 0)  # 4: from USB
                  + d(0x24, 6, 5, 4, 1, 0x03, 0, 0, 0)  # 5: mute and volume of 4
                  + d(0x24, 3, 6, 0x02, 0x03, 0, 5, 0))  # 6: 5 to headphones
    total = 9 + len(units)
    streams = (2, 1, 2) if headset else (1, 1)
    total += len(streams) - 2
    control = d(4, 0, 0, 0, 1, 1, 0, 0) + d(0x24, 1, 0x00, 0x01, total & 0xFF, total >> 8, *streams) + units
    rates = b"".join(r.to_bytes(3, "little") for r in RATES)
    stream = (d(4, 1, 0, 0, 1, 2, 0, 0) + d(4, 1, 1, 1, 1, 2, 0, 0) + d(0x24, 1, 3, 1, 0x01, 0x00)
              + d(0x24, 2, 1, 2, 2, 16, len(RATES), *rates)
              + d(5, MIC, 0x05, PACKET, 0, 1, 0, 0) + d(0x25, 1, 1, 0, 0, 0))
    if headset:
        stream += (d(4, 2, 0, 0, 1, 2, 0, 0) + d(4, 2, 1, 2, 1, 2, 0, 0) + d(0x24, 1, 4, 1, 0x01, 0x00)
                   + d(0x24, 2, 1, 2, 2, 16, 1, *(48000).to_bytes(3, "little"))
                   + d(5, OUT, 0x05, PACKET, 0, 1, 0, PACE) + d(0x25, 1, 1, 0, 0, 0)
                   + d(5, PACE, 0x01, 3, 0, 1, 3, 0))
    body = control + stream
    config = d(2, (9 + len(body)) & 0xFF, (9 + len(body)) >> 8, 3 if headset else 2, 1, 0, 0x80, 50) + body
    device = d(1, 0x10, 0x01, 0, 0, 0, 8, 0x34, 0x12, 0x01, 0x5D, 0, 1, 1, 3 if headset else 2, 0, 1)
    return device, config


class UsbMic:
    def __init__(self, path, tones, level, headset=False, pace=1.0):
        self.tones, self.level = tones, level
        self.rate = RATES[0]
        self.volume = None  # as the guest set it
        self.headset, self.pace = headset, pace
        self.heard = bytearray()  # 48000 Hz
        self.alts = {1: 0, 2: 0}
        self.streaming = set()  # endpoints
        self.closed = False
        self.lock = threading.Lock()
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(path)
        self.send(HELLO, b"zdos rec-test".ljust(64, b"\0") + struct.pack("<I", CAPS))
        self.describe()
        self.send(CONNECT, struct.pack("<BBBBHHH", 1, 0, 0, 0, 0x1234, 0x5D01, 0x0100))
        threading.Thread(target=self.serve, daemon=True).start()
        threading.Thread(target=self.play, daemon=True).start()

    def close(self):
        self.closed = True
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.sock.close()

    def send(self, kind, body, ident=0):
        with self.lock:
            try:
                # The first message has a 32-bit ID still
                head = struct.pack("<III" if kind == HELLO else "<IIQ", kind, len(body), ident)
                self.sock.sendall(head + body)
            except OSError:
                self.closed = True

    def describe(self):
        def table(values):
            return bytes(values) + bytes(32 - len(values))

        n = 3 if self.headset else 2
        self.send(INTERFACES, struct.pack("<I", n) + table(range(n)) + table([1] * n) + table([1, 2, 2][:n]) + table([]))
        kinds, intervals, owners, sizes = [255] * 32, [0] * 32, [0] * 32, [0] * 32
        kinds[0] = kinds[16] = 0
        sizes[0] = sizes[16] = 8
        for endpoint, owner, interval, size in ((MIC, 1, 1, PACKET), (OUT, 2, 1, PACKET), (PACE, 2, PACE_MS, 3)):
            if self.alts[owner]:
                k = (endpoint & 15) + (endpoint >> 7) * 16
                kinds[k], intervals[k], owners[k], sizes[k] = 1, interval, owner, size
        self.send(ENDPOINTS, bytes(kinds + intervals + owners) + struct.pack("<32H", *sizes))

    # REQUESTS

    def receive(self, n):
        data = b""
        while len(data) < n:
            part = self.sock.recv(n - len(data))
            if not part:
                raise OSError
            data += part
        return data

    def serve(self):
        try:
            _, length, _ = struct.unpack("<III", self.receive(12))  # QEMU's hello
            self.receive(length)
            while True:
                kind, length, ident = struct.unpack("<IIQ", self.receive(16))
                self.answer(kind, self.receive(length), ident)
        except (OSError, ValueError):
            self.closed = True

    def answer(self, kind, body, ident):
        if kind == RESET:
            self.alts, self.streaming = {1: 0, 2: 0}, set()
        elif kind in (SET_CONFIG, GET_CONFIG):
            self.send(CONFIG_STATUS, bytes([0, 1]), ident)
        elif kind == SET_ALT:
            if body[0] in self.alts:
                self.alts[body[0]] = body[1]
                self.describe()
            self.send(ALT_STATUS, bytes([0, body[0], body[1]]), ident)
        elif kind == GET_ALT:
            self.send(ALT_STATUS, bytes([0, body[0], self.alts.get(body[0], 0)]), ident)
        elif kind in (START_ISO, STOP_ISO):
            (self.streaming.add if kind == START_ISO else self.streaming.discard)(body[0])
            self.send(ISO_STATUS, bytes([0, body[0]]), ident)
        elif kind == ISO and body[0] == OUT:
            self.heard += body[4:]
        elif kind == CONTROL:
            endpoint, request, kind_of, _, value, index, length = struct.unpack("<BBBBHHH", body[:10])
            data = self.control(kind_of, request, value, index, body[10:])
            into = kind_of & 0x80
            reply = (data or b"")[:length] if into else b""
            size = len(reply) if into else length
            self.send(CONTROL, struct.pack("<BBBBHHH", endpoint, request, kind_of, STALL if data is None else 0, value,
                                           index, size) + reply, ident)

    def control(self, kind, request, value, index, data):
        # What it reads (b"" for a write), None: refused
        if kind == 0x80 and request == 6:
            device, config = descriptors(self.headset)
            if value >> 8 == 1:
                return device
            if value >> 8 == 2:
                return config
            if value >> 8 == 3:
                n = value & 0xFF
                text = b"\x09\x04" if n == 0 else NAMES[n - 1].encode("utf-16-le")
                return bytes([len(text) + 2, 3]) + text
            return None
        if kind == 0x22 and request == 1 and value == 0x0100 and index == OUT:
            return b""
        if kind == 0x22 and request == 1 and value == 0x0100 and index == MIC:
            self.rate = int.from_bytes(data[:3], "little")
            return b""
        if index in (0x0200, 0x0500) and value >> 8 == 1 and kind == 0x21:  # mute
            return b""
        if index in (0x0200, 0x0500) and value == 0x0200:  # volume
            if kind == 0x21 and request == 1:
                if index == 0x0200:
                    self.volume = struct.unpack("<h", data[:2])[0]
                return b""
            if kind == 0xA1 and request in (0x82, 0x83):
                return struct.pack("<h", VOLUME_MIN if request == 0x82 else VOLUME_MAX)
        return None

    # The packets in, each kind at its interval while the guest streams

    def play(self):
        began, sent = {}, {}
        frame = 0
        while not self.closed:
            for endpoint, ms in ((MIC, 1), (PACE, PACE_MS)):
                if endpoint not in self.streaming:
                    began.pop(endpoint, None)
                    continue
                if endpoint not in began:
                    began[endpoint], sent[endpoint] = time.monotonic(), 0
                    if endpoint == MIC:
                        rate, frame = self.rate, 0
                due = int((time.monotonic() - began[endpoint]) * 1000 / ms)
                while sent[endpoint] < due:
                    n = sent[endpoint]
                    if endpoint == PACE:
                        data = round(48 * self.pace * (1 << 14)).to_bytes(3, "little")
                    else:
                        count = (n + 1) * rate // 1000 - n * rate // 1000
                        data = b"".join(struct.pack("<2h", *(round(math.sin(2 * math.pi * f * (frame + i) / rate)
                                                                   * self.level * 32767) for f in self.tones))
                                        for i in range(count))
                        frame += count
                    self.send(ISO, struct.pack("<BBH", endpoint, 0, len(data)) + data, n)
                    sent[endpoint] += 1
            time.sleep(0.001)
