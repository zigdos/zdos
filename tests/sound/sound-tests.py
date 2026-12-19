#!/usr/bin/env python3
# Sound end to end, per card: QEMU records what the card plays (its
# wav backend), compared with what each program plays alone.
#   demo     DEMO api sound: exit code 0
#   wav, midi, mp3   PLAY a WAV, PLAY a MIDI, FFPLAY an MP3, each
#            alone: sound recorded
#   all      the three at once: their sum, nothing lost
#   mixoff   MIXER=false: FFPLAY as alone, both PLAYs refused
# headset: a USB one (usbmic.py), plugged in and pulled out while PLAY
# plays on HDA, then played and recorded at once.
# About 5 minutes a card: not in run-all.py. Needs KVM (emulated,
# the sound breaks up), numpy and mtools.
#   python3 tests/sound/sound-tests.py [hda|ac97|sb16|usb|headset ...]
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/sound/sound-tests.py
# Results: build/sound-tests[-EDITION]/RESULTS.md.
import os
import re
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
CARDS = {"bios-x86": ("hda", "ac97", "sb16"), "metal-x86_64": ("hda", "ac97", "usb", "headset"),
         "metal-arm64": ("hda", "usb", "headset")}[h.NAME]
OUT = h.suite_dir("sound-tests")
DISK = os.path.join(OUT, "test.img")
LETTER = h.TEST_LETTER
BOOT_LIMIT = 180  # seconds for the script of a case

S = "C:/DATA/SOUNDS/"
WAV = f"PLAY {S}stereo.wav 40"
MIDI = f"PLAY {S}midi.mid 40"
MP3 = f"FFPLAY -nodisp -autoexit -loglevel quiet -nostats -volume 40 {S}load.mp3"
# FFPLAY first (with MIXER=false the first program keeps the card):
ALL = [MP3 + " &", "sleep 3", MIDI + " &", "sleep 1", WAV, "wait"]
CASES = {
    "demo": ["DEMO api sound", 'echo "@@RC $?"'],
    "wav": [WAV], "midi": [MIDI], "mp3": [MP3], "all": ALL, "mixoff": ALL,
}

# The headset: a tone at 44100 Hz, the headset has 48000 only
TONE, TONE_S = 500, 12
TONES = (1000, 1500)  # into its microphone
PACE = 1.002  # its clock: faster than the PC's
HEADSET = {"move": [f"PLAY /{LETTER}:/tone.wav 50"],
           "both": [f"PLAY /{LETTER}:/tone.wav 50 &", "sleep 1", f"REC /{LETTER}:/talk.wav 4 48000 usb", "wait"]}

# What passes:
GAIN = (0.97, 1.03)
RESIDUAL_DB = -30
LENGTH_S = 0.005  # MIXER=false against the MP3 alone


# THE TEST DISK: a FAT volume with a script per case and
# SYSTEM.CFG with MIXER=false

def mixer_off_cfg():
    lines = open(os.path.join(h.ROOT, "conf", "SYSTEM.CFG"), encoding="utf-8").read().splitlines()
    lines = [l for l in lines if not l.startswith("MIXER=")]
    lines.insert(lines.index("[Sound]") + 1, "MIXER=false")
    return "\r\n".join(lines) + "\r\n"


def make_disk():
    os.makedirs(OUT, exist_ok=True)
    h.mkfs(DISK, "16", 16 * 1024, "SOUND")
    files = {f"{case}.sh": ['echo "@@BEGIN"', *lines, 'echo "@@DONE"', "SHUTDOWN"] for case, lines in CASES.items()}
    files |= {f"{case}.sh": [*lines, f'echo "@@DONE {case}"'] for case, lines in HEADSET.items()}
    files["cfg.sh"] = [f"cp /{LETTER}:/SYSTEM.CFG /C:/CONF/SYSTEM.CFG", 'echo "@@CFG"']
    for name, lines in files.items():
        path = os.path.join(OUT, name)
        with open(path, "w", newline="\n") as f:
            f.write("\n".join(lines) + "\n")
    with open(os.path.join(OUT, "SYSTEM.CFG"), "w", newline="") as f:
        f.write(mixer_off_cfg())
    t = np.arange(44100 * TONE_S) / 44100
    x = np.round(np.sin(2 * np.pi * TONE * t) * 16000).astype("<i2")
    with wave.open(os.path.join(OUT, "tone.wav"), "wb") as w:
        w.setparams((2, 2, 44100, 0, "NONE", ""))
        w.writeframes(np.repeat(x, 2).tobytes())
    for name in [*files, "SYSTEM.CFG", "tone.wav"]:
        h.run("mcopy", "-o", "-i", DISK, os.path.join(OUT, name), f"::/{name}")


