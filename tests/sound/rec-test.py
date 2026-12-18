#!/usr/bin/env python3
# Recording end to end, per card: a microphone with a different tone
# in each channel, recorded by REC, the WAVs analyzed here. Also the
# REC overwrite question and VOLUME.
#   two   HDA and AC97 in one machine
#   usb   a USB microphone (usbmic.py), also pulled out (metal)
# The microphone is a private PipeWire: the desktop sound stays as it
# is. About 3 minutes a card: not in run-all.py. Needs KVM, numpy,
# mtools, and PipeWire with WirePlumber.
#   python3 tests/sound/rec-test.py [hda|ac97|two|usb ...]
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/sound/rec-test.py
# Results: build/rec-test[-EDITION]/RESULTS.md.
import os
import re
import shutil
import subprocess
import sys
import time
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import common as h  # noqa: E402
import usbmic  # noqa: E402

try:
    import numpy as np
except ImportError:
    raise SystemExit("numpy is needed")

h.only("bios-x86", "metal-x86_64", "metal-arm64")
CARDS = {"bios-x86": ("hda", "ac97", "two"), "metal-x86_64": ("hda", "ac97", "two", "usb"),
         "metal-arm64": ("hda", "usb")}[h.NAME]
OUT = h.suite_dir("rec-test")
DISK = os.path.join(OUT, "test.img")
PIPE = os.path.join(OUT, "pipe")
LETTER = h.TEST_LETTER
D = f"/{LETTER}:"
LIMIT = 120  # seconds for a script

TONES = (1000, 1500)  # Hz: left, right
LEVEL = 0.25

# file: seconds, rate, channels
FILES = {
    "plain": (5, 48000, 2), "cd": (4, 44100, 2), "voice": (4, 16000, 1), "phone": (4, 8000, 1),
    "high": (3, 96000, 2), "quiet": (3, 48000, 2), "answer": (3, 48000, 2), "minix": (4, 48000, 2),
    "both1": (5, 48000, 2), "both2": (5, 22050, 1),
    "duplex": (5, 48000, 2), "usb48": (5, 48000, 2), "usb44": (5, 44100, 2), "usb16": (4, 16000, 1), "usbagain": (4, 48000, 2),
}


def rec(name, path=None):
    secs, rate, channels = FILES[name]
    return f"REC {path or f'{D}/{name}.wav'} {secs} {rate}" + (" mono" if channels == 1 else "")


SCRIPTS = {
    "main": [
        *[rec(n) for n in ("plain", "cd", "voice", "phone", "high")],
        rec("minix", "/C:/TEMP/minix.wav"), f"cp /C:/TEMP/minix.wav {D}/minix.wav", "rm /C:/TEMP/minix.wav",
        rec("both1") + " &", rec("both2"), "wait",
        "PLAY C:/DATA/SOUNDS/stereo.wav 40 &", rec("duplex"), "wait",
        f"REC {D}/bad.wav 1 100", 'echo "@@BAD $?"',
        f"cp {D}/high.wav {D}/answer.wav", f"cp {D}/high.wav {D}/quiet.wav",
        "VOLUME 82", "VOLUME -r 30", "VOLUME", "VOLUME -R", rec("quiet").replace("REC", "REC -y"), "VOLUME 80", "VOLUME -R 60",
        "VOLUME 101", 'echo "@@OVER $?"', "VOLUME -R 101", 'echo "@@OVER $?"',
    ],
    "two": ["REC", "VOLUME -R 50", f"REC {D}/first.wav 5 line &", f"REC {D}/second.wav 5 line2", "wait",
            f"REC {D}/mic.wav 3 headset &", "sleep 1", f"REC {D}/busy.wav 1 line", 'echo "@@BUSY $?"', "wait",
            f"REC {D}/third.wav 1 line3", 'echo "@@THIRD $?"'],
    "usb": ["REC", rec("usb48") + " usb", rec("usb44") + " usb", rec("usb16"), f"REC {D}/other.wav 3 line"],
    "again": [rec("usbagain")],
    "line": [f"REC {D}/line.wav 4"],
    "builtin": [f"REC {D}/none.wav 1", 'echo "@@NONE $?"', f"ls {D}/none.wav"],
    "cfgline": [f"cp {D}/LINE.CFG /C:/CONF/SYSTEM.CFG"],
    "cfgnone": [f"cp {D}/NONE.CFG /C:/CONF/SYSTEM.CFG"],
}


