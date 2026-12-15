#!/usr/bin/env python3
# Users and groups: ADDUSER, USERMOD, DELUSER, GROUPADD, GROUPDEL,
# PASSWD, SU, SUDO, ID, WHOAMI, and LOGIN; rights on the system
# drive, a Minix volume, and a FAT volume.
#   users-tests.py           metal x86_64; any edition (tests/common.py)
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/admin/users-tests.py
# One boot, typed at the serial console (passwords too); the system
# disk is a snapshot, so each run starts with root alone.
# Results: build/users-tests-<edition>/RESULTS.md.
import os
import re
import shutil
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("metal-x86_64", "metal-arm64", "bios-x86")

OUT = h.suite_dir("users-tests")
DISK = os.path.join(OUT, "test.img")
MIB = 2048  # sectors
# The test disk: p1 FAT (ashrun.sh), p2 Minix, p3 FAT
PARTS = [("script", 2048, 64 * MIB), ("minix", 2048 + 64 * MIB, 96 * MIB),
         ("fat", 2048 + 160 * MIB, 64 * MIB)]
DISK_SECTORS = 2048 + 224 * MIB + MIB
LABELS = {"script": "ZADMSCR", "fat": "ZADMFAT"}
WAIT = 60 * h.SLOW  # seconds for one command

ANSI = re.compile(r"\x1b(\[[0-9;?]*[A-Za-z]|[()][0-9A-Za-z]|[=>])")
PROMPT = re.compile(r"\n[A-Z]:[^\n>]*>[ ]?$")