# ONE CASE: a boot, its script typed, the serial console text

def usb_socket():
    return os.path.join(OUT, "usb.sock")


def machine(card, wav, sock, serial):
    audio = [*h.card_args("hda", wav), *usbmic.args(usb_socket())] if card == "headset" else h.card_args(card, wav)
    args = h.machine_args(sock, DISK, OUT, audio=audio)
    args[args.index("-m") + 1] = "1G"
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
    return mark in read_log(serial)


def boot(card, case):
    # The serial text; the recording in card-case.wav:
    wav = os.path.join(OUT, f"{card}-{case}.wav")
    serial = os.path.join(OUT, f"{card}-{case}.txt")
    sock = os.path.join(OUT, "mon.sock")
    for path in (wav, serial, sock):
        if os.path.exists(path):
            os.remove(path)
    proc = subprocess.Popen(machine(card, wav, sock, serial), cwd=h.ROOT, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)
    try:
        mon = h.Monitor(sock)
        time.sleep(h.BOOT_WAIT)
        if case == "mixoff":
            typed(mon, f"ash /{LETTER}:/cfg.sh")
            if not until(serial, "@@CFG", proc, 60):
                return read_log(serial)
            mon.cmd("system_reset")
            time.sleep(h.BOOT_WAIT)
        typed(mon, f"ash /{LETTER}:/{case}.sh")
        if until(serial, "@@DONE", proc, BOOT_LIMIT):
            proc.wait(timeout=60)  # SHUTDOWN: QEMU ends, the WAV complete
        else:
            mon.cmd("quit")
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    return read_log(serial)


def boot_headset():
    # What HDA and the headset played (the headset per case), the log
    wav, serial, sock = (os.path.join(OUT, n) for n in ("headset.wav", "headset.txt", "mon.sock"))
    for path in (wav, serial, sock, usb_socket()):
        if os.path.exists(path):
            os.remove(path)
    proc = subprocess.Popen(machine("headset", wav, sock, serial), cwd=h.ROOT, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)
    heard, pace = {}, 0
    try:
        mon = h.Monitor(sock)
        time.sleep(h.BOOT_WAIT)
        typed(mon, f"ash /{LETTER}:/move.sh")
        time.sleep(3)
        stick = usbmic.UsbMic(usb_socket(), TONES, 0.25, headset=True)
        time.sleep(4)
        stick.close()
        heard["move"] = stick.heard
        until(serial, "@@DONE move", proc, 30)
        stick = usbmic.UsbMic(usb_socket(), TONES, 0.25, headset=True, pace=PACE)
        until(serial, "output found", proc, 10)
        time.sleep(2)
        typed(mon, f"ash /{LETTER}:/both.sh")
        time.sleep(3)
        marks = []
        for _ in range(2):
            marks.append((time.monotonic(), len(stick.heard) / 4))
            time.sleep(6)
        pace = (marks[1][1] - marks[0][1]) / (marks[1][0] - marks[0][0]) / 48000
        until(serial, "@@DONE both", proc, 40)
        time.sleep(1)
        heard["both"] = stick.heard
        typed(mon, "SHUTDOWN")
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            mon.cmd("quit")
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    return load(wav), {k: trimmed(v) for k, v in heard.items()}, pace, read_log(serial)


# THE RECORDINGS