# THE TEST DISK

def system_cfg(**settings):
    lines = open(os.path.join(h.ROOT, "conf", "SYSTEM.CFG"), encoding="utf-8").read().splitlines()
    lines = [x for x in lines if x.split("=")[0] not in settings]
    at = lines.index("[Sound]") + 1
    lines[at:at] = [f"{k}={v}" for k, v in settings.items()]
    return "\r\n".join(lines) + "\r\n"


def make_disk():
    h.mkfs(DISK, "16", 48 * 1024, "REC")
    files = {f"{n}.sh": "\n".join([*lines, f'echo "@@DONE {n}"']) + "\n" for n, lines in SCRIPTS.items()}
    files["LINE.CFG"] = system_cfg(SNDINPUT="line", RECVOLUME="100")
    files["NONE.CFG"] = system_cfg(SNDINPUT="builtin")
    for name, text in files.items():
        path = os.path.join(OUT, name)
        with open(path, "w", newline="") as f:
            f.write(text)
        h.run("mcopy", "-o", "-i", DISK, path, f"::/{name}")


# THE MICROPHONE: the tones into a virtual source in a private
# PipeWire, which QEMU takes as the default one

class Microphone:
    def __init__(self):
        shutil.rmtree(PIPE, ignore_errors=True)
        os.makedirs(PIPE, mode=0o700)
        drop = ("DBUS_SESSION_BUS_ADDRESS", "PIPEWIRE_REMOTE", "PULSE_SERVER")
        self.env = {k: v for k, v in os.environ.items() if k not in drop}
        for k in ("XDG_RUNTIME_DIR", "PIPEWIRE_RUNTIME_DIR", "XDG_STATE_HOME", "XDG_CONFIG_HOME"):
            self.env[k] = PIPE
        self.procs = []
        self.log = open(os.path.join(OUT, "pipewire.txt"), "w")
        self.start("pipewire")
        self.wait(lambda: os.path.exists(os.path.join(PIPE, "pipewire-0")), "PipeWire")
        self.start("wireplumber", "-p", "policy")
        self.node("mic", "Audio/Source/Virtual")
        self.node("speaker", "Audio/Sink")
        self.start("pw-play", "-P", "{ node.name = tone }", self.tone())
        self.wait(lambda: self.link("tone", "FL", "mic") and self.link("tone", "FR", "mic"), "the tone")

    def start(self, *cmd):
        self.procs.append(subprocess.Popen(cmd, env=self.env, stdout=self.log, stderr=self.log))

    def run(self, *cmd):
        return subprocess.run(cmd, env=self.env, stdout=self.log, stderr=self.log).returncode == 0

    def node(self, name, kind):
        props = (f"{{ factory.name=support.null-audio-sink node.name={name} media.class={kind} "
                 "object.linger=true audio.rate=48000 audio.position=[FL FR] }")
        self.wait(lambda: self.run("pw-cli", "create-node", "adapter", props), name)

    def link(self, a, ch, b):
        ends = (f"{a}:output_{ch}", f"{b}:input_{ch}")
        links = subprocess.run(["pw-link", "-l"], env=self.env, capture_output=True, text=True).stdout
        return re.search(re.escape(ends[0]) + r"\s*\n\s*\|-> " + re.escape(ends[1]), links) or self.run("pw-link", *ends)

    def wait(self, done, what):
        for _ in range(50):
            if done():
                return
            time.sleep(0.2)
        self.close()
        raise SystemExit(f"{what} doesn't start: see {self.log.name}")

    def tone(self):
        path = os.path.join(OUT, "tone.wav")
        t = np.arange(48000) / 48000  # whole periods: repeated without a step
        x = np.stack([np.sin(2 * np.pi * f * t) for f in TONES], axis=1) * LEVEL * 32767
        with wave.open(path, "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(2)
            w.setframerate(48000)
            second = np.round(x).astype("<i2").tobytes()
            for _ in range(20 * 60):
                w.writeframesraw(second)
        return path

    def close(self):
        for p in reversed(self.procs):
            p.terminate()
        for p in self.procs:
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
        self.log.close()


# ONE CARD: a boot, the scripts typed, the serial console text

def usb_socket():
    return os.path.join(OUT, "usbmic.sock")


def machine(card, sock, serial):
    # A backend each: cards sharing one share its level too
    audio = []
    for i, c in enumerate(("hda", "ac97") if card == "two" else (card,)):
        if c == "usb":
            audio += usbmic.args(usb_socket())
            c = "hda"
        audio += ["-audiodev", f"pipewire,id=snd{i}", *(a.replace("=snd", f"=snd{i}") for a in h.card_args(c)[2:])]
    args = h.machine_args(sock, DISK, OUT, audio=audio)
    if h.EDITION == "bios":
        # Accelerated, the Pentium 4 of run-bios-x86.sh:
        i = args.index("-cpu")
        args[i + 1] = "pentium3,+sse2,vendor=GenuineIntel,family=15,model=2,stepping=9,xlevel=0x80000004"
        args[i:i] = ["-accel", h.accel("x86"), "-smp", "4"]
    return args + ["-serial", f"file:{serial}"]


def read_log(path):
    if not os.path.exists(path):
        return ""
    raw = open(path, "rb").read().decode("utf-8", "replace")
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", raw).replace("\r", "")


def typed(mon, line):
    for ch in line:
        mon.cmd("sendkey " + h.key_name(ch))
        time.sleep(0.05)
    mon.cmd("sendkey ret")


def until(serial, mark, proc, seconds):
    deadline = time.time() + seconds
    while time.time() < deadline and proc.poll() is None:
        if mark in read_log(serial):
            return True
        time.sleep(0.5)
    return False


def usb_session(script, mon, serial, proc):
    # Plugged in, recorded, pulled out while recording, and again
    stick = usbmic.UsbMic(usb_socket(), TONES, LEVEL)
    until(serial, "microphone found", proc, 20)
    script("usb")
    print(f"      volume set: {stick.volume}", flush=True)
    USB["volume"] = stick.volume
    typed(mon, f"REC {D}/pulled.wav 0 48000 usb")
    until(serial, "pulled.wav: ", proc, 20)
    time.sleep(3)
    stick.close()
    until(serial, "pulled out", proc, 10)
    time.sleep(2)
    stick = usbmic.UsbMic(usb_socket(), TONES, LEVEL)
    time.sleep(3)
    script("again")
    stick.close()


def overwrite(mon, serial, proc):
    # Y taken back, then N: the file stays. Y: it is replaced.
    typed(mon, f"REC {D}/stopped.wav 1")
    until(serial, "stopped.wav? ", proc, 20)
    mon.cmd("sendkey y")
    time.sleep(1)
    mon.cmd("sendkey backspace")
    typed(mon, "n")
    time.sleep(3)
    typed(mon, rec("answer"))
    until(serial, "answer.wav? ", proc, 20)
    typed(mon, "y")
    until(serial, "answer.wav: ", proc, 20)
    time.sleep(5)


USB = {}


def boot(card, mic):
    serial = os.path.join(OUT, f"{card}.txt")
    sock = os.path.join(OUT, "mon.sock")
    for path in (serial, sock, usb_socket()):
        if os.path.exists(path):
            os.remove(path)
    proc = subprocess.Popen(machine(card, sock, serial), cwd=h.ROOT, env=mic.env, stdout=subprocess.DEVNULL,
                            stderr=mic.log)
    try:
        mon = h.Monitor(sock)

        def script(name):
            typed(mon, f"ash {D}/{name}.sh")
            return until(serial, f"@@DONE {name}", proc, LIMIT)

        time.sleep(h.BOOT_WAIT)
        if card == "usb":
            usb_session(script, mon, serial, proc)
            return read_log(serial)
        if not script("two" if card == "two" else "main") or card == "two":
            return read_log(serial)
        typed(mon, f"REC {D}/stopped.wav")
        until(serial, "stopped.wav: ", proc, 20)
        time.sleep(3)
        mon.cmd("sendkey ctrl-c")
        time.sleep(2)
        overwrite(mon, serial, proc)
        for cfg, name in (("cfgline", "line"), ("cfgnone", "builtin")):
            if not script(cfg):
                break
            mon.cmd("system_reset")
            time.sleep(h.BOOT_WAIT)
            if not script(name):
                break
        typed(mon, "SHUTDOWN")
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            mon.cmd("quit")
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    return read_log(serial)


# THE RECORDINGS

def load(card, name):
    # The rate and samples, or why not:
    path = os.path.join(OUT, f"{card}-{name}.wav")
    if os.path.exists(path):
        os.remove(path)
    if subprocess.run(["mcopy", "-n", "-i", DISK, f"::/{name}.wav", path], stdout=subprocess.DEVNULL,
                      stderr=subprocess.DEVNULL).returncode:
        return None, "no file"
    try:
        w = wave.open(path)
        data = w.readframes(w.getnframes())
    except (wave.Error, EOFError) as e:
        return None, f"not a WAV file: {e}"
    if len(data) != w.getnframes() * w.getnchannels() * 2 or os.path.getsize(path) != 44 + len(data):
        return None, "the header doesn't match the data"
    x = np.frombuffer(data, dtype="<i2").astype(np.float64).reshape(-1, w.getnchannels())
    return (w.getframerate(), x), ""


def level(x, rate, f):
    # The tone amplitude, 0-1:
    win = np.hanning(len(x))
    t = np.arange(len(x)) / rate
    return 2 * abs(np.sum(x * win * np.exp(-2j * np.pi * f * t))) / np.sum(win) / 32768


def steps(x, rate, f):
    # Times where the tone phase steps: samples lost or doubled
    block = rate // 50  # whole periods
    n = len(x) // block
    t = np.arange(n * block) / rate
    z = (x[:n * block] * np.exp(-2j * np.pi * f * t)).reshape(n, block).mean(axis=1)
    jump = np.abs(np.angle(z[1:] * np.conj(z[:-1])))
    return [round((i + 1) / 50, 2) for i in np.nonzero(jump > 0.15)[0]]


def check(card, name, want_level=None):
    # The length, each tone in its channel at one level, no steps:
    # (passed, detail, level)
    got, why = load(card, name)
    if got is None:
        return False, why, 0
    rate, x = got
    secs, want_rate, channels = FILES.get(name, (None, 48000, 2))
    if rate != want_rate or x.shape[1] != channels:
        return False, f"{rate} Hz, {x.shape[1]} channels", 0
    length = len(x) / rate
    ok = length == secs if secs else length > 2
    x = x[int(rate * 0.5):]  # the start of the streams left out
    if channels == 1:
        own = [level(x[:, 0], rate, f) * 2 for f in TONES]
        cross = 0.0
        where = []
    else:
        own = [level(x[:, i], rate, TONES[i]) for i in (0, 1)]
        cross = max(level(x[:, i], rate, TONES[1 - i]) for i in (0, 1))
        where = steps(x[:, 0], rate, TONES[0])
    ok = ok and min(own) > 0.01 and abs(own[0] - own[1]) < 0.03 * max(own) and cross < 0.01 * max(own) and not where
    if want_level:
        ok = ok and abs(own[0] - want_level) < 0.05 * want_level
    detail = f"{length:.2f} s, levels {own[0]:.3f} and {own[1]:.3f}, other channel {cross:.4f}"
    if where:
        detail += f", steps at {', '.join(map(str, where[:6]))} s ({len(where)})"
    return ok, detail, own[0]


def check_two(log):
    # AC97 (a microphone and line in) and HDA (line in); their levels
    # at 50 differ a little
    out = []

    def result(name, passed, expect, detail=""):
        out.append((f"two: {name}", bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  two: {name}" + (f" ({detail})" if detail else ""), flush=True)

    ids = re.findall(r"^  (\w+) +\S.*, (?:HD Audio|AC'97)", log, re.M)
    result("the list", sorted(ids) == ["headset", "line", "line2"], "headset, line, and line2", ", ".join(ids))
    result("VOLUME -R 50", "Recording volume 50%" in log, "the volume set")
    levels = []
    for name in ("first", "second"):
        ok, detail, at = check("two", name)
        levels.append(at)
        result(f"both cards at once: {name}", ok, "each tone in its channel, no steps", detail)
    result("two cards, not one twice", min(levels) > 0 and abs(levels[0] - levels[1]) > 0.02 * max(levels),
           "two levels", f"{levels[0]:.3f} and {levels[1]:.3f}")
    ok, detail, _ = check("two", "mic")
    result("the microphone", ok, "each tone in its channel, no steps", detail)
    result("another input of a busy card", "is busy" in log and "@@BUSY 1" in log, "refused, exit code 1")
    result("an input that isn't there", "no such input" in log and "@@THIRD 1" in log, "refused, exit code 1")
    return out


def check_usb(log):
    out = []

    def result(name, passed, expect, detail=""):
        out.append((f"usb: {name}", bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  usb: {name}" + (f" ({detail})" if detail else ""), flush=True)

    result("found when plugged in", "USB: microphone found (Test microphone)" in log, "a message with its name")
    result("listed", re.search(r"^  usb +USB microphone, Test microphone", log, re.M), "usb, its name")
    for name, title in (("usb48", "48000 Hz, stereo"), ("usb44", "44100 Hz, stereo"), ("usb16", "16000 Hz, mono, by auto"),
                        ("usbagain", "plugged in again")):
        ok, detail, _ = check("usb", name, LEVEL)
        result(title, ok, "the length asked for, each tone in its channel at its level, no steps", detail)
    ok, detail, _ = check("usb", "other")
    result("the HDA line input beside it", ok, "recorded", detail)
    result("its volume", USB.get("volume") == 4 * 256, "4 dB of -20 to 20 at 60", str(USB.get("volume")))
    ok, detail, _ = check("usb", "pulled", LEVEL)
    result("pulled out while recording", ok and "the microphone was pulled out" in log and "microphone removed" in log,
           "REC ends and says why, the file complete", detail)
    return out


def check_card(card, log):
    if card == "two":
        return check_two(log)
    if card == "usb":
        return check_usb(log)
    out = []

    def result(name, passed, expect, detail=""):
        out.append((f"{card}: {name}", bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {card}: {name}" + (f" ({detail})" if detail else ""), flush=True)

    expect = "the length asked for, each tone in its channel, no steps"
    ok, detail, base = check(card, "plain")
    result("48000 Hz, stereo", ok, expect, detail)
    for name, title in (("cd", "44100 Hz, stereo"), ("voice", "16000 Hz, mono"), ("phone", "8000 Hz, mono"),
                        ("high", "96000 Hz, stereo"), ("minix", "a file on Minix"),
                        ("both1", "two at once: 48000 Hz"), ("both2", "two at once: 22050 Hz, mono"),
                        ("duplex", "while PLAY plays"), ("stopped", "ended by Ctrl+C")):
        ok, detail, _ = check(card, name, base)
        result(title, ok, expect + ", the level of the first", detail)
    result("a wrong rate", "@@BAD 1" in log and "the rate is" in log, "refused, exit code 1")
    ok, detail, _ = check(card, "stopped", base)
    result("overwrite, Y taken back, N", ok and "stopped.wav? " in log, "asked, the old file kept", detail)
    ok, detail, _ = check(card, "answer", base)
    result("overwrite, Y", ok and "answer.wav? " in log, "asked, the file replaced", detail)
    said = re.findall(r"^(Volume|Recording volume) (\d+)%", log, re.M)
    want = [("Volume", "82"), ("Recording volume", "30")] * 2 + [("Volume", "80"), ("Recording volume", "60")]
    result("VOLUME and VOLUME -R", said == want, "each set and shown, without changing the other",
           ", ".join(" ".join(x) for x in said))
    result("VOLUME 101", log.count("@@OVER 1") == 2, "refused, exit code 1, also with -R")
    ok, detail, quiet = check(card, "quiet")
    result("recorded at 30, with -y", ok and 0 < quiet < 0.7 * base and "quiet.wav? " not in log,
           "quieter than at 60, the old file replaced without asking", detail)
    ok, detail, loud = check(card, "line")
    result("SNDINPUT=line, RECVOLUME=100", ok and loud > 1.5 * base, "recorded, louder than at 60", detail)
    result("no microphone", "@@NONE 1" in log and "no microphone" in log and load(card, "none")[0] is None,
           "refused, exit code 1, no file made")
    return out


def main():
    cards = sys.argv[1:] or list(CARDS)
    for card in cards:
        if card not in CARDS:
            raise SystemExit(f"{card}: not on {h.NAME} (have {', '.join(CARDS)})")
    if h.accel("arm64" if h.ARCH == "arm64" else "x86") == "tcg":
        raise SystemExit("needs KVM: emulated, the sound breaks up")
    for tool in ("pipewire", "wireplumber", "pw-cli", "pw-link", "pw-play"):
        if not shutil.which(tool):
            raise SystemExit(f"{tool} is needed")
    h.require_system()
    os.makedirs(OUT, exist_ok=True)
    results = []
    mic = Microphone()
    try:
        for card in cards:
            make_disk()
            results += check_card(card, boot(card, mic))
    finally:
        mic.close()
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"Recording ({h.NAME})", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