def make_disk():
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    parts = []
    for name, start, sectors in PARTS:
        part = os.path.join(OUT, name + ".part")
        if name == "minix":
            subprocess.run([h.mkmfs3(), part, str(sectors * 512)], check=True, stdout=subprocess.DEVNULL)
        else:
            h.mkfs(part, "32", sectors // 2, LABELS[name])
        parts.append((part, start, sectors, h.TYPE_LINUX if name == "minix" else h.TYPE_BASIC))
    # Any ash command with its arguments, without quoting at the prompt:
    script = os.path.join(OUT, "ashrun.sh")
    with open(script, "w", newline="\n") as f:
        f.write('#!/C:/APPS/ASH.APP\n"$@"\n')
    h.run("mcopy", "-o", "-i", parts[0][0], script, "::/ashrun.sh")
    h.gpt_from_parts(DISK, DISK_SECTORS, parts)
    for part, *_ in parts:
        os.remove(part)


class Console:
    # The serial console: lines typed, output read back
    def __init__(self, path, log):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        for _ in range(100):
            try:
                self.sock.connect(path)
                break
            except OSError:
                time.sleep(0.2)
        else:
            raise SystemExit(f"no serial console at {path}")
        self.sock.settimeout(0.2)
        self.raw = bytearray()
        self.log = open(log, "wb")

    def text(self):
        # Escapes gone; a line rewritten after CR keeps its last text:
        s = ANSI.sub("", self.raw.decode("utf-8", "replace")).replace("\x08 \x08", "")
        return "\n".join(line.rstrip("\r").rsplit("\r", 1)[-1] for line in s.split("\n"))

    def pump(self):
        try:
            data = self.sock.recv(65536)
        except socket.timeout:
            return False
        if not data:
            raise ConnectionError("serial console closed")
        self.raw += data
        self.log.write(data)
        self.log.flush()
        return True

    def send(self, line):
        for ch in line:
            self.sock.sendall(ch.encode())
            time.sleep(0.005)
        self.sock.sendall(b"\r")

    def expect(self, pattern, since, timeout=WAIT):
        # The first match in the text after since (a text length):
        deadline = time.time() + timeout
        while True:
            m = re.search(pattern, self.text()[since:], re.M)
            if m:
                return m
            if time.time() > deadline:
                return None
            self.pump()

    def wait_prompt(self, since, timeout=WAIT):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if PROMPT.search(self.text()[since:]):
                return True
            self.pump()
        return False

    def answer(self, answers, since, timeout=WAIT):
        # Each (prompt pattern, text): the text once the prompt is there:
        for pattern, reply in answers:
            m = self.expect(pattern, since, timeout)
            if not m:
                return False
            since += m.end()
            self.send(reply)
        return True

    def run(self, line, answers=(), timeout=WAIT):
        # A command line, its answers ((prompt pattern, text) each) and
        # its output; with %ERRORLEVEL% after it (None: timeout):
        since = len(self.text())
        self.send(line)
        if not self.answer(answers, since, timeout):
            return self.text()[since:], None
        if not self.wait_prompt(since, timeout):
            return self.text()[since:], None
        out = self.text()[since:]
        mark = len(self.text())
        self.send("ECHO @@RC %ERRORLEVEL%")
        m = self.expect(r"^@@RC (\d+)\s*$", mark)
        self.wait_prompt(mark)
        return out, int(m.group(1)) if m else None


class Suite:
    def __init__(self, con):
        self.con = con
        self.results = []

    def check(self, name, line, want=(), refuse=(), rc=None, answers=(), expect=""):
        # want / refuse: patterns the output has / hasn't; rc: the exit code
        out, code = self.con.run(line, answers)
        body = out.split("\n", 1)[1] if "\n" in out else ""
        problems = []
        if code is None:
            problems.append("no prompt back")
        for p in want:
            if not re.search(p, body, re.M | re.I):
                problems.append(f"no /{p}/")
        for p in refuse:
            if re.search(p, body, re.M | re.I):
                problems.append(f"has /{p}/")
        if rc is not None and code is not None and (code == 0) != (rc == 0):
            problems.append(f"exit {code}")
        tail = " | ".join(ln.strip() for ln in body.strip().splitlines()[-4:] if ln.strip())
        passed = not problems
        detail = ("; ".join(problems) + f" -- {tail}") if problems else tail
        self.results.append((name, passed, expect or f"`{line}`", detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {detail}"), flush=True)
        return body

    def enter(self, user, password=None):
        # A shell as user (SU asks root nothing, others the password):
        answers = [(r"Password: $", password)] if password is not None else []
        since = len(self.con.text())
        self.con.send(f"SU {user}")
        ok = self.con.answer(answers, since) and self.con.wait_prompt(since)
        self.results.append((f"su-{user}", ok, f"`SU {user}`: a shell as {user}", "" if ok else "no prompt", []))
        return ok

    def leave(self):
        self.con.run("EXIT")


def drives(con):
    # Letters of the test volumes, by label and file system:
    out, _ = con.run("DRIVES")
    found = {}
    for line in out.splitlines():
        m = re.match(r"^\s*([A-Z]):\s+(.*?)\s*(FAT32|minix)\s+(\d+) MB", line)
        if not m:
            continue
        letter, label, kind, size = m.group(1), m.group(2).strip(), m.group(3), int(m.group(4))
        if kind == "minix" and "(boot)" not in line and "(system)" not in line and 80 <= size <= 100:
            found["minix"] = letter
        for name, want in LABELS.items():
            if label == want:
                found[name] = letter
    return found


def tests(s, d):
    def new_pw(text, again=None):
        return [(r"New password.*: $", text), (r"Again: $", text if again is None else again)]

    script, mfs, fat = d["script"], d["minix"], d["fat"]
    ash = f"ash /{script}:/ashrun.sh"

    # ROOT ALONE
    s.check("whoami-root", "WHOAMI", want=[r"^ROOT$"])
    s.check("id-root", "ID", want=[r"uid=0\(ROOT\)"])
    s.check("list-users", "ADDUSER", want=[r"^ROOT\s+0\b"])
    s.check("list-groups", "GROUPADD", want=[r"^ROOT\s+0\b", r"^ADMINS\s+10\b"])

    # ADDUSER
    s.check("adduser-alice", "ADDUSER alice -g ADMINS", answers=new_pw("alicepw"), rc=0,
            want=[r"User alice added \(uid 1000\)"])
    s.check("adduser-bob", "ADDUSER bob -u 1500", answers=new_pw("bobpw"), rc=0,
            want=[r"User bob added \(uid 1500\)"])
    s.check("adduser-carol", r"ADDUSER carol -s C:\APPS\ASH.APP", answers=new_pw(""), rc=0,
            want=[r"User carol added \(uid 1501\)"], expect="no password; the number one above the highest")
    s.check("adduser-exists", "ADDUSER ALICE", rc=1, want=[r"exists"])
    s.check("adduser-uid-taken", "ADDUSER dave -u 1500", rc=1, want=[r"1500 is bob"])
    s.check("adduser-bad-name", "ADDUSER 9lives", rc=1, want=[r"a name is"])
    s.check("adduser-no-group", "ADDUSER dave -g ADMIN", rc=1, want=[r"no group ADMIN \(GROUPADD"],
            refuse=[r"password"], expect="refused before the password is asked")
    s.check("adduser-pw-differ", "ADDUSER eve", answers=new_pw("one", "two"), rc=1, want=[r"differ"])
    s.check("list-users-added", "ADDUSER", refuse=[r"^eve\b"],
            want=[r"^alice\s+1000\s+yes\b.*ADMINS", r"^bob\s+1500\s+yes\b", r"^carol\s+1501\s+no\s+C:\\APPS\\ASH\.APP"])
    s.check("homes-made", r"DIR C:\USERS", want=[r"alice", r"bob", r"carol"])

    # GROUPADD
    s.check("groupadd-auto", "GROUPADD staff", rc=0, want=[r"Group staff added \(gid 100\)"])
    s.check("groupadd-gid", "GROUPADD games -g 300", rc=0, want=[r"Group games added \(gid 300\)"])
    s.check("groupadd-next", "GROUPADD audio", rc=0, want=[r"Group audio added \(gid 301\)"],
            expect="the next number above the highest below 1000")
    s.check("groupadd-exists", "GROUPADD STAFF", rc=1, want=[r"exists"])
    s.check("groupadd-user-name", "GROUPADD bob", rc=1, want=[r"user name"])
    s.check("groupadd-user-number", "GROUPADD extra -g 1000", rc=1, want=[r"user number of alice"])
    s.check("groupadd-gid-taken", "GROUPADD extra -g 300", rc=1, want=[r"group games has 300"])
    s.check("groupadd-gid-zero", "GROUPADD extra -g 0", rc=1, want=[r"no group number"])
    s.check("groupadd-bad-name", "GROUPADD 1st", rc=1, want=[r"a name is"])
    s.check("groupadd-usage", "GROUPADD extra -x", rc=1, want=[r"^GROUPADD \[NAME"])

    # USERMOD AND ID
    s.check("usermod-groups", "USERMOD bob -g staff,games", rc=0, want=[r"User bob changed"])
    s.check("id-bob", "SU bob -c ID", rc=0, want=[r"uid=1500\(bob\) gid=1500\(bob\)", r"100\(staff\)", r"300\(games\)"])
    s.check("groups-file", r"TYPE C:\CONF\GROUPS.CFG", want=[r"^staff:100:bob$", r"^games:300:bob$", r"^ADMINS:10:alice$"])
    s.check("adduser-system", "ADDUSER sysd -u 302", answers=new_pw(""), rc=0, want=[r"User sysd added \(uid 302\)"],
            refuse=[r", group"], expect="a system account below 1000")
    s.check("usermod-no-group", "USERMOD carol -g video", rc=1, want=[r"no group video \(GROUPADD"])
    s.check("groupadd-skips-user", "GROUPADD video", rc=0, want=[r"Group video added \(gid 303\)"],
            expect="302 is skipped: the number of sysd")
    s.check("usermod-video", "USERMOD carol -g video", rc=0)
    s.check("list-groups-video", "GROUPADD", want=[r"^video\s+303\s+carol$"],
            expect="new groups skip user numbers (302: sysd)")

    # GROUPDEL
    s.check("groupdel", "GROUPDEL games", rc=0, want=[r"Group games removed"])
    s.check("groupdel-gone", "GROUPADD", refuse=[r"^games\b"], want=[r"^staff\s+100\s+bob$"])
    s.check("id-bob-after", "SU bob -c ID", refuse=[r"games"], want=[r"100\(staff\)"])
    s.check("groupdel-admins", "GROUPDEL admins", rc=1, want=[r"stay"])
    s.check("groupdel-root", "GROUPDEL ROOT", rc=1, want=[r"stay"])
    s.check("groupdel-missing", "GROUPDEL nosuch", rc=1, want=[r"no group nosuch"])
    s.check("groupdel-user-group", "GROUPDEL alice", rc=1, want=[r"no group alice"],
            expect="the own group of a user is no entry to remove")
    s.check("groupdel-usage", "GROUPDEL", rc=1, want=[r"^GROUPDEL NAME"])

    # MAIN GROUPS: a user on the number of a group joins it
    s.check("adduser-joins", "ADDUSER svc -u 301", answers=new_pw(""), rc=0,
            want=[r"User svc added \(uid 301\).*, group audio$"])
    s.check("list-main-group", "ADDUSER", want=[r"^svc\s+301\s+no\s+\(COMMAND\)\s+audio$"])
    s.check("id-main-group", "SU svc -c ID", want=[r"uid=301\(svc\) gid=301\(audio\)"])
    s.check("groupdel-main", "GROUPDEL audio", rc=1, want=[r"audio is the main group of svc"])
    s.check("adduser-group-name", "ADDUSER staff", rc=1, want=[r"staff is a group name"])
    s.check("usermod-joins", "USERMOD svc -u 100", rc=0, want=[r"svc: main group staff"])
    s.check("id-main-moved", "SU svc -c ID", want=[r"uid=100\(svc\) gid=100\(staff\)"])
    s.check("groupdel-freed", "GROUPDEL audio", rc=0, want=[r"Group audio removed"],
            expect="no main group of anyone now")
    s.check("adduser-admin-main", "ADDUSER ops -u 10", answers=new_pw(""), rc=0,
            want=[r"User ops added \(uid 10\).*, group ADMINS$"])
    s.check("id-admin-main", "SU ops -c ID", want=[r"uid=10\(ops\) gid=10\(ADMINS\)"])
    s.check("sudo-admin-main", "SU ops -c SUDO WHOAMI", rc=0, want=[r"^ROOT$"],
            expect="ADMINS as main group, not in the member list")
    s.check("su-admin-main", "SU ops -c SU -c WHOAMI", rc=0, want=[r"^ROOT$"])
    s.check("groupadd-after", "GROUPADD more", rc=0, want=[r"Group more added \(gid 304\)"],
            expect="the next number above video (303)")

    # ONLY ROOT CHANGES USERS AND GROUPS
    for cmd in ("GROUPADD extra", "GROUPDEL staff", "ADDUSER extra", "USERMOD carol -g staff", "DELUSER carol"):
        s.check(f"not-root-{cmd.split()[0].lower()}", f"SU bob -c {cmd}", rc=1, want=[r"only root"])
    s.check("unchanged", "GROUPADD", want=[r"^staff\s+100\s+bob$"], refuse=[r"^extra\b"])

    # SU AND SUDO
    s.check("su-c-whoami", "SU alice -c WHOAMI", rc=0, want=[r"^alice$"])
    if s.enter("bob"):
        s.check("bob-whoami", "WHOAMI", want=[r"^bob$"])
        s.check("bob-su-root", "SU", rc=1, want=[r"only the group ADMINS"])
        s.check("bob-sudo", "SUDO WHOAMI", rc=1, want=[r"not in the group ADMINS"])
        s.check("bob-su-alice-wrong", "SU alice -c WHOAMI", answers=[(r"Password: $", "nope")], rc=1,
                want=[r"wrong password"])
        s.check("bob-su-alice", "SU alice -c WHOAMI", answers=[(r"Password: $", "alicepw")], rc=0, want=[r"^alice$"])
        s.check("bob-su-carol", "SU carol -c WHOAMI", rc=0, want=[r"^carol$"], expect="no password: none asked")
        s.check("bob-passwd-other", "PASSWD alice", rc=1, want=[r"only root"])
        s.check("bob-passwd-wrong", "PASSWD", answers=[(r"Old password: $", "nope")], rc=1, want=[r"wrong password"])
        s.check("bob-passwd", "PASSWD", answers=[(r"Old password: $", "bobpw")] + new_pw("bobpw2"), rc=0,
                want=[r"Password changed"])
        s.leave()
    s.check("whoami-back", "WHOAMI", want=[r"^ROOT$"], expect="EXIT goes back to root")
    if s.enter("alice"):
        s.check("alice-sudo-wrong", "SUDO WHOAMI", answers=[(r"password for alice: $", "nope")], rc=1,
                want=[r"wrong password"])
        s.check("alice-sudo", "SUDO WHOAMI", answers=[(r"password for alice: $", "alicepw")], rc=0, want=[r"^ROOT$"])
        s.check("alice-sudo-again", "SUDO GROUPADD sudoers", rc=0, want=[r"Group sudoers added"],
                refuse=[r"password for"], expect="no password again within 5 minutes")
        s.check("alice-sudo-k", "SUDO -k", rc=0)
        s.check("alice-sudo-asks", "SUDO -u bob WHOAMI", answers=[(r"password for alice: $", "alicepw")], rc=0,
                want=[r"^bob$"], expect="after SUDO -k the password again; -u another user")
        s.check("alice-su-root", "SU -c WHOAMI", rc=0, want=[r"^ROOT$"], expect="ADMINS: root without a password")
        s.check("alice-su-bob-new", "SU bob -c WHOAMI", answers=[(r"Password: $", "bobpw2")], rc=0, want=[r"^bob$"],
                expect="the new password of bob")
        s.leave()
    s.check("root-passwd", "PASSWD carol", answers=new_pw("carolpw"), rc=0, want=[r"Password changed"],
            refuse=[r"Old password"], expect="root sets it without the old one")

    # THE SYSTEM DRIVE
    s.check("users-file", r"TYPE C:\CONF\USERS.CFG", want=[r"^alice:1000:x:$", r"^bob:1500:x:$",
                                                         r"^carol:1501:x:C:\\APPS\\ASH\.APP$"])
    s.check("shadow-root", r"TYPE C:\CONF\SHADOW.CFG", want=[r"^alice:\S+", r"^bob:\S+"])
    s.check("shadow-others", r"SU bob -c TYPE C:\CONF\SHADOW.CFG", want=[r"denied"], refuse=[r"^alice:"])
    if s.enter("alice"):
        s.check("alice-home-write", r"ECHO secret > C:\USERS\alice\note.txt", refuse=[r"denied"])
        s.check("alice-home-read", r"TYPE C:\USERS\alice\note.txt", want=[r"^secret$"])
        s.leave()
    if s.enter("bob"):
        s.check("bob-other-home", r"DIR C:\USERS\alice", want=[r"denied"], refuse=[r"note"])
        s.check("bob-other-file", r"TYPE C:\USERS\alice\note.txt", want=[r"denied"], refuse=[r"^secret$"])
        s.check("bob-apps-delete", r"DEL -q C:\APPS\WHOAMI.APP", want=[r"denied"])
        s.check("bob-conf-write", r"ECHO x > C:\CONF\BOB.CFG", want=[r"denied"])
        s.check("bob-date", "DATE 2030-01-01", want=[r"denied|root|admin"], expect="the clock is for admins")
        s.leave()
    s.check("whoami-still", "SU alice -c WHOAMI", want=[r"^alice$"], expect="WHOAMI.APP is still there")

    # THE TEST VOLUMES
    # Minix: owners are kept; the root folder belongs to root (0755)
    s.check("minix-root-shared", f"MD {mfs}:\\shared", rc=0)
    s.check("minix-chmod", f"{ash} chmod 777 /{mfs}:/shared", rc=0)
    if s.enter("alice"):
        s.check("minix-alice-root", f"MD {mfs}:\\alice", want=[r"denied"], expect="no writing in the root folder")
        s.check("minix-alice-dir", f"MD {mfs}:\\shared\\alice", refuse=[r"denied"])
        s.check("minix-alice-file", f"ECHO mine > {mfs}:\\shared\\alice\\a.txt", refuse=[r"denied"])
        s.check("minix-alice-owner", f"{ash} ls -ld /{mfs}:/shared/alice", rc=0, want=[r"\s1000\s+1000\s"])
        s.leave()
    if s.enter("bob"):
        s.check("minix-bob-read", f"TYPE {mfs}:\\shared\\alice\\a.txt", want=[r"^mine$"], expect="0755: others read")
        s.check("minix-bob-write", f"ECHO x > {mfs}:\\shared\\alice\\b.txt", want=[r"denied"])
        s.check("minix-bob-delete", f"DEL -q {mfs}:\\shared\\alice\\a.txt", want=[r"denied"])
        s.check("minix-bob-chmod", f"{ash} chmod 777 /{mfs}:/shared/alice", rc=1, expect="only the owner changes modes")
        s.leave()
    s.check("minix-alice-chmod", f"SU alice -c {ash} chmod 700 /{mfs}:/shared/alice", rc=0)
    if s.enter("bob"):
        s.check("minix-bob-list", f"DIR {mfs}:\\shared\\alice", want=[r"denied"], refuse=[r"a\.txt"])
        s.check("minix-bob-read-700", f"TYPE {mfs}:\\shared\\alice\\a.txt", want=[r"denied"], refuse=[r"^mine$"])
        s.leave()
    s.check("minix-root-reads", f"TYPE {mfs}:\\shared\\alice\\a.txt", want=[r"^mine$"], expect="root reads anything")
    # Sticky folder: entries only for their owners
    s.check("sticky-make", f"MD {mfs}:\\tmp", rc=0)
    s.check("sticky-chmod", f"{ash} chmod 1777 /{mfs}:/tmp", rc=0)
    s.check("sticky-mode", f"{ash} ls -ld /{mfs}:/tmp", rc=0, want=[r"^drwxrwxrwt"])
    if s.enter("alice"):
        s.check("sticky-alice", f"ECHO hers > {mfs}:\\tmp\\a.txt", refuse=[r"denied"])
        s.leave()
    if s.enter("bob"):
        s.check("sticky-bob-delete", f"DEL -q {mfs}:\\tmp\\a.txt", want=[r"denied"])
        s.check("sticky-bob-rename", f"MOVE {mfs}:\\tmp\\a.txt {mfs}:\\tmp\\b.txt", want=[r"denied"])
        s.check("sticky-bob-own", f"ECHO his > {mfs}:\\tmp\\c.txt", refuse=[r"denied"])
        s.check("sticky-bob-own-delete", f"DEL -q {mfs}:\\tmp\\c.txt", refuse=[r"denied"])
        s.leave()
    s.check("sticky-kept", f"DIR {mfs}:\\tmp", want=[r"a\.txt"], refuse=[r"b\.txt", r"c\.txt"])
    s.check("sticky-alice-delete", f"SU alice -c DEL -q {mfs}:\\tmp\\a.txt", refuse=[r"denied"])
    s.check("sticky-gone", f"DIR {mfs}:\\tmp", refuse=[r"a\.txt"])
    # Setgid folder: new entries get its group (staff, 100)
    s.check("setgid-make", f"MD {mfs}:\\team", rc=0)
    s.check("setgid-chown", f"{ash} chown 0:100 /{mfs}:/team", rc=0)
    s.check("setgid-chmod", f"{ash} chmod 2777 /{mfs}:/team", rc=0)
    if s.enter("alice"):
        s.check("setgid-file", f"ECHO team > {mfs}:\\team\\a.txt", refuse=[r"denied"])
        s.check("setgid-file-group", f"{ash} ls -l /{mfs}:/team/a.txt", rc=0, want=[r"\s1000\s+100\s"],
                expect="owner alice, group staff (alice is not a member)")
        s.check("setgid-dir", f"MD {mfs}:\\team\\sub", refuse=[r"denied"])
        s.check("setgid-dir-mode", f"{ash} ls -ld /{mfs}:/team/sub", rc=0, want=[r"^drwxr-sr-x\s.*\s1000\s+100\s"],
                expect="group staff, setgid too")
        s.check("setgid-deeper", f"ECHO deep > {mfs}:\\team\\sub\\b.txt", refuse=[r"denied"])
        s.check("setgid-deeper-group", f"{ash} ls -l /{mfs}:/team/sub/b.txt", rc=0, want=[r"\s1000\s+100\s"])
        s.check("plain-group", f"{ash} ls -l /{mfs}:/shared/alice/a.txt", rc=0, want=[r"\s1000\s+1000\s"],
                expect="outside setgid folders: the main group")
        s.leave()
    # FAT: open to all; each user sees the files as theirs
    if s.enter("alice"):
        s.check("fat-alice-file", f"ECHO fat > {fat}:\\afile.txt", refuse=[r"denied"])
        s.leave()
    if s.enter("bob"):
        s.check("fat-bob-read", f"TYPE {fat}:\\afile.txt", want=[r"^fat$"])
        s.check("fat-bob-owner", f"{ash} ls -l /{fat}:/afile.txt", rc=0, want=[r"\s1500\s+1500\s"],
                expect="FAT files show the viewer as owner")
        s.check("fat-bob-delete", f"DEL -q {fat}:\\afile.txt", refuse=[r"denied"])
        s.check("fat-gone", f"DIR {fat}:\\", refuse=[r"afile"])
        s.leave()

    # USERMOD -u AND DELUSER
    s.check("usermod-uid", "USERMOD carol -u 2000", rc=0, want=[r"1501 -> 2000"])
    s.check("usermod-uid-taken", "USERMOD carol -u 1500", rc=1, want=[r"1500 is bob"])
    s.check("usermod-root", "USERMOD ROOT -u 5", rc=1, want=[r"root stays 0"])
    s.check("carol-id", "SU carol -c ID", want=[r"uid=2000\(carol\)", r"303\(video\)"])
    s.check("carol-home", r"SU carol -c MD C:\USERS\carol\docs", refuse=[r"denied"], expect="the home moved along")
    s.check("deluser-root", "DELUSER root", rc=1, want=[r"stay"])
    s.check("deluser-missing", "DELUSER nosuch", rc=1, want=[r"no user nosuch"])
    s.check("deluser-r", "DELUSER bob -r", rc=0, want=[r"User bob and .* removed"])
    s.check("deluser-keep", "DELUSER carol", rc=0, want=[r"User carol removed .*stays"])
    s.check("deluser-homes", r"DIR C:\USERS", want=[r"carol"], refuse=[r"\bbob\b"])
    s.check("deluser-groups", r"TYPE C:\CONF\GROUPS.CFG", want=[r"^staff:100:$", r"^video:303:$"])
    s.check("deluser-shadow", r"TYPE C:\CONF\SHADOW.CFG", refuse=[r"^bob:", r"^carol:"])
    s.check("deluser-su", "SU bob -c WHOAMI", rc=1, want=[r"no user bob"])
    s.check("adduser-again", "ADDUSER bob", answers=new_pw(""), rc=0, want=[r"User bob added \(uid 1001\)"],
            expect="one above the highest left: numbers of removed users come back")


def login(s):
    # LOGIN.APP last: it never ends
    con = s.con
    since = len(con.text())
    con.send("LOGIN")
    steps = [
        ("login-unknown", [("login: $", "nobody"), (r"Password: $", "x")], r"Login incorrect"),
        ("login-wrong", [("login: $", "alice"), (r"Password: $", "nope")], r"Login incorrect"),
    ]
    for name, answers, want in steps:
        start = since
        ok = True
        for pattern, reply in answers:
            m = con.expect(pattern, start)
            if not m:
                ok = False
                break
            start += m.end()
            con.send(reply)
        m = con.expect(want, start) if ok else None
        ok = m is not None
        s.results.append((name, ok, f"`{want}`", "" if ok else con.text()[since:][-200:], []))
        print(f"{'PASS' if ok else 'FAIL'}  {name}", flush=True)
        since = start + m.end() if m else len(con.text())
    start = len(con.text())
    ok = con.answer([("login: $", "alice"), (r"Password: $", "alicepw")], since) and con.wait_prompt(start)
    s.results.append(("login-alice", ok, "alice logs in", "", []))
    print(f"{'PASS' if ok else 'FAIL'}  login-alice", flush=True)
    if ok:
        s.check("login-whoami", "WHOAMI", want=[r"^alice$"])
        s.check("login-home", "CD", want=[r"^C:\\USERS\\alice$"], expect="the home folder")
        s.check("login-vars", "ECHO %USER% %HOME%", want=[r"^alice C:\\USERS\\alice$"])
        start = len(con.text())
        con.send("EXIT")
        ok = con.expect(r"Logged out", start) is not None and con.expect("login: $", start) is not None
        s.results.append(("logout", ok, "EXIT: Logged out, the login prompt again", "", []))
        print(f"{'PASS' if ok else 'FAIL'}  logout", flush=True)


def main():
    h.require_system()
    make_disk()
    sock = os.path.join(OUT, "mon.sock")
    serial = os.path.join(OUT, "serial.sock")
    for path in (sock, serial):
        if os.path.exists(path):
            os.remove(path)
    args = h.machine_args(sock, DISK, OUT) + ["-serial", f"unix:{serial},server=on,wait=off"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    s = None
    try:
        con = Console(serial, os.path.join(OUT, "serial.txt"))
        s = Suite(con)
        if not con.wait_prompt(0, 120 * h.SLOW):
            raise SystemExit("no prompt on the serial console: see serial.txt")
        d = drives(con)
        missing = {"script", "minix", "fat"} - set(d)
        if missing:
            raise SystemExit(f"test volumes not found: {', '.join(sorted(missing))}")
        tests(s, d)
        login(s)
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        for path in (sock, serial):
            if os.path.exists(path):
                os.remove(path)
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"Users and groups ({h.NAME})", s.results)
    sys.exit(1 if h.summary(s.results) else 0)


if __name__ == "__main__":
    main()