def trimmed(data):
    # 16-bit stereo as mono, from the first sound to the last
    x = np.frombuffer(bytes(data), dtype="<i2", count=len(data) // 4 * 2).reshape(-1, 2).mean(axis=1)
    nz = np.nonzero(x)[0]
    return x[nz[0]:nz[-1] + 1] if len(nz) else None


def breaks(x, rate, hz):
    # Windows of 20 ms (the ends left out) that aren't one sine
    n = rate // 50
    t = np.arange(n) / rate
    a = np.stack([np.sin(2 * np.pi * hz * t), np.cos(2 * np.pi * hz * t)], axis=1)
    out = []
    for i in range(n, len(x) - 2 * n, n):
        fit, *_ = np.linalg.lstsq(a, x[i:i + n], rcond=None)
        if np.std(x[i:i + n] - a @ fit) > 0.02 * np.std(x[n:-n]):
            out.append(round(i / rate, 2))
    return out

def load(path):
    # Mono, from the first sound to the last; None without any:
    if not os.path.exists(path) or os.path.getsize(path) <= 44:
        return None
    w = wave.open(path)
    x = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float64)
    x = x.reshape(-1, w.getnchannels()).mean(axis=1)
    nz = np.nonzero(x)[0]
    return x[nz[0]:nz[-1] + 1] if len(nz) else None


def xcorr(a, b):
    n = 1 << (len(a) + len(b) - 1).bit_length()
    return np.fft.irfft(np.fft.rfft(a, n) * np.conj(np.fft.rfft(b, n)), n)


def fit(mix, alone):
    # Each recording placed in mix where it correlates most, a gain
    # each (least squares): offsets, gains, residual in dB, placed
    placed, offsets = [], []
    for s in alone:
        off = int(np.argmax(xcorr(mix, s)[:len(mix)]))
        full = np.zeros(len(mix))
        end = min(len(mix), off + len(s))
        full[off:end] = s[:end - off]
        placed.append(full)
        offsets.append(off)
    a = np.vstack(placed).T
    gains, *_ = np.linalg.lstsq(a, mix, rcond=None)
    model = a @ gains
    res = 10 * np.log10(np.sum((mix - model) ** 2) / max(np.sum(model ** 2), 1))
    return offsets, gains, res, placed


def moved(mix, placed, gains, k, rate):
    # Windows of 250 ms where recording k sits elsewhere (by up to
    # 10 ms) in the mix less the others: audio lost or doubled
    rest = mix - sum(g * p for g, p in zip(gains, placed)) + gains[k] * placed[k]
    win, span = rate // 4, rate // 100
    nz = np.nonzero(placed[k])[0]
    out = []
    for i in range(max(int(nz[0]), span), int(nz[-1]) - win - span, win):
        ref = gains[k] * placed[k][i:i + win]
        if np.sum(ref ** 2) < win * 200 ** 2:
            continue  # too quiet to place
        lag = int(np.argmax(np.correlate(rest[i - span:i + win + span], ref, mode="valid"))) - span
        if lag:
            out.append(f"{i / rate:.2f} s: {lag:+d}")
    return out


def gains_ok(gains):
    return all(GAIN[0] <= g <= GAIN[1] for g in gains)


