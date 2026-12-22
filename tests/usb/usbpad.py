# Virtual USB gamepad for QEMU usb-redir: a HID pad (byte axes X, Y,
# Z, RZ, a 4-bit hat, 12 buttons) or an Xbox 360 pad (XInput).
# Connecting to the socket plugs it in; closing it pulls it out.
#   args(path): QEMU command-line options
import os
import socket
import struct
import sys
import threading
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sound"))
from usbmic import ALT_STATUS, CAPS, CONFIG_STATUS, CONNECT, CONTROL, ENDPOINTS, GET_ALT, GET_CONFIG, HELLO, INTERFACES, SET_ALT, SET_CONFIG, STALL  # noqa: E402

START_INTERRUPT, STOP_INTERRUPT, INTERRUPT_STATUS, INTERRUPT = 15, 16, 17, 103
IN = 0x81
NAMES = ("ZDOS tests", "Test gamepad")
# HID report descriptor: X, Y, Z, RZ, a 4-bit hat, 12 buttons
REPORT = bytes([0x05, 1, 0x09, 5, 0xA1, 1, 0x15, 0, 0x26, 0xFF, 0, 0x75, 8, 0x95, 4, 0x09, 0x30, 0x09, 0x31, 0x09, 0x32, 0x09, 0x35,
                0x81, 2, 0x25, 7, 0x75, 4, 0x95, 1, 0x09, 0x39, 0x81, 0x42, 0x05, 9, 0x19, 1, 0x29, 12, 0x25, 1, 0x75, 1, 0x95, 12,
                0x81, 2, 0xC0])


def args(path):
    return ["-chardev", f"socket,id=usbpad,path={path},server=on,wait=off", "-device", "usb-redir,chardev=usbpad"]


class UsbPad:
    def __init__(self, path, xbox=False):
        self.xbox = xbox
        self.size = 20 if xbox else 6
        self.on = self.closed = False
        self.lock = threading.Lock()
        self.set()
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(path)
        self.send(HELLO, b"zdos pad".ljust(64, b"\0") + struct.pack("<I", CAPS))
        one = bytes([0]) + bytes(31)
        cls = (0xFF, 0x5D, 1) if xbox else (3, 0, 0)
        self.send(INTERFACES, struct.pack("<I", 1) + one + b"".join(bytes([c]) + bytes(31) for c in cls))
        # endpoints 0-15 OUT, 16-31 IN; 0 control, 3 interrupt, 255 none:
        kinds, intervals, owners, sizes = [255] * 32, [0] * 32, [0] * 32, [0] * 32
        kinds[0] = kinds[16] = 0
        sizes[0] = sizes[16] = 8
        kinds[17], intervals[17], sizes[17] = 3, 4, 32
        self.send(ENDPOINTS, bytes(kinds + intervals + owners) + struct.pack("<32H", *sizes))
        self.send(CONNECT, struct.pack("<BBBBHHH", 1, 0, 0, 0, *self.ids(), 0x0100))
        threading.Thread(target=self.serve, daemon=True).start()
        threading.Thread(target=self.play, daemon=True).start()

    def ids(self):
        return (0x045E, 0x028E) if self.xbox else (0x1234, 0x5D02)

    # Sticks -1 to 1 (down: 1), hat 0-7 (0: up, clockwise) or None, button bits
    def set(self, x=0, y=0, z=0, rz=0, hat=None, buttons=0):
        if self.xbox:
            dirs = {None: 0, 0: 1, 1: 9, 2: 8, 3: 10, 4: 2, 5: 6, 6: 4, 7: 5}[hat]
            keys = dirs | (buttons & 15) << 12
            self.report = struct.pack("<BBHBBhhhh", 0, 20, keys, 0, 0, int(x * 32767), int(-y * 32767), int(z * 32767),
                                      int(-rz * 32767)).ljust(20, b"\0")
        else:
            axes = bytes(round((v + 1) * 127.5) for v in (x, y, z, rz))
            self.report = axes + struct.pack("<H", (15 if hat is None else hat) | buttons << 4)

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
                head = struct.pack("<III" if kind == HELLO else "<IIQ", kind, len(body), ident)
                self.sock.sendall(head + body)
            except OSError:
                self.closed = True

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
            _, length, _ = struct.unpack("<III", self.receive(12))
            self.receive(length)
            while True:
                kind, length, ident = struct.unpack("<IIQ", self.receive(16))
                self.answer(kind, self.receive(length), ident)
        except (OSError, ValueError):
            self.closed = True

    def answer(self, kind, body, ident):
        if kind in (SET_CONFIG, GET_CONFIG):
            self.send(CONFIG_STATUS, bytes([0, 1]), ident)
        elif kind in (SET_ALT, GET_ALT):
            self.send(ALT_STATUS, bytes([0, body[0], 0]), ident)
        elif kind in (START_INTERRUPT, STOP_INTERRUPT):
            self.on = kind == START_INTERRUPT
            self.send(INTERRUPT_STATUS, bytes([0, body[0]]), ident)
        elif kind == CONTROL:
            endpoint, request, kind_of, _, value, index, length = struct.unpack("<BBBBHHH", body[:10])
            data = self.control(kind_of, request, value)
            into = kind_of & 0x80
            reply = (data or b"")[:length] if into else b""
            self.send(CONTROL, struct.pack("<BBBBHHH", endpoint, request, kind_of, STALL if data is None else 0, value, index,
                                           len(reply) if into else length) + reply, ident)

    def control(self, kind, request, value):
        # GET_DESCRIPTOR: 0x22 HID report, 1 device, 2 configuration, 3 string:
        if kind == 0x81 and request == 6 and value == 0x2200 and not self.xbox:
            return REPORT
        if kind == 0x21 and request == 10:  # SET_IDLE
            return b""
        if kind != 0x80 or request != 6:
            return None
        if value >> 8 == 1:
            return struct.pack("<BBHBBBBHHHBBBB", 18, 1, 0x0110, 0, 0, 0, 8, *self.ids(), 0x0100, 1, 2, 0, 1)
        if value >> 8 == 2:
            if self.xbox:
                body = bytes([9, 4, 0, 0, 1, 0xFF, 0x5D, 1, 0])
            else:
                body = bytes([9, 4, 0, 0, 1, 3, 0, 0, 0, 9, 0x21, 0x11, 1, 0, 1, 0x22, len(REPORT), 0])
            body += bytes([7, 5, IN, 3, 32, 0, 4])
            return bytes([9, 2, 9 + len(body), 0, 1, 1, 0, 0x80, 50]) + body
        if value >> 8 == 3:
            n = value & 0xFF
            text = b"\x09\x04" if n == 0 else NAMES[n - 1].encode("utf-16-le")
            return bytes([len(text) + 2, 3]) + text
        return None

    def play(self):
        n = 0
        while not self.closed:
            if self.on:
                self.send(INTERRUPT, struct.pack("<BBH", IN, 0, len(self.report)) + self.report, n)
                n += 1
            time.sleep(0.008)