def check_card(card, logs):
    # The results of a card, from its logs and recordings
    out = []

    def result(name, passed, expect, detail=""):
        out.append((f"{card}: {name}", bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {card}: {name}" + (f" ({detail})" if detail else ""), flush=True)

    log = logs["demo"]
    result("DEMO api sound", "@@RC 0" in log and "All tests passed" in log, "exit code 0, all tests passed",
           " | ".join(log.strip().splitlines()[-3:]))
    rate = 48000
    rec = {case: load(os.path.join(OUT, f"{card}-{case}.wav")) for case in ("wav", "midi", "mp3", "all", "mixoff")}
    for case in ("wav", "midi", "mp3"):
        result(f"{case} alone", rec[case] is not None, "sound recorded",
               "" if rec[case] is not None else "silence: " + " | ".join(logs[case].strip().splitlines()[-2:]))
    if any(rec[c] is None for c in ("wav", "midi", "mp3", "all")):
        result("the three mixed", False, "sound recorded", "a recording is silent")
    else:
        offsets, gains, res, placed = fit(rec["all"], [rec["mp3"], rec["midi"], rec["wav"]])
        detail = ", ".join(f"{n} gain {g:.3f}" for n, g in zip(("mp3", "midi", "wav"), gains)) + f"; residual {res:.1f} dB"
        result("the three mixed", gains_ok(gains) and res <= RESIDUAL_DB,
               f"gains {GAIN[0]}-{GAIN[1]}, residual under {RESIDUAL_DB} dB", detail)
        # Not the WAV (pure tones, the same every few ms):
        for k, n in ((0, "mp3"), (1, "midi")):
            m = moved(rec["all"], placed, gains, k, rate)
            result(f"{n} in the mix: nothing lost", not m, "no window moved", ", ".join(m[:5]))
    denied = logs["mixoff"].count("Access denied")
    result("MIXER=false: the PLAYs refused", denied >= 2, "Access denied twice", f"{denied} times")
    if rec["mixoff"] is None or rec["mp3"] is None:
        result("MIXER=false: FFPLAY as alone", False, "sound recorded", "silence")
    else:
        _, gains, res, _ = fit(rec["mixoff"], [rec["mp3"]])
        diff = abs(len(rec["mixoff"]) - len(rec["mp3"])) / rate
        result("MIXER=false: FFPLAY as alone", gains_ok(gains) and res <= RESIDUAL_DB and diff <= LENGTH_S,
               f"same length (within {LENGTH_S * 1000:.0f} ms), gain 1, residual under {RESIDUAL_DB} dB",
               f"{len(rec['mixoff']) / rate:.3f} s against {len(rec['mp3']) / rate:.3f} s, gain {gains[0]:.3f}, "
               f"residual {res:.1f} dB")
    return out


def check_headset():
    hda, heard, pace, log = boot_headset()
    out = []

    def result(name, passed, expect, detail=""):
        out.append((f"headset: {name}", bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  headset: {name}" + (f" ({detail})" if detail else ""), flush=True)

    result("found", "USB: sound output found (Test headset)" in log, "a message with its name")
    move, both = heard.get("move"), heard.get("both")
    if hda is None or move is None or both is None:
        result("plays", False, "sound on HDA, then on the headset", "silence")
        return out
    b = breaks(move, 48000, TONE)
    result("plugged in while playing", len(move) > 2 * 48000 and not b, "the tone goes on there, no breaks",
           f"{len(move) / 48000:.2f} s, breaks at {b[:5]}")
    # HDA played before it and after it, with one break between:
    b = breaks(hda, 48000, TONE)
    total = (len(hda) + len(move)) / 48000
    result("pulled out while playing", len(b) <= 2 and TONE_S - 1 < total < TONE_S + 0.2,
           "HDA goes on, under a second lost", f"{total:.2f} of {TONE_S} s, breaks at {b[:5]}")
    b = breaks(both, 48000, TONE)
    result("plays while it records", abs(len(both) / 48000 - TONE_S) < 0.05 and not b, "the whole tone, no breaks",
           f"{len(both) / 48000:.2f} s, breaks at {b[:5]}")
    result("its own clock", abs(pace - PACE) < 0.0008, f"samples at {PACE} times 48000 Hz", f"{pace:.4f}")
    path = os.path.join(OUT, "talk.wav")
    if os.path.exists(path):
        os.remove(path)
    subprocess.run(["mcopy", "-n", "-i", DISK, "::/talk.wav", path], stderr=subprocess.DEVNULL)
    talk = wave.open(path) if os.path.exists(path) else None
    x = np.frombuffer(talk.readframes(4 * 48000), dtype="<i2").reshape(-1, 2)[4800:] if talk else np.zeros((0, 2))
    b = [breaks(x[:, i].astype(np.float64), 48000, TONES[i]) for i in (0, 1)] if len(x) else []
    result("records while it plays", len(x) == 4 * 48000 - 4800 and not any(b), "4 s, each tone in its channel",
           f"{len(x) / 48000:.1f} s, breaks at {b}")
    return out


def main():
    cards = sys.argv[1:] or list(CARDS)
    for card in cards:
        if card not in CARDS:
            raise SystemExit(f"{card}: not on {h.NAME} (have {', '.join(CARDS)})")
    if h.accel("arm64" if h.ARCH == "arm64" else "x86") == "tcg":
        raise SystemExit("needs KVM or HVF: emulated, the sound breaks up")
    h.require_system()
    make_disk()
    results = []
    for card in cards:
        if card == "headset":
            print("headset", flush=True)
            results += check_headset()
            continue
        logs = {}
        for case in CASES:
            print(f"{card}: {case}", flush=True)
            logs[case] = boot(card, case)
        results += check_card(card, logs)
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"Sound ({h.NAME})", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
